#define _CRT_SECURE_NO_WARNINGS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <errno.h>
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <process.h>
#include "winposix.h"
#include "sftp.h"

enum { CLOEXEC = 0x1000000, NOFOLLOW = 0x2000000, DIRECTORY = 0x4000000, NONBLOCK = 0x8000000 };
enum { CWD = -2, NOLINK = 0x20, REMOVEDIR = 0x80 };
#define VBASE 0x100000
#define NDIR 4096
#define RBASE 0x200000
#define RF(fd) ((fd) >= RBASE)
static struct vdir { int used; char *path; } dirs[NDIR];
static struct modes { struct modes *next; uint64_t ino; wp_mode m; } *modes[1024];
static SRWLOCK lk = SRWLOCK_INIT;

static int fail(int e) { errno = e; return -1; }
static int werr(void) {
    switch (GetLastError()) {
    case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: case ERROR_INVALID_NAME: case ERROR_BAD_PATHNAME: case ERROR_INVALID_DRIVE: return fail(ENOENT);
    case ERROR_ALREADY_EXISTS: case ERROR_FILE_EXISTS: return fail(EEXIST);
    case ERROR_ACCESS_DENIED: return fail(EACCES);
    case ERROR_SHARING_VIOLATION: case ERROR_LOCK_VIOLATION: return fail(EBUSY);
    case ERROR_DIR_NOT_EMPTY: return fail(ENOTEMPTY);
    case ERROR_DISK_FULL: case ERROR_HANDLE_DISK_FULL: return fail(ENOSPC);
    case ERROR_NOT_SAME_DEVICE: return fail(EXDEV);
    case ERROR_DIRECTORY: return fail(ENOTDIR);
    case ERROR_NOT_SUPPORTED: case ERROR_INVALID_FUNCTION: return fail(ENOTSUP);
    case ERROR_PRIVILEGE_NOT_HELD: return fail(EPERM);
    default: return fail(EIO);
    }
}

// ---- names. "/C:/x", the path of a file URL, is "C:/x".
static wchar_t *wide(const char *p) {
    const char *q = p;
    if (p[0] == '/' && ((p[1] | 32) >= 'a' && (p[1] | 32) <= 'z') && p[2] == ':') q = p + 1;
    int w = MultiByteToWideChar(CP_UTF8, 0, q, -1, NULL, 0);
    wchar_t *a = malloc((w + 1) * sizeof *a);
    MultiByteToWideChar(CP_UTF8, 0, q, -1, a, w);
    if (!wcsncmp(a, L"\\\\?\\", 4)) return a;
    DWORD f = GetFullPathNameW(a, 0, NULL, NULL);
    wchar_t *o = malloc((f + 8) * sizeof *o);
    wcscpy(o, L"\\\\?\\");
    GetFullPathNameW(a, f + 1, o + 4, NULL);
    if (o[4] == L'\\' && o[5] == L'\\') memmove(o, o + 4, (wcslen(o + 4) + 1) * sizeof *o);
    size_t l = wcslen(o);
    while (l > 7 && o[l - 1] == L'\\') o[--l] = 0;
    free(a);
    return o;
}
static char *utf8(const wchar_t *w) {
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
    char *o = malloc(n);
    WideCharToMultiByte(CP_UTF8, 0, w, -1, o, n, NULL, NULL);
    return o;
}
static struct vdir *vd(int fd) { return fd >= VBASE && fd < VBASE + NDIR && dirs[fd - VBASE].used ? &dirs[fd - VBASE] : NULL; }
static char *join(int dir, const char *p) {
    if (dir == CWD || p[0] == '/' || p[0] == '\\' || (p[0] && p[1] == ':')) return _strdup(p);
    struct vdir *d = vd(dir);
    if (!d) { errno = EBADF; return NULL; }
    char *o = malloc(strlen(d->path) + strlen(p) + 2);
    sprintf(o, "%s/%s", d->path, p);
    return o;
}
static int newdir(char *path) {
    int i = 0;
    AcquireSRWLockExclusive(&lk);
    while (i < NDIR && dirs[i].used) i++;
    if (i < NDIR) { dirs[i].used = 1; dirs[i].path = path; }
    ReleaseSRWLockExclusive(&lk);
    if (i == NDIR) { free(path); return fail(EMFILE); }
    return VBASE + i;
}

// ---- folders that stand for one in the phone (wp_mount)
static struct { char local[2048], guest[512]; } mounts[8];
static int nmounts;
static char *clean(const char *p) {   // "C:/a/b", forward slashes, none at the end
    char *o = _strdup(p[0] == '/' && p[1] && p[2] == ':' ? p + 1 : p);
    for (char *c = o; *c; c++) if (*c == '\\') *c = '/';
    size_t n = strlen(o);
    while (n > 3 && o[n - 1] == '/') o[--n] = 0;
    return o;
}
static char *guest(const char *p) {   // its path in the phone, or NULL
    if (!nmounts) return NULL;
    char *c = clean(p), *o = NULL;
    for (int i = 0; i < nmounts && !o; i++) {
        size_t n = strlen(mounts[i].local);
        if (_strnicmp(c, mounts[i].local, n) || (c[n] && c[n] != '/')) continue;
        o = malloc(strlen(mounts[i].guest) + strlen(c + n) + 1);
        strcpy(o, mounts[i].guest); strcat(o, c + n);
    }
    free(c);
    return o;
}
int wp_mount(const char *local, const char *g) {
    const wchar_t *command = _wgetenv(L"VPHONE_SFTP");
    if (!command) return fail(ENOENT);
    char *l = wp_realpath(local, NULL);
    if (!l || nmounts == 8) { free(l); return -1; }
    if (sftp_start(command)) { free(l); return -1; }
    strcpy(mounts[nmounts].guest, g); strcpy(mounts[nmounts].local, l); nmounts++;
    free(l);
    struct wp_st s;
    if (sftp_stat(g, &s, 1) || (s.st_mode & 0170000) != 040000) { nmounts--; return -1; }
    return 0;
}

int wp_unmount(const char *local) {
    char *c = clean(local);
    for (int i = 0; i < nmounts; i++) if (!_stricmp(c, mounts[i].local)) { mounts[i] = mounts[--nmounts]; free(c); return 0; }
    free(c);
    return fail(EINVAL);
}

// ---- metadata. Windows keeps no mode: what chmod set is remembered while the program runs.
static void setmode_(uint64_t ino, wp_mode m) {
    AcquireSRWLockExclusive(&lk);
    struct modes *e = modes[ino & 1023];
    while (e && e->ino != ino) e = e->next;
    if (!e) { e = malloc(sizeof *e); e->ino = ino; e->next = modes[ino & 1023]; modes[ino & 1023] = e; }
    e->m = m & 07777;
    ReleaseSRWLockExclusive(&lk);
}
static struct timespec ts(FILETIME f) {
    ULONGLONG t = ((ULONGLONG)f.dwHighDateTime << 32 | f.dwLowDateTime) - 116444736000000000ULL;
    struct timespec o = { (time_t)(t / 10000000), (long)(t % 10000000 * 100) };
    return o;
}
static int hstat(HANDLE h, struct wp_st *s) {
    BY_HANDLE_FILE_INFORMATION i;
    if (!GetFileInformationByHandle(h, &i)) return werr();
    FILE_ATTRIBUTE_TAG_INFO t = {0};
    GetFileInformationByHandleEx(h, FileAttributeTagInfo, &t, sizeof t);
    FILE_STANDARD_INFO st = {0};
    GetFileInformationByHandleEx(h, FileStandardInfo, &st, sizeof st);
    memset(s, 0, sizeof *s);
    s->st_dev = i.dwVolumeSerialNumber;
    s->st_ino = (uint64_t)i.nFileIndexHigh << 32 | i.nFileIndexLow;
    s->st_nlink = i.nNumberOfLinks;
    s->st_size = (wp_off)((uint64_t)i.nFileSizeHigh << 32 | i.nFileSizeLow);
    s->st_blocks = (st.AllocationSize.QuadPart + 511) / 512;
    s->st_blksize = 4096;
    s->st_mtimespec = ts(i.ftLastWriteTime); s->st_atimespec = ts(i.ftLastAccessTime); s->st_ctimespec = ts(i.ftLastWriteTime);
    int link = (i.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) && t.ReparseTag == IO_REPARSE_TAG_SYMLINK;
    s->st_mode = link ? 0120777 : i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? 040755 : 0100644;
    AcquireSRWLockShared(&lk);
    for (struct modes *e = modes[s->st_ino & 1023]; e; e = e->next)
        if (e->ino == s->st_ino && !link) s->st_mode = (s->st_mode & 0170000) | e->m;
    ReleaseSRWLockShared(&lk);
    return 0;
}
static HANDLE peek(const char *p, int nofollow) {
    wchar_t *w = wide(p);
    HANDLE h = CreateFileW(w, FILE_READ_ATTRIBUTES, 7, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | (nofollow ? FILE_FLAG_OPEN_REPARSE_POINT : 0), NULL);
    free(w);
    return h;
}
static int pstat(const char *p, struct wp_st *s, int nofollow) {
    if (!*p) return fail(ENOENT);
    char *g = guest(p);
    if (g) { int r = sftp_stat(g, s, !nofollow); free(g); return r; }
    HANDLE h = peek(p, nofollow);
    if (h == INVALID_HANDLE_VALUE) return werr();
    int r = hstat(h, s);
    CloseHandle(h);
    return r;
}
int wp_fstatat(int dir, const char *p, struct wp_st *s, int f) {
    char *q = join(dir, p);
    if (!q) return -1;
    int r = pstat(q, s, f & NOLINK);
    free(q);
    return r;
}
int wp_fstat(int fd, struct wp_st *s) {
    struct vdir *d = vd(fd);
    if (d) return pstat(d->path, s, 0);
    if (RF(fd)) return sftp_fstat(fd - RBASE, s);
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) return fail(EBADF);
    if (GetFileType(h) != FILE_TYPE_DISK) { memset(s, 0, sizeof *s); s->st_mode = 010600; return 0; }
    return hstat(h, s);
}

// ---- open files
int wp_openat(int dir, const char *p, int f, wp_mode m) {
    char *q = join(dir, p);
    if (!q) return -1;
    struct wp_st s;
    int there = pstat(q, &s, 1) == 0;
    if (there && (s.st_mode & 0170000) == 0120000) {
        if (f & NOFOLLOW) { free(q); return fail(f & DIRECTORY ? ENOTDIR : ELOOP); }
        there = pstat(q, &s, 0) == 0;
    }
    if (there && (s.st_mode & 0170000) == 040000) {
        if (f & 3) { free(q); return fail(EISDIR); }
        char *a = wp_realpath(q, NULL);
        free(q);
        return a ? newdir(a) : -1;
    }
    if (f & DIRECTORY) { free(q); return fail(there ? ENOTDIR : ENOENT); }
    int rw = f & 3;
    char *g = guest(q);
    if (g) {
        int h = sftp_open(g, rw != _O_WRONLY, rw != _O_RDONLY, !!(f & _O_CREAT), !!(f & _O_EXCL), !!(f & _O_TRUNC), m);
        free(g); free(q);
        return h < 0 ? -1 : RBASE + h;
    }
    DWORD acc = rw == _O_RDONLY ? GENERIC_READ : rw == _O_WRONLY ? GENERIC_WRITE | FILE_READ_ATTRIBUTES | DELETE : GENERIC_READ | GENERIC_WRITE | DELETE;
    DWORD how = f & _O_CREAT ? (f & _O_EXCL ? CREATE_NEW : f & _O_TRUNC ? CREATE_ALWAYS : OPEN_ALWAYS) : f & _O_TRUNC ? TRUNCATE_EXISTING : OPEN_EXISTING;
    wchar_t *w = wide(q);
    free(q);
    HANDLE h = CreateFileW(w, acc, 7, NULL, how, FILE_ATTRIBUTE_NORMAL, NULL);
    // Who has it open may not share deleting: the emulator does not for its disks.
    if (h == INVALID_HANDLE_VALUE && GetLastError() == ERROR_SHARING_VIOLATION && acc & DELETE) h = CreateFileW(w, acc & ~DELETE, 7, NULL, how, FILE_ATTRIBUTE_NORMAL, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE) return werr();
    if (!there && (f & _O_CREAT) && hstat(h, &s) == 0) setmode_(s.st_ino, m);
    int fd = _open_osfhandle((intptr_t)h, (f & (3 | _O_APPEND)) | _O_BINARY | _O_NOINHERIT);
    if (fd < 0) CloseHandle(h);
    return fd;
}
int wp_close(int fd) {
    struct vdir *d = vd(fd);
    if (RF(fd)) return sftp_close(fd - RBASE);
    if (!d) return _close(fd);
    AcquireSRWLockExclusive(&lk);
    free(d->path); d->used = 0;
    ReleaseSRWLockExclusive(&lk);
    return 0;
}
int wp_dup(int fd) { struct vdir *d = vd(fd); return d ? newdir(_strdup(d->path)) : _dup(fd); }
int64_t wp_read(int fd, void *b, size_t n) { if (vd(fd)) return fail(EISDIR); if (RF(fd)) return sftp_read(fd - RBASE, b, n); return _read(fd, b, n > 1 << 30 ? 1 << 30 : (unsigned)n); }
int64_t wp_write(int fd, const void *b, size_t n) { if (RF(fd)) return sftp_write(fd - RBASE, b, n); return _write(fd, b, n > 1 << 30 ? 1 << 30 : (unsigned)n); }
static int64_t at(int fd, void *b, size_t n, wp_off o, int wr) {
    if (RF(fd)) { sftp_seek(fd - RBASE, o, 0); return wr ? sftp_write(fd - RBASE, b, n) : sftp_read(fd - RBASE, b, n); }
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) return fail(EBADF);
    LARGE_INTEGER z = {0}, was;
    SetFilePointerEx(h, z, &was, FILE_CURRENT);
    OVERLAPPED v = {0};
    v.Offset = (DWORD)o; v.OffsetHigh = (DWORD)(o >> 32);
    DWORD got = 0;
    if (n > 1 << 30) n = 1 << 30;
    BOOL ok = wr ? WriteFile(h, b, (DWORD)n, &got, &v) : ReadFile(h, b, (DWORD)n, &got, &v);
    DWORD e = GetLastError();
    SetFilePointerEx(h, was, NULL, FILE_BEGIN);
    if (ok) return got;
    if (!wr && e == ERROR_HANDLE_EOF) return 0;
    SetLastError(e);
    return werr();
}
int64_t wp_pread(int fd, void *b, size_t n, wp_off o) { return at(fd, b, n, o, 0); }
int64_t wp_pwrite(int fd, const void *b, size_t n, wp_off o) { return at(fd, (void *)b, n, o, 1); }
wp_off wp_lseek(int fd, wp_off o, int w) {
    if (RF(fd)) return w == 3 || w == 4 ? fail(EINVAL) : sftp_seek(fd - RBASE, o, w);
    if (w != 3 && w != 4) return _lseeki64(fd, o, w);
    // SEEK_DATA, SEEK_HOLE. What Windows still holds in memory may be reported as a hole: write it out first.
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    LARGE_INTEGER z;
    if (!GetFileSizeEx(h, &z)) return werr();
    if (o >= z.QuadPart) return fail(ENXIO);
    FlushFileBuffers(h);
    FILE_ALLOCATED_RANGE_BUFFER q, r[1];
    DWORD got = 0;
    q.FileOffset.QuadPart = o; q.Length.QuadPart = z.QuadPart - o;
    if (!DeviceIoControl(h, FSCTL_QUERY_ALLOCATED_RANGES, &q, sizeof q, r, sizeof r, &got, NULL) && GetLastError() != ERROR_MORE_DATA) return werr();
    if (!got) return w == 3 ? fail(ENXIO) : _lseeki64(fd, o, SEEK_SET);
    wp_off a = r[0].FileOffset.QuadPart, e = a + r[0].Length.QuadPart;
    if (e > z.QuadPart) e = z.QuadPart;
    return _lseeki64(fd, w == 3 ? (a > o ? a : o) : (a > o ? o : e), SEEK_SET);
}
int wp_fsync(int fd) {
    if (vd(fd)) return 0;
    if (RF(fd)) return sftp_fsync(fd - RBASE);
    return FlushFileBuffers((HANDLE)_get_osfhandle(fd)) || GetLastError() == ERROR_ACCESS_DENIED ? 0 : werr();
}
int wp_ftruncate(int fd, wp_off n) {
    if (RF(fd)) return sftp_ftruncate(fd - RBASE, n);
    FILE_END_OF_FILE_INFO i;
    i.EndOfFile.QuadPart = n;
    return SetFileInformationByHandle((HANDLE)_get_osfhandle(fd), FileEndOfFileInfo, &i, sizeof i) ? 0 : werr();
}
int wp_punch(int fd, wp_off o, wp_off n) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    DWORD g;
    FILE_ZERO_DATA_INFORMATION z;
    z.FileOffset.QuadPart = o; z.BeyondFinalZero.QuadPart = o + n;
    DeviceIoControl(h, FSCTL_SET_SPARSE, NULL, 0, NULL, 0, &g, NULL);
    return DeviceIoControl(h, FSCTL_SET_ZERO_DATA, &z, sizeof z, NULL, 0, &g, NULL) ? 0 : werr();
}
int wp_flock(int fd, int op) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    OVERLAPPED v = {0};
    v.OffsetHigh = 0x7fffffff;
    if (op & 8) { UnlockFileEx(h, 0, 1, 0, &v); return 0; }
    if (LockFileEx(h, (op & 2 ? LOCKFILE_EXCLUSIVE_LOCK : 0) | (op & 4 ? LOCKFILE_FAIL_IMMEDIATELY : 0), 0, 1, 0, &v)) return 0;
    return fail(EWOULDBLOCK);
}
void *wp_mmap_ro(int fd, size_t n, wp_off o) {
    HANDLE m = CreateFileMappingW((HANDLE)_get_osfhandle(fd), NULL, PAGE_READONLY, 0, 0, NULL);
    if (!m) { werr(); return NULL; }
    void *p = MapViewOfFile(m, FILE_MAP_READ, (DWORD)(o >> 32), (DWORD)o, n);
    if (!p) werr();
    CloseHandle(m);
    return p;
}
int wp_munmap(void *p, size_t n) { (void)n; return UnmapViewOfFile(p) ? 0 : werr(); }

// ---- names in folders
int wp_mkdirat(int dir, const char *p, wp_mode m) {
    char *q = join(dir, p);
    if (!q) return -1;
    char *g = guest(q);
    if (g) { int r = sftp_mkdir(g, m); free(g); free(q); return r; }
    wchar_t *w = wide(q);
    BOOL ok = CreateDirectoryW(w, NULL);
    free(w);
    int r = ok ? 0 : werr();
    struct wp_st s;
    if (ok && !pstat(q, &s, 1)) setmode_(s.st_ino, m);
    free(q);
    return r;
}
int wp_unlinkat(int dir, const char *p, int f) {
    char *q = join(dir, p);
    if (!q) return -1;
    char *g = guest(q);
    if (g) { int r = sftp_remove(g, f & REMOVEDIR); free(g); free(q); return r; }
    wchar_t *w = wide(q);
    free(q);
    DWORD a = GetFileAttributesW(w);
    if (a == INVALID_FILE_ATTRIBUTES) { free(w); return werr(); }
    int d = (a & FILE_ATTRIBUTE_DIRECTORY) && !(a & FILE_ATTRIBUTE_REPARSE_POINT);
    if (d != !!(f & REMOVEDIR)) { free(w); return fail(d ? EPERM : ENOTDIR); }
    if (a & FILE_ATTRIBUTE_READONLY) SetFileAttributesW(w, a & ~FILE_ATTRIBUTE_READONLY);
    HANDLE h = CreateFileW(w, DELETE, 7, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE) return werr();
    FILE_DISPOSITION_INFO_EX i = { FILE_DISPOSITION_FLAG_DELETE | FILE_DISPOSITION_FLAG_POSIX_SEMANTICS };
    int r = SetFileInformationByHandle(h, FileDispositionInfoEx, &i, sizeof i) ? 0 : werr();
    CloseHandle(h);
    return r;
}
int wp_renameat(int d1, const char *a, int d2, const char *b, int exclusive) {
    char *x = join(d1, a), *y = join(d2, b);
    if (!x || !y) { free(x); free(y); return -1; }
    char *gx = guest(x), *gy = guest(y);
    if (gx || gy) {
        struct wp_st t;
        int r = !gx || !gy ? fail(EXDEV) : exclusive && !sftp_stat(gy, &t, 0) ? fail(EEXIST) : sftp_rename(gx, gy);
        free(gx); free(gy); free(x); free(y);
        return r;
    }
    wchar_t *w = wide(x), *v = wide(y);
    free(x); free(y);
    int r = -1;
    HANDLE h = CreateFileW(w, DELETE | SYNCHRONIZE, 7, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (h == INVALID_HANDLE_VALUE) werr();
    else {
        size_t n = wcslen(v) * sizeof *v;
        FILE_RENAME_INFO *i = calloc(1, sizeof *i + n);
        i->Flags = 2 /* POSIX semantics */ | (exclusive ? 0 : 1);
        i->FileNameLength = (DWORD)n;
        memcpy(i->FileName, v, n);
        r = SetFileInformationByHandle(h, FileRenameInfoEx, i, (DWORD)(sizeof *i + n)) ? 0 : werr();
        free(i);
        CloseHandle(h);
    }
    free(w); free(v);
    return r;
}
int wp_linkat(int d1, const char *a, int d2, const char *b) {
    char *x = join(d1, a), *y = join(d2, b);
    char *gx = guest(x), *gy = guest(y);
    if (gx || gy) { int r = gx && gy ? sftp_link(gx, gy) : fail(EXDEV); free(gx); free(gy); free(x); free(y); return r; }
    wchar_t *w = wide(x), *v = wide(y);
    free(x); free(y);
    BOOL ok = CreateHardLinkW(v, w, NULL);
    free(w); free(v);
    return ok ? 0 : werr();
}
int wp_symlinkat(const char *to, int dir, const char *p) {
    char *q = join(dir, p);
    if (!q) return -1;
    char *g = guest(q);
    if (g) { int r = sftp_symlink(to, g); free(g); free(q); return r; }
    wchar_t *w = wide(q);
    free(q);
    int n = MultiByteToWideChar(CP_UTF8, 0, to, -1, NULL, 0);
    wchar_t *t = malloc(n * sizeof *t);
    MultiByteToWideChar(CP_UTF8, 0, to, -1, t, n);
    BOOL ok = CreateSymbolicLinkW(w, t, 2);
    free(w); free(t);
    return ok ? 0 : werr();
}
int64_t wp_readlinkat(int dir, const char *p, char *b, size_t n) {
    char *q = join(dir, p);
    if (!q) return -1;
    char *g = guest(q);
    if (g) { int64_t r = sftp_readlink(g, b, n); free(g); free(q); return r; }
    HANDLE h = peek(q, 1);
    free(q);
    if (h == INVALID_HANDLE_VALUE) return werr();
    char *r = malloc(MAXIMUM_REPARSE_DATA_BUFFER_SIZE);
    DWORD got;
    BOOL ok = DeviceIoControl(h, FSCTL_GET_REPARSE_POINT, NULL, 0, r, MAXIMUM_REPARSE_DATA_BUFFER_SIZE, &got, NULL);
    CloseHandle(h);
    if (!ok || *(ULONG *)r != IO_REPARSE_TAG_SYMLINK) { free(r); return fail(EINVAL); }
    USHORT *u = (USHORT *)(r + 8);
    wchar_t *w = calloc(u[3] + 2, 1);
    memcpy(w, r + 20 + u[2], u[3]);
    char *o = utf8(w);
    size_t l = strlen(o);
    if (l > n) l = n;
    memcpy(b, o, l);
    free(o); free(w); free(r);
    return (int64_t)l;
}
int wp_fchmod(int fd, wp_mode m) { if (RF(fd)) return sftp_fchmod(fd - RBASE, m); struct vdir *d = vd(fd); if (d) return wp_fchmodat(CWD, d->path, m); struct wp_st s; if (wp_fstat(fd, &s)) return -1; setmode_(s.st_ino, m); return 0; }
static int gattr(int dir, const char *p, int link, int own, uint32_t x, uint32_t y) {   // 1: not in the phone
    char *q = join(dir, p), *g = q ? guest(q) : NULL;
    int r = g ? sftp_setattr(g, link, own, x, y) : 1;
    free(q); free(g);
    return r;
}
int wp_fchmodat(int dir, const char *p, wp_mode m) { int k = gattr(dir, p, 0, 0, m, 0); if (k <= 0) return k; struct wp_st s; if (wp_fstatat(dir, p, &s, 0)) return -1; setmode_(s.st_ino, m); return 0; }
int wp_fchown(int fd, uint32_t u, uint32_t g) { if (RF(fd)) return sftp_fchown(fd - RBASE, u, g); struct vdir *d = vd(fd); if (d) return wp_fchownat(CWD, d->path, u, g); struct wp_st s; return wp_fstat(fd, &s); }
int wp_fchownat(int dir, const char *p, uint32_t u, uint32_t g) { struct wp_st s; if (wp_fstatat(dir, p, &s, NOLINK)) return -1; int k = gattr(dir, p, (s.st_mode & 0170000) == 0120000, 1, u, g); return k > 0 ? 0 : k; }

struct wp_dir { char *names, *next; int fd; wchar_t *pat; HANDLE h; WIN32_FIND_DATAW d; struct wp_dirent e; };
wp_dir *wp_fdopendir(int fd) {
    struct vdir *v = vd(fd);
    if (!v) { errno = ENOTDIR; return NULL; }
    wp_dir *d = calloc(1, sizeof *d);
    d->fd = fd; d->h = INVALID_HANDLE_VALUE;
    char *g = guest(v->path);
    if (g) { d->names = d->next = sftp_list(g); free(g); if (!d->names) { free(d); return NULL; } return d; }
    wchar_t *w = wide(v->path);
    d->pat = malloc((wcslen(w) + 3) * sizeof *w);
    wcscpy(d->pat, w); wcscat(d->pat, L"\\*");
    free(w);
    return d;
}
wp_dir *wp_opendir(const char *p) { int fd = wp_openat(CWD, p, DIRECTORY, 0); return fd < 0 ? NULL : wp_fdopendir(fd); }
void wp_rewinddir(wp_dir *d) { if (d->names) { d->next = d->names; return; } if (d->h != INVALID_HANDLE_VALUE) FindClose(d->h); d->h = INVALID_HANDLE_VALUE; }
struct wp_dirent *wp_readdir(wp_dir *d) {
    if (d->names) {
        if (!*d->next) return NULL;
        strncpy(d->e.d_name, d->next, 1023); d->next += strlen(d->next) + 1;
        d->e.d_namlen = (uint16_t)strlen(d->e.d_name); d->e.d_type = 0; d->e.d_ino = 1;
        return &d->e;
    }
    if (d->h == INVALID_HANDLE_VALUE) {
        d->h = FindFirstFileW(d->pat, &d->d);
        if (d->h == INVALID_HANDLE_VALUE) return NULL;
    } else if (!FindNextFileW(d->h, &d->d)) return NULL;
    char *n = utf8(d->d.cFileName);
    strncpy(d->e.d_name, n, 1023);
    free(n);
    d->e.d_namlen = (uint16_t)strlen(d->e.d_name);
    d->e.d_type = d->d.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT ? 10 : d->d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? 4 : 8;
    d->e.d_ino = 1;
    return &d->e;
}
int wp_closedir(wp_dir *d) { wp_rewinddir(d); wp_close(d->fd); free(d->pat); free(d->names); free(d); return 0; }

int wp_statfs(const char *p, struct wp_fs *s) {
    char *g = guest(p);
    if (g) { free(g); s->f_bsize = 4096; s->f_blocks = s->f_bfree = s->f_bavail = 1 << 24; s->f_type = 1; return 0; }
    wchar_t *w = wide(p);
    ULARGE_INTEGER a, t, f;
    BOOL ok = GetDiskFreeSpaceExW(w, &a, &t, &f);
    free(w);
    if (!ok) return werr();
    s->f_bsize = 4096; s->f_blocks = t.QuadPart / 4096; s->f_bfree = f.QuadPart / 4096; s->f_bavail = a.QuadPart / 4096; s->f_type = 0;
    return 0;
}
static char *final(HANDLE h) {
    wchar_t w[4096];
    DWORD n = GetFinalPathNameByHandleW(h, w, 4096, 0);
    if (!n || n >= 4096) { werr(); return NULL; }
    char *o = utf8(w + (wcsncmp(w, L"\\\\?\\", 4) ? 0 : 4));
    for (char *c = o; *c; c++) if (*c == '\\') *c = '/';
    return o;
}
int wp_fdpath(int fd, char *b, size_t n) {
    struct vdir *d = vd(fd);
    if (RF(fd)) return fail(ENOTSUP);
    char *o = d ? _strdup(d->path) : final((HANDLE)_get_osfhandle(fd));
    if (!o) return -1;
    if (strlen(o) >= n) { free(o); return fail(ERANGE); }
    strcpy(b, o);
    free(o);
    return 0;
}
int wp_fstatfs(int fd, struct wp_fs *s) {
    char p[8192];
    if (wp_fdpath(fd, p, sizeof p)) return -1;
    if (!vd(fd)) { char *c = strrchr(p, '/'); if (c) *c = 0; }
    return wp_statfs(p, s);
}
char *wp_realpath(const char *p, char *out) {
    char *g = guest(p);
    if (g) { free(g); char *c = clean(p); if (!out) return c; strcpy(out, c); free(c); return out; }
    HANDLE h = peek(p, 0);
    if (h == INVALID_HANDLE_VALUE) { werr(); return NULL; }
    char *o = final(h);
    CloseHandle(h);
    if (!o || !out) return o;
    strcpy(out, o);
    free(o);
    return out;
}
static void fill(char *t) {
    static const char a[] = "abcdefghijklmnopqrstuvwxyz0123456789";
    static LONG k;
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    uint64_t x = c.QuadPart * 6364136223846793005ULL + _getpid() + (uint64_t)InterlockedIncrement(&k) * 0x9e3779b97f4a7c15ULL;
    for (size_t n = strlen(t), i = 0; i < 6; i++) { t[n - 1 - i] = a[(x >> 20) % 36]; x = x * 6364136223846793005ULL + 1; }
}
char *wp_mkdtemp(char *t) {
    for (int i = 0; i < 100; i++) { fill(t); if (!wp_mkdirat(CWD, t, 0700)) return t; if (errno != EEXIST) return NULL; }
    return NULL;
}
int wp_mkstemp(char *t) {
    for (int i = 0; i < 100; i++) { fill(t); int fd = wp_openat(CWD, t, _O_RDWR | _O_CREAT | _O_EXCL, 0600); if (fd >= 0 || errno != EEXIST) return fd; }
    return -1;
}
int wp_access(const char *p, int m) { struct wp_st s; (void)m; return pstat(p, &s, 0); }
void *wp_memmem(const void *h, size_t n, const void *s, size_t m) {
    const char *a = h, *e = a + n;
    if (!m) return (void *)a;
    while ((size_t)(e - a) >= m && (a = memchr(a, *(const char *)s, e - a - m + 1))) { if (!memcmp(a, s, m)) return (void *)a; a++; }
    return NULL;
}
int wp_exepath(char *b, size_t n) {
    wchar_t w[4096];
    if (!GetModuleFileNameW(NULL, w, 4096)) return -1;
    char *o = utf8(w);
    for (char *c = o; *c; c++) if (*c == '\\') *c = '/';
    int ok = strlen(o) < n;
    if (ok) strcpy(b, o);
    free(o);
    return ok ? 0 : -1;
}

int64_t wp_part(const char *path, uint64_t offset, void *bytes, size_t length, int write) {
    static __declspec(thread) HANDLE h;
    static __declspec(thread) char *name;
    FILE_STANDARD_INFO i;
    if (h && (strcmp(name, path) || !GetFileInformationByHandleEx(h, FileStandardInfo, &i, sizeof i) || i.DeletePending || !i.NumberOfLinks)) {
        CloseHandle(h); free(name); h = NULL; name = NULL;
    }
    if (!h) {
        wchar_t *w = wide(path);
        HANDLE n = CreateFileW(w, GENERIC_READ | GENERIC_WRITE, 7, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        if (n == INVALID_HANDLE_VALUE && !write) n = CreateFileW(w, GENERIC_READ, 7, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        free(w);
        if (n == INVALID_HANDLE_VALUE) return werr();
        h = n; name = _strdup(path);
    }
    size_t done = 0;
    while (done < length) {
        OVERLAPPED o = {0};
        DWORD n = 0, want = length - done > 1 << 30 ? 1 << 30 : (DWORD)(length - done);
        o.Offset = (DWORD)(offset + done); o.OffsetHigh = (DWORD)((offset + done) >> 32);
        if (!(write ? WriteFile(h, (char *)bytes + done, want, &n, &o) : ReadFile(h, (char *)bytes + done, want, &n, &o))) {
            if (!write && GetLastError() == ERROR_HANDLE_EOF) break;
            return werr();
        }
        if (!n) break;
        done += n;
    }
    return (int64_t)done;
}
