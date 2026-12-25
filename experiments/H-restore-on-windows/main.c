#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <winsock2.h>
#include <fcntl.h>
#include "vphone_restore_bridge.h"
#include <libimobiledevice-glue/thread.h>
extern mutex_t prog_mutex;
static time_t t0;
static void lg(int l, const char *m, void *c) { fprintf(stderr, "%5lld %s", (long long)(time(NULL) - t0), m); size_t n = strlen(m); if (!n || m[n-1] != '\n') fputc('\n', stderr); fflush(stderr); }
static void pr(int s, double p, void *c) { static int ls = -1, lp = -1; int q = (int)(p * 20); if (s != ls || q != lp) { ls = s; lp = q; fprintf(stderr, "%5lld STEP %s %d%%\n", (long long)(time(NULL) - t0), vphone_restore_step_name(s), q * 5); fflush(stderr); } }
int main(int ac, char **av) {
    if (ac < 4) { fprintf(stderr, "restore RESTORE_DIR CACHE_DIR ECID [no-restore]\n"); return 2; }
    _fmode = _O_BINARY; mutex_init(&prog_mutex); WSADATA w; WSAStartup(0x202, &w); t0 = time(NULL);
    struct vphone_restore_options o = {0}; o.restore_dir = av[1]; o.cache_dir = av[2]; o.ecid = strtoull(av[3], NULL, 16);
    o.erase = true; o.no_restore = ac > 4; o.debug_level = getenv("RESTORE_DEBUG") ? 1 : 0; o.log_cb = lg; o.progress_cb = pr;
    int r = vphone_restore_run(&o); fprintf(stderr, "%5lld RESULT %d %s\n", (long long)(time(NULL) - t0), r, vphone_restore_error_string(r)); return r ? 1 : 0;
}
