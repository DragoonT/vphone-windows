#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
char *strsep(char **s, const char *d) { char *b = *s; if (!b) return NULL; char *e = b + strcspn(b, d); if (*e) { *e = 0; *s = e + 1; } else *s = NULL; return b; }
char *realpath(const char *p, char *o) { struct stat st; if (stat(p, &st)) return NULL; return _fullpath(o, p, 260); }
