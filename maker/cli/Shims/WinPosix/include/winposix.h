// The file calls that vphone-cli makes and Windows does not have, with their POSIX meaning. Paths are UTF-8.
// A directory has a descriptor of its own kind. Files in the phone can stand behind one later.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <time.h>
typedef int64_t wp_off;
typedef uint32_t wp_mode;
struct wp_st { uint64_t st_dev, st_ino; wp_mode st_mode; uint32_t st_nlink, st_uid, st_gid; wp_off st_size; int64_t st_blocks, st_blksize; struct timespec st_mtimespec, st_atimespec, st_ctimespec; };
struct wp_fs { uint32_t f_bsize; uint64_t f_blocks, f_bfree, f_bavail; uint32_t f_type; };
struct wp_dirent { uint64_t d_ino; uint8_t d_type; uint16_t d_namlen; char d_name[1024]; };
typedef struct wp_dir wp_dir;
int wp_openat(int dir, const char *p, int f, wp_mode m);
int wp_close(int fd);
int wp_dup(int fd);
int64_t wp_read(int fd, void *b, size_t n);
int64_t wp_write(int fd, const void *b, size_t n);
int64_t wp_pread(int fd, void *b, size_t n, wp_off o);
int64_t wp_pwrite(int fd, const void *b, size_t n, wp_off o);
wp_off wp_lseek(int fd, wp_off o, int w);
int wp_fsync(int fd);
int wp_ftruncate(int fd, wp_off n);
int wp_fstat(int fd, struct wp_st *s);
int wp_fstatat(int dir, const char *p, struct wp_st *s, int f);
int wp_mkdirat(int dir, const char *p, wp_mode m);
int wp_unlinkat(int dir, const char *p, int f);
int wp_renameat(int d1, const char *a, int d2, const char *b, int exclusive);
int wp_linkat(int d1, const char *a, int d2, const char *b);
int wp_symlinkat(const char *to, int dir, const char *p);
int64_t wp_readlinkat(int dir, const char *p, char *b, size_t n);
int wp_fchmod(int fd, wp_mode m);
int wp_fchmodat(int dir, const char *p, wp_mode m);
int wp_fchown(int fd, uint32_t u, uint32_t g);
int wp_fchownat(int dir, const char *p, uint32_t u, uint32_t g);
wp_dir *wp_fdopendir(int fd);
wp_dir *wp_opendir(const char *p);
struct wp_dirent *wp_readdir(wp_dir *d);
int wp_closedir(wp_dir *d);
void wp_rewinddir(wp_dir *d);
int wp_fstatfs(int fd, struct wp_fs *s);
int wp_statfs(const char *p, struct wp_fs *s);
char *wp_realpath(const char *p, char *out);
char *wp_mkdtemp(char *t);
int wp_mkstemp(char *t);
int wp_flock(int fd, int op);
int wp_punch(int fd, wp_off o, wp_off n);
int wp_fdpath(int fd, char *b, size_t n);
int wp_access(const char *p, int m);
void *wp_mmap_ro(int fd, size_t n, wp_off o);
int wp_munmap(void *p, size_t n);
void *wp_memmem(const void *h, size_t n, const void *s, size_t m);
int wp_exepath(char *b, size_t n);
// From now on the folder `local` is `guest` in the phone. VPHONE_SFTP: the command that connects to its sftp-server.
int wp_mount(const char *local, const char *guest);
int wp_unmount(const char *local);
// Reads (write 0) or writes a part of a file on this PC, and keeps the file open for the thread's next one: opening it
// for each of the 200,000 pages that an iPhone Duo's cache changes in takes 15 minutes. The bytes moved, or -1.
int64_t wp_part(const char *path, uint64_t offset, void *bytes, size_t length, int write);
