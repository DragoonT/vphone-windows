/* unpack a decmpfs type 14 resource fork (LZBITMAP, 64 KiB chunks) to a file */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "libzbitmap.h"
__declspec(dllexport) int zbm_unpack(const uint8_t *f, size_t n, uint64_t size, const wchar_t *out) {
    FILE *o = _wfopen(out, L"wb"); if (!o) return -1;
    const uint32_t *t = (const uint32_t *)f; uint64_t left = size; uint8_t *b = malloc(65536); int r = 0;
    for (size_t i = 0; left && !r; i++) {
        size_t want = left < 65536 ? left : 65536, got = 0;
        if ((i + 2) * 4 > n || t[i + 1] > n || t[i] >= t[i + 1]) { r = -2; break; }
        const uint8_t *s = f + t[i]; size_t z = t[i + 1] - t[i];
        if (z >= 4 && !memcmp(s, "ZBM\x09", 4)) { if (zbm_decompress(b, 65536, s, z, &got) || got != want) r = -3; else fwrite(b, 1, want, o); }
        else if (z == want + 1) fwrite(s + 1, 1, want, o);
        else r = -4;
        left -= want;
    }
    free(b); if (fclose(o)) r = -5; return r;
}
