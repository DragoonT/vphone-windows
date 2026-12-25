#pragma once
#include <wchar.h>
#include "winposix.h"
int sftp_start(const wchar_t *command);
int sftp_stat(const char *p, struct wp_st *s, int follow);
int sftp_open(const char *p, int rd, int wr, int creat, int excl, int trunc, uint32_t mode);
int sftp_close(int h);
int sftp_fstat(int h, struct wp_st *s);
int64_t sftp_read(int h, void *b, size_t n);
int64_t sftp_write(int h, const void *b, size_t n);
int64_t sftp_seek(int h, int64_t o, int w);
int sftp_ftruncate(int h, int64_t n);
int sftp_fchmod(int h, uint32_t m);
int sftp_fchown(int h, uint32_t u, uint32_t g);
int sftp_fsync(int h);
int sftp_mkdir(const char *p, uint32_t m);
int sftp_remove(const char *p, int dir);
int sftp_rename(const char *a, const char *b);
int sftp_link(const char *a, const char *b);
int sftp_symlink(const char *target, const char *p);
int64_t sftp_readlink(const char *p, char *b, size_t n);
int sftp_setattr(const char *p, int link, int own, uint32_t x, uint32_t y);
char *sftp_list(const char *p);
