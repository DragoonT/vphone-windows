/* libusb-1.0's functions that libirecovery uses, over TCP to usbhost.py (trial: a restore without WSL). */
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libusb-1.0/libusb.h>
enum { OP_LIST = 1, OP_CTRL = 2, OP_BULK = 3, OP_RESET = 4 };
struct libusb_context { libusb_hotplug_callback_fn cb; void *user; uint32_t seen; struct libusb_device *dev; };
struct libusb_device { uint32_t stage; struct libusb_device_descriptor d; LONG refs; };
struct libusb_device_handle { struct libusb_device *dev; };
static SOCKET s = INVALID_SOCKET; static CRITICAL_SECTION cs; static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK init_cs(PINIT_ONCE a, PVOID b, PVOID *c) { WSADATA w; WSAStartup(0x202, &w); InitializeCriticalSection(&cs); return TRUE; }
static int all(char *p, int n, int out) { while (n) { int r = out ? send(s, p, n, 0) : recv(s, p, n, 0); if (r <= 0) return -1; p += r; n -= r; } return 0; }
/* request: op, stage, ep, timeout, want, length, data; answer: status, length, data */
static int rpc(uint32_t op, uint32_t stage, uint32_t ep, uint32_t timeout, uint32_t want, const void *setup, const void *data, uint32_t len, void *in, uint32_t cap) {
    int ret = LIBUSB_ERROR_NO_DEVICE; InitOnceExecuteOnce(&once, init_cs, NULL, NULL); EnterCriticalSection(&cs);
    if (s == INVALID_SOCKET) {
        struct sockaddr_in a = {0}; const char *p = getenv("VUSB_RPC_PORT"); int one = 1;
        a.sin_family = AF_INET; a.sin_port = htons(p ? atoi(p) : 3241); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        s = socket(AF_INET, SOCK_STREAM, 0); setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char *)&one, sizeof one);
        if (connect(s, (struct sockaddr *)&a, sizeof a)) { closesocket(s); s = INVALID_SOCKET; goto out; }
    }
    uint32_t h[6] = { op, stage, ep, timeout, want, len + 8 }; char st[8] = {0}; if (setup) memcpy(st, setup, 8);
    int32_t r[2];
    if (all((char *)h, sizeof h, 1) || all(st, 8, 1) || (len && all((char *)data, len, 1)) || all((char *)r, 8, 0)) { closesocket(s); s = INVALID_SOCKET; goto out; }
    char *tmp = malloc(r[1] + 1); if (r[1] && all(tmp, r[1], 0)) { free(tmp); closesocket(s); s = INVALID_SOCKET; goto out; }
    if (in) memcpy(in, tmp, (uint32_t)r[1] < cap ? (uint32_t)r[1] : cap);
    free(tmp); ret = r[0];
out: LeaveCriticalSection(&cs); return ret;
}
static struct libusb_device *current(void) {
    struct { uint32_t stage; uint8_t d[18]; } __attribute__((packed)) a; memset(&a, 0, sizeof a);
    if (rpc(OP_LIST, 0, 0, 0, 0, NULL, NULL, 0, &a, sizeof a) != 22) return NULL;
    struct libusb_device *d = calloc(1, sizeof *d); d->stage = a.stage; memcpy(&d->d, a.d, 18); d->refs = 1; return d;
}
int LIBUSB_CALL libusb_init(libusb_context **c) { if (c) *c = calloc(1, sizeof **c); return 0; }
void LIBUSB_CALL libusb_exit(libusb_context *c) { (void)c; }
ssize_t LIBUSB_CALL libusb_get_device_list(libusb_context *c, libusb_device ***l) { struct libusb_device *d = current(); *l = calloc(2, sizeof **l); if (d) (*l)[0] = d; return d ? 1 : 0; }
libusb_device *LIBUSB_CALL libusb_ref_device(libusb_device *d) { InterlockedIncrement(&d->refs); return d; }
void LIBUSB_CALL libusb_unref_device(libusb_device *d) { if (d && !InterlockedDecrement(&d->refs)) free(d); }
void LIBUSB_CALL libusb_free_device_list(libusb_device **l, int u) { if (!l) return; if (u && l[0]) libusb_unref_device(l[0]); free(l); }
int LIBUSB_CALL libusb_get_device_descriptor(libusb_device *d, struct libusb_device_descriptor *o) { *o = d->d; return 0; }
uint8_t LIBUSB_CALL libusb_get_bus_number(libusb_device *d) { (void)d; return 1; }
uint8_t LIBUSB_CALL libusb_get_device_address(libusb_device *d) { return d->stage % 120 + 1; }
int LIBUSB_CALL libusb_open(libusb_device *d, libusb_device_handle **h) { *h = calloc(1, sizeof **h); (*h)->dev = libusb_ref_device(d); return 0; }
void LIBUSB_CALL libusb_close(libusb_device_handle *h) { if (h) { libusb_unref_device(h->dev); free(h); } }
int LIBUSB_CALL libusb_control_transfer(libusb_device_handle *h, uint8_t t, uint8_t r, uint16_t v, uint16_t i, unsigned char *d, uint16_t n, unsigned int to) {
    uint8_t st[8] = { t, r, v & 255, v >> 8, i & 255, i >> 8, n & 255, n >> 8 }; int in = t & 0x80;
    return rpc(OP_CTRL, h->dev->stage, 0, to, n, st, d, in ? 0 : n, in ? d : NULL, n); }
int LIBUSB_CALL libusb_bulk_transfer(libusb_device_handle *h, unsigned char ep, unsigned char *d, int n, int *done, unsigned int to) {
    int in = ep & 0x80, r = rpc(OP_BULK, h->dev->stage, ep, to, n, NULL, d, in ? 0 : n, in ? d : NULL, n); if (done) *done = r > 0 ? r : 0; return r < 0 ? r : 0; }
int LIBUSB_CALL libusb_interrupt_transfer(libusb_device_handle *h, unsigned char ep, unsigned char *d, int n, int *done, unsigned int to) { return libusb_bulk_transfer(h, ep, d, n, done, to); }
int LIBUSB_CALL libusb_reset_device(libusb_device_handle *h) { return rpc(OP_RESET, h->dev->stage, 0, 0, 0, NULL, NULL, 0, NULL, 0); }
int LIBUSB_CALL libusb_get_configuration(libusb_device_handle *h, int *c) { *c = 1; return 0; }
int LIBUSB_CALL libusb_set_configuration(libusb_device_handle *h, int c) { int r = libusb_control_transfer(h, 0, 9, c, 0, NULL, 0, 5000); return r < 0 ? r : 0; }
int LIBUSB_CALL libusb_claim_interface(libusb_device_handle *h, int i) { return 0; }
int LIBUSB_CALL libusb_release_interface(libusb_device_handle *h, int i) { return 0; }
int LIBUSB_CALL libusb_set_interface_alt_setting(libusb_device_handle *h, int i, int a) { int r = libusb_control_transfer(h, 1, 11, a, i, NULL, 0, 5000); return r < 0 ? r : 0; }
int LIBUSB_CALL libusb_clear_halt(libusb_device_handle *h, unsigned char ep) { int r = libusb_control_transfer(h, 2, 1, 0, ep, NULL, 0, 5000); return r < 0 ? r : 0; }
int LIBUSB_CALL libusb_get_string_descriptor_ascii(libusb_device_handle *h, uint8_t i, unsigned char *o, int n) {
    unsigned char b[255]; int r = libusb_control_transfer(h, 0x80, 6, 0x300, 0, b, 255, 5000); if (r < 4) return r < 0 ? r : LIBUSB_ERROR_IO;
    r = libusb_control_transfer(h, 0x80, 6, 0x300 | i, b[2] | b[3] << 8, b, 255, 5000); if (r < 2) return r < 0 ? r : LIBUSB_ERROR_IO;
    int j = 0; for (int k = 2; k + 1 < r && k + 1 < b[0] && j < n - 1; k += 2) o[j++] = b[k + 1] ? '?' : b[k]; o[j] = 0; return j; }
const char *LIBUSB_CALL libusb_error_name(int e) { static char b[32]; snprintf(b, sizeof b, "usb error %d", e); return b; }
void LIBUSB_CALL libusb_set_debug(libusb_context *c, int l) { }
int LIBUSB_CALLV libusb_set_option(libusb_context *c, enum libusb_option o, ...) { return 0; }
struct libusb_transfer *LIBUSB_CALL libusb_alloc_transfer(int n) { return calloc(1, sizeof(struct libusb_transfer)); }
void LIBUSB_CALL libusb_free_transfer(struct libusb_transfer *t) { free(t); }
int LIBUSB_CALL libusb_submit_transfer(struct libusb_transfer *t) { return LIBUSB_ERROR_NOT_SUPPORTED; }
int LIBUSB_CALL libusb_cancel_transfer(struct libusb_transfer *t) { return LIBUSB_ERROR_NOT_SUPPORTED; }
int LIBUSB_CALL libusb_handle_events_completed(libusb_context *c, int *done) { Sleep(10); return 0; }
/* arrivals and departures, noticed by asking */
static void poll_device(libusb_context *c) {
    struct libusb_device *n = current(); uint32_t stage = n ? n->stage : 0;
    if (stage == c->seen) { libusb_unref_device(n); return; }
    if (c->dev) { c->cb(c, c->dev, LIBUSB_HOTPLUG_EVENT_DEVICE_LEFT, c->user); c->dev = NULL; }
    c->seen = stage; if (n) { c->dev = n; c->cb(c, n, LIBUSB_HOTPLUG_EVENT_DEVICE_ARRIVED, c->user); }
}
int LIBUSB_CALL libusb_hotplug_register_callback(libusb_context *c, int ev, int fl, int v, int p, int cl, libusb_hotplug_callback_fn cb, void *u, libusb_hotplug_callback_handle *h) { c->cb = cb; c->user = u; if (h) *h = 1; if (fl & LIBUSB_HOTPLUG_ENUMERATE) poll_device(c); return 0; }
void LIBUSB_CALL libusb_hotplug_deregister_callback(libusb_context *c, libusb_hotplug_callback_handle h) { c->cb = NULL; }
int LIBUSB_CALL libusb_handle_events_timeout(libusb_context *c, struct timeval *tv) { Sleep(100); if (c->cb) poll_device(c); return 0; }
