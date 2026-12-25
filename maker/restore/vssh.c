/* vssh.exe PORT COMMAND...: runs a command in the phone being made, over the SSH ramdisk's server that
   usbhost.py offers on 127.0.0.1:PORT, with this program's stdin, stdout, stderr and the command's exit
   code. The ramdisk's password is the public default of its tools. Windows has an ssh.exe of its own only
   as an optional part, and old versions of it cannot be given a password by a program. */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libssh2.h>
enum { ROOM = 1 << 22 };
static char ring[ROOM]; static size_t head, tail; static int ended; static CRITICAL_SECTION cs; static HANDLE more, room;
static DWORD WINAPI reader(void *x) {   /* stdin, as fast as there is room */
    static char b[1 << 16]; DWORD n; HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    while (ReadFile(in, b, sizeof b, &n, NULL) && n) {
        size_t o = 0;
        while (o < n) {
            EnterCriticalSection(&cs); size_t f = ROOM - (tail - head); if (f > n - o) f = n - o;
            for (size_t i = 0; i < f; i++) ring[(tail + i) % ROOM] = b[o + i];
            tail += f; LeaveCriticalSection(&cs); o += f; SetEvent(more); if (!f) WaitForSingleObject(room, 1000);
        }
    }
    EnterCriticalSection(&cs); ended = 1; LeaveCriticalSection(&cs); SetEvent(more); return 0;
}
static void put(int fd, const char *b, int n) { while (n > 0) { int r = _write(fd, b, n); if (r <= 0) ExitProcess(255); b += r; n -= r; } }
static int bad(LIBSSH2_SESSION *s, const char *what) { char *m = NULL; if (s) libssh2_session_last_error(s, &m, NULL, 0); fprintf(stderr, "vssh: %s%s%s\n", what, m ? ": " : "", m ? m : ""); return 255; }
int main(int ac, char **av) {
    if (ac < 3) return bad(NULL, "usage: vssh PORT COMMAND...");
    WSADATA w; WSAStartup(0x202, &w); InitializeCriticalSection(&cs); more = CreateEventW(NULL, FALSE, FALSE, NULL); room = CreateEventW(NULL, FALSE, FALSE, NULL);
    _setmode(0, _O_BINARY); _setmode(1, _O_BINARY); _setmode(2, _O_BINARY);
    size_t n = 1; for (int i = 2; i < ac; i++) n += strlen(av[i]) + 1;
    char *cmd = calloc(n, 1); for (int i = 2; i < ac; i++) { if (i > 2) strcat(cmd, " "); strcat(cmd, av[i]); }
    SOCKET k = socket(AF_INET, SOCK_STREAM, 0); struct sockaddr_in a = {0}; int one = 1, r;
    a.sin_family = AF_INET; a.sin_port = htons((unsigned short)atoi(av[1])); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); setsockopt(k, IPPROTO_TCP, TCP_NODELAY, (char *)&one, sizeof one);
    if (connect(k, (struct sockaddr *)&a, sizeof a)) return bad(NULL, "nothing answers on the port");
    libssh2_init(0); LIBSSH2_SESSION *s = libssh2_session_init(); libssh2_session_set_timeout(s, 60000);
    if (libssh2_session_handshake(s, k)) return bad(s, "handshake");
    const char *pw = getenv("VPHONE_SSH_PASSWORD"); if (!pw) pw = "alpine";
    if (libssh2_userauth_password(s, "root", pw)) return bad(s, "sign-in");
    LIBSSH2_CHANNEL *c = libssh2_channel_open_ex(s, "session", 7, 16 << 20, 32768, NULL, 0); if (!c) return bad(s, "channel");
    if (libssh2_channel_exec(c, cmd)) return bad(s, "command");
    libssh2_session_set_timeout(s, 0); libssh2_session_set_blocking(s, 0); CreateThread(NULL, 0, reader, NULL, 0, NULL);
    WSAEVENT net = WSACreateEvent(); WSAEventSelect(k, net, FD_READ | FD_WRITE | FD_CLOSE); static char b[1 << 16]; int eof = 0;
    for (;;) {
        int busy = 0;
        while ((r = (int)libssh2_channel_read(c, b, sizeof b)) > 0) { put(1, b, r); busy = 1; }
        if (r < 0 && r != LIBSSH2_ERROR_EAGAIN) return bad(s, "read");
        while ((r = (int)libssh2_channel_read_stderr(c, b, sizeof b)) > 0) { put(2, b, r); busy = 1; }
        if (libssh2_channel_eof(c)) break;
        EnterCriticalSection(&cs); size_t have = tail - head, at = head % ROOM; int last = ended; LeaveCriticalSection(&cs);
        if (have) {
            size_t m = ROOM - at < have ? ROOM - at : have; if (m > 32000) m = 32000;
            r = (int)libssh2_channel_write(c, ring + at, m);
            if (r > 0) { EnterCriticalSection(&cs); head += r; LeaveCriticalSection(&cs); SetEvent(room); busy = 1; }
            else if (r < 0 && r != LIBSSH2_ERROR_EAGAIN) return bad(s, "write");
        } else if (last && !eof) { r = libssh2_channel_send_eof(c); if (r != LIBSSH2_ERROR_EAGAIN) eof = 1; }
        if (!busy) { HANDLE h[2] = { net, more }; WaitForMultipleObjects(2, h, FALSE, 200); WSAResetEvent(net); }
    }
    WSAEventSelect(k, net, 0); u_long off = 0; ioctlsocket(k, FIONBIO, &off);
    libssh2_session_set_blocking(s, 1); libssh2_session_set_timeout(s, 10000); libssh2_channel_close(c); libssh2_channel_wait_closed(c);
    r = libssh2_channel_get_exit_status(c); char *sig = NULL; libssh2_channel_get_exit_signal(c, &sig, NULL, NULL, NULL, NULL, NULL);
    ExitProcess(sig ? 254 : r);
}
