"""apfs.py: read an APFS image that nothing has mounted, and change it off line (small, unsealed, unencrypted volumes,
such as the restore ramdisk)."""
import struct, sys, zlib
U = struct.unpack_from
INODE, XATTR, SIBLING, DSTREAM, EXTENT, DREC, SIBMAP = 3, 4, 5, 6, 8, 9, 12
def fletcher(b):
    """The checksum of a metadata block, over all but its first 8 bytes."""
    M = 0xffffffff; w = struct.unpack('<%dI' % ((len(b) - 8) // 4), bytes(b[8:])); a = c = 0
    for x in w: a += x; c += a
    a %= M; c %= M; c1 = M - (a + c) % M; c2 = M - (a + c1) % M
    return struct.pack('<II', c1, c2)
class Node:
    def __init__(s, b):
        s.b = b; s.flags, s.level, s.n = U('<HHI', b, 32); to, tl = U('<HH', b, 40)
        s.root, s.leaf, s.fixed = s.flags & 1, s.flags & 2, s.flags & 4
        s.k0 = 56 + to + tl; s.v0 = len(b) - (40 if s.root else 0); s.t = 56 + to
        if s.root: s.info = U('<6I2Q', b, len(b) - 40)
    def items(s, ks=0, vs=0):
        for i in range(s.n):
            if s.fixed:
                k, v = U('<HH', s.b, s.t + 4 * i); kl, vl = ks, vs if s.leaf else 8
            else: k, kl, v, vl = U('<HHHH', s.b, s.t + 8 * i)
            yield bytes(s.b[s.k0 + k:s.k0 + k + kl]), (b'' if v == 0xffff else bytes(s.b[s.v0 - v:s.v0 - v + vl]))
class Apfs:
    def __init__(s, data):
        s.d = data if hasattr(data, 'f') else bytearray(data); assert s.d[32:36] == b'NXSB'; h = s.d[0:4096]; s.bs = U('<I', h, 36)[0]
        best = None; n, base = U('<I', h, 104)[0] & 0x7fffffff, U('<q', h, 112)[0]; s.desc = (base, n)
        for i in range(n):
            b = s.blk(base + i)
            if b[32:36] == b'NXSB' and fletcher(b) == b[:8] and (best is None or U('<Q', b, 16)[0] > best[0]): best = (U('<Q', b, 16)[0], base + i)
        s.xid, s.nxp = best; nx = s.nx = s.blk(s.nxp); s.blocks = U('<Q', nx, 40)[0]
        idx, ln, cnt = U('<I', nx, 136)[0], U('<I', nx, 140)[0], n; s.eph = {}
        for i in range(ln - 1):
            m = s.blk(base + (idx + i) % cnt)
            if U('<I', m, 24)[0] & 0xffff != 0xc: continue
            for j in range(U('<I', m, 36)[0]):
                ty, st, sz, _, fo, oid, pa = U('<IIIIQQQ', m, 40 + 40 * j); s.eph[oid] = (pa, sz)
        om = s.blk(U('<Q', nx, 160)[0]); s.nxomap = s.omap(U('<Q', om, 48)[0]); s.volp = s.nxomap[U('<Q', nx, 184)[0]]
        v = s.vol = s.blk(s.volp); assert v[32:36] == b'APSB'
        s.vomp = U('<Q', v, 128)[0]; s.vomtree = U('<Q', s.blk(s.vomp), 48)[0]; s.vomap = s.omap(s.vomtree)
        s.rootoid = U('<Q', v, 136)[0]; s.extp = U('<Q', v, 144)[0]
        s.sealed = U('<Q', v, 56)[0] & 0x20; s.nodes = []; get = (lambda o: s.vomap[s.rootoid + o]) if s.sealed else (lambda o: s.vomap[o])   # a sealed volume counts from the root
        s.recs = list(s.walk(s.vomap[s.rootoid], get)); s.exts = list(s.walk(s.extp, lambda o: o)) if s.extp and not s.sealed else []
        if s.sealed:   # the extents of its files are in a tree of their own
            s.recs += [(struct.pack('<QQ', U('<Q', k)[0] | EXTENT << 60, U('<Q', k, 8)[0]), v2 + bytes(8)) for k, v2 in s.walk(U('<Q', v, 1032)[0], lambda o: o)]
    def blk(s, p, n=1): return bytearray(s.d[p * s.bs:(p + n) * s.bs])
    def omap(s, p):
        out = {}
        for k, v in s.walk(p, lambda o: o, True):
            oid, xid = U('<QQ', k); fl, sz, pa = U('<IIQ', v)
            if oid not in out or xid > out[oid][0]: out[oid] = (xid, pa)
        return {o: p for o, (x, p) in out.items()}
    def walk(s, p, get, om=False, ks=None, vs=None):
        n = Node(s.blk(p)); assert n.flags & 16 or fletcher(n.b) == n.b[:8], 'checksum of block %d' % p   # 16: a node without a header, in a sealed volume
        if n.root: ks, vs = n.info[2], n.info[3]
        getattr(s, 'nodes', []).append(p)
        for k, v in n.items(ks, vs):
            if n.leaf: yield k, v
            else: yield from s.walk(get(U('<Q', v)[0]), get, om, ks, vs)
    # ---- the space manager
    def space(s):
        pa, sz = s.eph[U('<Q', s.nx, 152)[0]]; s.smp, s.smn = pa, sz // s.bs; b = s.sm = s.blk(pa, s.smn)
        s.dev = U('<QQIIQI', b, 48); s.bpc = U('<I', b, 36)[0]; s.cibs = [U('<Q', b, s.dev[5] + 8 * i)[0] for i in range(s.dev[2])]; s.chunks = []
        assert not s.dev[3], 'cab blocks'
        for c in s.cibs:
            cb = s.blk(c)
            for i in range(U('<I', cb, 36)[0]): x, a, n, f, bm = U('<QQIIQ', cb, 40 + 32 * i); s.chunks.append([c, i, a, n, f, bm, s.blk(bm) if bm else bytearray(s.bs)])
        return s.chunks
def key(k): v = U('<Q', k)[0]; return v & (1 << 60) - 1, v >> 60
def xfields(b, off):
    out = []
    if len(b) < off + 4: return out
    n, used = U('<HH', b, off); p = off + 4 + 4 * n
    for i in range(n): t, f, z = U('<BBH', b, off + 4 + 4 * i); out.append((t, f, bytes(b[p:p + z]))); p += (z + 7) & ~7
    return out
class Tree:
    """The files of a volume, by path."""
    def __init__(s, a):
        s.a = a; s.ino, s.kids, s.byid = {}, {}, {}
        for k, v in a.recs:
            i, t = key(k); s.byid.setdefault(i, []).append((k, v))
            if t == INODE: s.ino[i] = v
            elif t == DREC: s.kids.setdefault(i, {})[k[12:-1].decode()] = (U('<Q', v)[0], k, v)
    def find(s, path, i=2):
        for p in [x for x in path.split('/') if x and x != '.']:
            if p not in s.kids.get(i, {}): return None
            i = s.kids[i][p][0]
        return i
    def mode(s, i): return U('<H', s.ino[i], 80)[0]
    def read(s, i):
        size = next((U('<Q', d)[0] for t, f, d in xfields(s.ino[i], 92) if t == 8), 0); out = bytearray(size); pid = U('<Q', s.ino[i], 8)[0]
        for k, v in s.byid.get(pid, []):
            if key(k)[1] == EXTENT:
                at = U('<Q', k, 8)[0]; ln, pb, _ = U('<QQQ', v); ln &= (1 << 56) - 1
                if pb and at < size: n = min(ln, size - at); out[at:at + n] = s.a.d[pb * s.a.bs:pb * s.a.bs + n]
        return bytes(out)
    def save_to(s, i, path):
        """The file's data to a file on this PC, extent by extent."""
        size = next((U('<Q', d)[0] for t, f, d in xfields(s.ino[i], 92) if t == 8), 0); pid = U('<Q', s.ino[i], 8)[0]
        d = s.xattr(i, 'com.apple.decmpfs')
        if d:
            kind, size = U('<IQ', d, 4)
            if kind in (3, 4): open(path, 'wb').write(s.contents(i)); return
            if kind == 9: open(path, 'wb').write(d[17:17 + size]); return   # stored as it is, after one byte
            if kind != 14: raise IOError('compression type %d: %s' % (kind, path))
            import ctypes, os
            r = s.xattr(i, 'com.apple.ResourceFork'); l = ctypes.CDLL(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'bin', 'zbm.dll')); l.zbm_unpack.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_uint64, ctypes.c_wchar_p]
            e = l.zbm_unpack(r, len(r), size, path); assert not e, 'unpacking %s: %d' % (path, e); return
        with open(path, 'wb') as f:
            for k, v in s.byid.get(pid, []):
                if key(k)[1] != EXTENT: continue
                at = U('<Q', k, 8)[0]; ln, pb, _ = U('<QQQ', v); ln = min(ln & (1 << 56) - 1, size - at); o = 0; f.seek(at)
                while pb and o < ln: n = min(1 << 23, ln - o); f.write(s.a.d[pb * s.a.bs + o:pb * s.a.bs + o + n]); o += n
            f.truncate(size)
    def xattr(s, i, name):
        for k, v in s.byid[i]:
            if key(k)[1] == XATTR and k[10:-1].decode() == name:
                fl, n = U('<HH', v)
                if not fl & 1: return v[4:4 + n]
                x, size = U('<QQ', v, 4); out = bytearray(size)
                for k2, v2 in s.byid.get(x, []):
                    if key(k2)[1] == EXTENT:
                        at = U('<Q', k2, 8)[0]; ln, pb, _ = U('<QQQ', v2); ln &= (1 << 56) - 1; m = min(ln, size - at)
                        if m > 0: out[at:at + m] = s.a.d[pb * s.a.bs:pb * s.a.bs + m]
                return bytes(out)
    def contents(s, i):
        """As a program reads it: a compressed file (decmpfs) is unpacked. Only zlib, types 3 and 4."""
        d = s.xattr(i, 'com.apple.decmpfs')
        if d is None: return s.read(i)
        kind, size = U('<IQ', d, 4); un = lambda b: b[1:] if b[0] & 15 == 15 else zlib.decompress(b)
        if kind == 3: return un(d[16:])
        if kind != 4: raise IOError('compression type %d' % kind)
        r = s.xattr(i, 'com.apple.ResourceFork'); at = U('>I', r)[0] + 4; n = U('<I', r, at)[0]
        out = b''.join(un(r[at + o:at + o + z]) for o, z in (U('<II', r, at + 4 + 8 * j) for j in range(n))); assert len(out) == size; return out
    def link(s, i):
        for k, v in s.byid[i]:
            if key(k)[1] == XATTR and k[10:-1] == b'com.apple.fs.symlink': return v[4:].rstrip(b'\0').decode()
    def walk(s, i=2, at=''):
        for n, (c, k, v) in sorted(s.kids.get(i, {}).items()):
            yield at + '/' + n, c
            if s.mode(c) & 0xf000 == 0x4000: yield from s.walk(c, at + '/' + n)
def payload(im4p):
    i = im4p.find(b'NXSB') - 32; return i, U('<I', im4p, i + 36)[0] * U('<Q', im4p, i + 40)[0]
if __name__ == '__main__':
    for f in sys.argv[1:]:
        b = open(f, 'rb').read(); at, n = payload(b); a = Apfs(b[at:at + n]); t = Tree(a); ch = a.space()
        print(f, 'payload', at, n, len(b)); print(' block', a.bs, 'blocks', a.blocks, 'xid', a.xid, 'records', len(a.recs), 'inodes', len(t.ino), 'extents', len(a.exts), 'tree nodes', len(a.nodes), 'omap', len(a.vomap))
        print(' free by manager', a.dev[4], 'by chunks', sum(c[4] for c in ch), 'by bitmap', sum(c[3] - sum(bin(x).count('1') for x in c[6]) for c in ch), [c[:6] for c in ch])
        print(' vol: incompat %x flags %x next %d files %d dirs %d links %d other %d alloc %d snaps %d' % (U('<Q', a.vol, 56)[0], U('<Q', a.vol, 264)[0], *U('<QQQQQ', a.vol, 176), U('<Q', a.vol, 88)[0], U('<Q', a.vol, 216)[0]))
        from collections import Counter; print(' types', Counter(key(k)[1] for k, v in a.recs), 'nlink>1', sum(1 for i, v in t.ino.items() if t.mode(i) & 0xf000 != 0x4000 and U('<i', v, 56)[0] > 1))
        print(' ', t.mode(t.find('/usr/local/bin/restored_external')), t.read(t.find('/usr/local/bin/restored_external'))[:4].hex(), len(list(t.walk())))
