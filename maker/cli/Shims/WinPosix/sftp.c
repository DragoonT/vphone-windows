// Files in the phone, over the SSH ramdisk's sftp-server (SFTP version 3), for winposix.c. One connection, one caller
// at a time. Reads look ahead and writes are not waited for one by one: a round trip over the emulated USB is slow.
#define _CRT_SECURE_NO_WARNINGS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "sftp.h"

enum { INIT = 1, OPEN = 3, CLOSE, READ, WRITE, LSTAT, FSTAT, SETSTAT, FSETSTAT, OPENDIR, READDIR, REMOVE, MKDIR, RMDIR, REALPATH, STAT, RENAME, READLINK, SYMLINK,
       STATUS = 101, HANDLE_, DATA, NAME, ATTRS, EXTENDED = 200 };
#define CHUNK 32768
#define AHEAD 48
static HANDLE to, from;
static CRITICAL_SECTION cs;
static int up;
static uint32_t ids;
struct buf { uint8_t *p; size_t n, cap, at; };
static struct file { int used, wr; uint8_t h[256]; uint32_t hn; int64_t pos, size; char *path; uint8_t *ra; int64_t ra0; size_t ran; int pend; uint32_t pid[AHEAD]; } files[512];

static int fail(int e) { errno = e; return -1; }
static void need(struct buf *b, size_t n) { if (b->n + n > b->cap) { b->cap = (b->n + n) * 2; b->p = realloc(b->p, b->cap); } }
static void raw(struct buf *b, const void *d, size_t n) { need(b, n); memcpy(b->p + b->n, d, n); b->n += n; }
static void u8(struct buf *b, uint8_t v) { raw(b, &v, 1); }
static void u32(struct buf *b, uint32_t v) { uint8_t x[4] = { v >> 24, v >> 16, v >> 8, v }; raw(b, x, 4); }
static void u64(struct buf *b, uint64_t v) { u32(b, (uint32_t)(v >> 32)); u32(b, (uint32_t)v); }
static void str(struct buf *b, const void *d, size_t n) { u32(b, (uint32_t)n); raw(b, d, n); }
static void cstr(struct buf *b, const char *s) { str(b, s, strlen(s)); }
static uint32_t g32(struct buf *b) { if (b->at + 4 > b->n) { b->at = b->n; return 0; } uint8_t *p = b->p + b->at; b->at += 4; return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static uint64_t g64(struct buf *b) { uint64_t h = g32(b); return h << 32 | g32(b); }
static uint8_t *gstr(struct buf *b, uint32_t *n) { *n = g32(b); if (b->at + *n > b->n) *n = (uint32_t)(b->n - b->at); uint8_t *p = b->p + b->at; b->at += *n; return p; }

static int io(HANDLE h, void *d, size_t n, int wr) {
    uint8_t *p = d;
    while (n) {
        DWORD g = 0;
        BOOL ok = wr ? WriteFile(h, p, n > 1 << 20 ? 1 << 20 : (DWORD)n, &g, NULL) : ReadFile(h, p, n > 1 << 20 ? 1 << 20 : (DWORD)n, &g, NULL);
        if (!ok || !g) { up = 0; return fail(EIO); }
        p += g; n -= g;
    }
    return 0;
}
static uint32_t begin(struct buf *b, uint8_t type) { memset(b, 0, sizeof *b); u32(b, 0); u8(b, type); uint32_t id = ++ids; u32(b, id); return id; }
static int put(struct buf *b) {
    uint32_t n = (uint32_t)b->n - 4;
    b->p[0] = n >> 24; b->p[1] = n >> 16; b->p[2] = n >> 8; b->p[3] = n;
    int r = io(to, b->p, b->n, 1);
    free(b->p);
    return r;
}
// the next answer: its type; the buffer stands after the request's number
static int get(struct buf *b, uint32_t *id) {
    uint8_t h[4];
    memset(b, 0, sizeof *b);
    if (io(from, h, 4, 0)) return -1;
    b->n = b->cap = (size_t)h[0] << 24 | h[1] << 16 | h[2] << 8 | h[3];
    if (b->n > 1 << 24 || !b->n) { up = 0; return fail(EIO); }
    b->p = malloc(b->n);
    if (io(from, b->p, b->n, 0)) { free(b->p); return -1; }
    int t = b->p[0];
    b->at = 1;
    if (t != 2) *id = g32(b);
    return t;
}
static int status(struct buf *b) {
    uint32_t c = g32(b);
    switch (c) { case 0: return 0; case 1: return 1; case 2: return fail(ENOENT); case 3: return fail(EACCES); case 8: return fail(ENOTSUP); default: return fail(EIO); }
}
// Answers come in the order of the requests, so whatever is outstanding is taken first.
static int settle(void);
static int ask(struct buf *q, struct buf *a) {
    uint32_t id;
    if (!up) { free(q->p); return fail(EIO); }
    if (settle()) { free(q->p); return -1; }
    if (put(q)) return -1;
    return get(a, &id);
}
static int simple(struct buf *q) {
    struct buf a;
    int t = ask(q, &a);
    if (t < 0) return -1;
    int r = t == STATUS ? status(&a) : fail(EIO);
    free(a.p);
    return r;
}
static int bad;   // a write that failed after it was sent
static int settle(void) {
    for (int i = 0; i < 512; i++) {
        struct file *f = &files[i];
        if (!f->used || !f->wr) continue;
        while (f->pend) {
            struct buf a; uint32_t id;
            int t = get(&a, &id);
            if (t < 0) return -1;
            if (t != STATUS || status(&a)) bad = 1;
            free(a.p);
            f->pend--;
        }
    }
    return 0;
}
static uint64_t hash(const char *s) { uint64_t h = 1469598103934665603ULL; while (*s) h = (h ^ (uint8_t)*s++) * 1099511628211ULL; return h; }
static void attrs(struct buf *b, struct wp_st *s, const char *path) {
    uint32_t f = g32(b);
    memset(s, 0, sizeof *s);
    if (f & 1) s->st_size = (int64_t)g64(b);
    if (f & 2) { s->st_uid = g32(b); s->st_gid = g32(b); }
    if (f & 4) s->st_mode = g32(b);
    if (f & 8) { s->st_atimespec.tv_sec = g32(b); s->st_mtimespec.tv_sec = g32(b); s->st_ctimespec = s->st_mtimespec; }
    s->st_nlink = 1; s->st_dev = 0x7068; s->st_blksize = 4096; s->st_blocks = (s->st_size + 511) / 512;
    s->st_ino = hash(path);
}
#define IN EnterCriticalSection(&cs)
#define OUT(r) do { int64_t r_ = (r); int e_ = errno; LeaveCriticalSection(&cs); errno = e_; return r_; } while (0)

static int lstat_(const char *p, struct wp_st *s, int follow) {
    struct buf q, a;
    begin(&q, follow ? STAT : LSTAT); cstr(&q, p);
    int t = ask(&q, &a);
    if (t < 0) return -1;
    int r = 0;
    if (t == ATTRS) attrs(&a, s, p); else { r = status(&a); if (r >= 0) r = fail(EIO); }
    free(a.p);
    return r;
}
int sftp_stat(const char *p, struct wp_st *s, int follow) { IN; OUT(lstat_(p, s, follow)); }

static struct file *slot(int h) { return h >= 0 && h < 512 && files[h].used ? &files[h] : NULL; }
int sftp_open(const char *p, int rd, int wr, int creat, int excl, int trunc, uint32_t mode) {
    IN;
    int i = 0;
    while (i < 512 && files[i].used) i++;
    if (i == 512) OUT(fail(EMFILE));
    struct wp_st s; int there = lstat_(p, &s, 1) == 0;
    if (creat && excl && there) OUT(fail(EEXIST));
    if (!there && !creat) OUT(-1);
    struct buf q, a;
    begin(&q, OPEN); cstr(&q, p); u32(&q, (rd ? 1 : 0) | (wr ? 2 : 0) | (creat ? 8 : 0) | (trunc ? 16 : 0) | (excl && creat ? 32 : 0));
    if (creat) { u32(&q, 4); u32(&q, mode & 07777); } else u32(&q, 0);
    int t = ask(&q, &a);
    if (t < 0) OUT(-1);
    if (t != HANDLE_) { int r = status(&a); free(a.p); OUT(r < 0 ? r : fail(EIO)); }
    struct file *f = &files[i];
    memset(f, 0, sizeof *f);
    uint8_t *h = gstr(&a, &f->hn);
    if (f->hn > sizeof f->h) f->hn = sizeof f->h;
    memcpy(f->h, h, f->hn);
    free(a.p);
    f->used = 1; f->wr = wr; f->path = _strdup(p); f->size = there && !trunc ? s.st_size : 0;
    OUT(i);
}
int sftp_fstat(int h, struct wp_st *s) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    struct buf q, a;
    begin(&q, FSTAT); str(&q, f->h, f->hn);
    int t = ask(&q, &a), r = 0;
    if (t < 0) OUT(-1);
    if (t == ATTRS) attrs(&a, s, f->path); else r = status(&a) < 0 ? -1 : fail(EIO);
    free(a.p);
    OUT(r);
}
// Fills the buffer of a file from pos on, with many requests at once.
static int fill(struct file *f, size_t want) {
    size_t n = AHEAD * CHUNK;
    if (want < 65536 && f->pos != f->ra0 + (int64_t)f->ran) n = 2 * CHUNK;   // not reading on from before: little is enough
    if (!f->ra) f->ra = malloc(AHEAD * CHUNK);
    if (settle()) return -1;
    int k = 0;
    for (size_t o = 0; o < n && f->pos + (int64_t)o < f->size; o += CHUNK, k++) {
        struct buf q;
        begin(&q, READ); str(&q, f->h, f->hn); u64(&q, f->pos + o); u32(&q, CHUNK);
        if (put(&q)) return -1;
    }
    f->ra0 = f->pos; f->ran = 0;
    int hole = 0, r = 0;
    for (int i = 0; i < k; i++) {
        struct buf a; uint32_t id, m;
        int t = get(&a, &id);
        if (t < 0) return -1;
        if (t == DATA) { uint8_t *d = gstr(&a, &m); if (!hole && m <= CHUNK) { memcpy(f->ra + f->ran, d, m); f->ran += m; } if (m < CHUNK) hole = 1; }
        else { if (status(&a) < 0) r = -1; hole = 1; }
        free(a.p);
    }
    return f->ran ? 0 : r;
}
int64_t sftp_read(int h, void *b, size_t n) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    if (f->pos < f->ra0 || f->pos >= f->ra0 + (int64_t)f->ran) {
        if (f->wr) { struct wp_st s; struct buf q, a; begin(&q, FSTAT); str(&q, f->h, f->hn); int t = ask(&q, &a); if (t < 0) OUT(-1); if (t == ATTRS) { attrs(&a, &s, f->path); f->size = s.st_size; } free(a.p); }
        if (f->pos >= f->size) OUT(0);
        if (fill(f, n)) OUT(-1);
        if (!f->ran) OUT(0);
    }
    size_t o = (size_t)(f->pos - f->ra0), m = f->ran - o;
    if (m > n) m = n;
    memcpy(b, f->ra + o, m);
    f->pos += m;
    OUT((int64_t)m);
}
int64_t sftp_write(int h, const void *b, size_t n) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    const uint8_t *p = b;
    f->ran = 0;
    for (int i = 0; i < 512; i++) if (files[i].used && &files[i] != f && files[i].pend) { if (settle()) OUT(-1); break; }
    for (size_t o = 0; o < n;) {
        size_t m = n - o > CHUNK ? CHUNK : n - o;
        if (f->pend == AHEAD) { struct buf a; uint32_t id; int t = get(&a, &id); if (t < 0) OUT(-1); if (t != STATUS || status(&a)) bad = 1; free(a.p); f->pend--; }
        struct buf q;
        begin(&q, WRITE); str(&q, f->h, f->hn); u64(&q, f->pos); str(&q, p + o, m);
        if (put(&q)) OUT(-1);
        f->pend++; f->pos += m; o += m;
    }
    if (f->pos > f->size) f->size = f->pos;
    if (bad) { bad = 0; OUT(fail(EIO)); }
    OUT((int64_t)n);
}
int64_t sftp_seek(int h, int64_t o, int w) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    f->pos = w == 0 ? o : w == 1 ? f->pos + o : f->size + o;
    OUT(f->pos);
}
static int fset(struct file *f, uint32_t flags, uint64_t x, uint32_t y) {
    struct buf q;
    begin(&q, FSETSTAT); str(&q, f->h, f->hn); u32(&q, flags);
    if (flags == 1) u64(&q, x); else { u32(&q, (uint32_t)x); if (flags == 2) u32(&q, y); }
    int r = simple(&q);
    if (!r && bad) { bad = 0; r = fail(EIO); }
    return r;
}
int sftp_ftruncate(int h, int64_t n) { IN; struct file *f = slot(h); if (!f) OUT(fail(EBADF)); f->ran = 0; int r = fset(f, 1, n, 0); if (!r) f->size = n; OUT(r); }
int sftp_fchmod(int h, uint32_t m) { IN; struct file *f = slot(h); OUT(f ? fset(f, 4, m & 07777, 0) : fail(EBADF)); }
int sftp_fchown(int h, uint32_t u, uint32_t g) { IN; struct file *f = slot(h); OUT(f ? fset(f, 2, u, g) : fail(EBADF)); }
int sftp_fsync(int h) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    struct buf q;
    begin(&q, EXTENDED); cstr(&q, "fsync@openssh.com"); str(&q, f->h, f->hn);
    int r = simple(&q);
    if (r && errno == ENOTSUP) r = 0;
    if (!r && bad) { bad = 0; r = fail(EIO); }
    OUT(r);
}
int sftp_close(int h) {
    IN;
    struct file *f = slot(h);
    if (!f) OUT(fail(EBADF));
    struct buf q;
    begin(&q, CLOSE); str(&q, f->h, f->hn);
    int r = simple(&q);
    if (!r && bad) { bad = 0; r = fail(EIO); }
    f->used = 0; free(f->path); free(f->ra); f->ra = NULL;
    OUT(r);
}
int sftp_mkdir(const char *p, uint32_t m) {
    IN;
    struct wp_st s;
    if (!lstat_(p, &s, 0)) OUT(fail(EEXIST));
    struct buf q;
    begin(&q, MKDIR); cstr(&q, p); u32(&q, 4); u32(&q, m & 07777);
    OUT(simple(&q));
}
int sftp_remove(const char *p, int dir) {
    IN;
    struct wp_st s;
    if (lstat_(p, &s, 0)) OUT(-1);
    struct buf q;
    begin(&q, dir ? RMDIR : REMOVE); cstr(&q, p);
    int r = simple(&q);
    if (r && dir && errno == EIO && up) errno = ENOTEMPTY;
    OUT(r);
}
int sftp_rename(const char *a, const char *b) { IN; struct buf q; begin(&q, EXTENDED); cstr(&q, "posix-rename@openssh.com"); cstr(&q, a); cstr(&q, b); OUT(simple(&q)); }
int sftp_link(const char *a, const char *b) { IN; struct buf q; begin(&q, EXTENDED); cstr(&q, "hardlink@openssh.com"); cstr(&q, a); cstr(&q, b); OUT(simple(&q)); }
int sftp_symlink(const char *target, const char *p) { IN; struct buf q; begin(&q, SYMLINK); cstr(&q, target); cstr(&q, p); OUT(simple(&q)); }
int64_t sftp_readlink(const char *p, char *b, size_t n) {
    IN;
    struct buf q, a;
    begin(&q, READLINK); cstr(&q, p);
    int t = ask(&q, &a);
    if (t < 0) OUT(-1);
    int64_t r = -1;
    if (t == NAME && g32(&a) == 1) { uint32_t m; uint8_t *d = gstr(&a, &m); if (m > n) m = (uint32_t)n; memcpy(b, d, m); r = m; }
    else if (t == STATUS) { if (status(&a) >= 0) errno = EIO; else if (errno == EIO) errno = EINVAL; }
    free(a.p);
    OUT(r);
}
int sftp_setattr(const char *p, int link, int own, uint32_t x, uint32_t y) {
    IN;
    struct buf q;
    if (link) { begin(&q, EXTENDED); cstr(&q, "lsetstat@openssh.com"); } else begin(&q, SETSTAT);
    cstr(&q, p); u32(&q, own ? 2 : 4); u32(&q, own ? x : x & 07777); if (own) u32(&q, y);
    OUT(simple(&q));
}
// The names in a folder, each ended by a zero byte, and one more at the end.
char *sftp_list(const char *p) {
    EnterCriticalSection(&cs);
    struct buf q, a, out = {0};
    uint8_t h[256]; uint32_t hn; int e = 0;
    begin(&q, OPENDIR); cstr(&q, p);
    int t = ask(&q, &a);
    if (t != HANDLE_) { if (t >= 0) { if (status(&a) >= 0) errno = EIO; free(a.p); } e = errno; LeaveCriticalSection(&cs); errno = e; return NULL; }
    uint8_t *d = gstr(&a, &hn);
    if (hn > sizeof h) hn = sizeof h;
    memcpy(h, d, hn);
    free(a.p);
    for (;;) {
        begin(&q, READDIR); str(&q, h, hn);
        t = ask(&q, &a);
        if (t != NAME) { if (t >= 0) { if (status(&a) != 1) e = EIO; free(a.p); } else e = EIO; break; }
        uint32_t n = g32(&a), m;
        for (uint32_t i = 0; i < n; i++) { struct wp_st s; d = gstr(&a, &m); raw(&out, d, m); u8(&out, 0); gstr(&a, &m); attrs(&a, &s, ""); }
        free(a.p);
    }
    u8(&out, 0);
    begin(&q, CLOSE); str(&q, h, hn); simple(&q);
    LeaveCriticalSection(&cs);
    if (e) { free(out.p); errno = e; return NULL; }
    return (char *)out.p;
}

// The command is run without a window; its input and output are the connection.
int sftp_start(const wchar_t *command) {
    static LONG once;
    if (!InterlockedExchange(&once, 1)) InitializeCriticalSection(&cs);
    if (up) return 0;
    SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
    HANDLE r1, w1, r2, w2;
    if (!CreatePipe(&r1, &w1, &sa, 1 << 20) || !CreatePipe(&r2, &w2, &sa, 1 << 20)) return fail(EIO);
    SetHandleInformation(w1, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(r2, HANDLE_FLAG_INHERIT, 0);
    STARTUPINFOW si = { sizeof si };
    PROCESS_INFORMATION pi;
    si.dwFlags = STARTF_USESTDHANDLES; si.hStdInput = r1; si.hStdOutput = w2; si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
    wchar_t *c = _wcsdup(command);
    BOOL ok = CreateProcessW(NULL, c, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi);
    free(c); CloseHandle(r1); CloseHandle(w2);
    if (!ok) return fail(ENOENT);
    // It ends with this program.
    HANDLE j = CreateJobObjectW(NULL, NULL);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION l = {0};
    l.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    SetInformationJobObject(j, JobObjectExtendedLimitInformation, &l, sizeof l);
    AssignProcessToJobObject(j, pi.hProcess);
    CloseHandle(pi.hThread);
    to = w1; from = r2; up = 1;
    struct buf q, a; uint32_t id;
    memset(&q, 0, sizeof q); u32(&q, 0); u8(&q, INIT); u32(&q, 3);
    if (put(&q)) return -1;
    int t = get(&a, &id);
    if (t < 0) return -1;
    free(a.p);
    return t == 2 ? 0 : fail(EIO);
}
