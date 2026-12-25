"""apfsw.py: the writing half of apfs.py. All changes are made to the lists of records in memory; save() lays the trees
out anew over their old blocks and free ones, and brings the space manager and the counts along. Trial."""
import struct, time, unicodedata
from apfs import *
P = struct.pack; T64 = 1 << 60
_c = []
for i in range(256):
    c = i
    for _ in range(8): c = (c >> 1) ^ (0x82f63b78 if c & 1 else 0)
    _c.append(c)
def drec_key(parent, name):
    c = 0xffffffff
    for x in unicodedata.normalize('NFD', name).encode('utf-32-le'): c = _c[(c ^ x) & 255] ^ (c >> 8)
    n = name.encode() + b'\0'; return P('<QI', parent | DREC * T64, len(n) & 0x3ff | (c & 0x3fffff) << 10) + n
def order(kv):
    k = kv[0]; i, t = key(k)
    if t == DREC: return i, t, U('<I', k, 8)[0], k[12:]
    if t == XATTR: return i, t, 0, k[10:]
    return i, t, U('<Q', k, 8)[0] if len(k) >= 16 else 0, b''
class Writer(Tree):
    def __init__(s, a):
        super().__init__(a); s.now = time.time_ns(); a.space(); s.next = U('<Q', a.vol, 176)[0]; s.gone = set(); s.d = [0, 0, 0]
        s.ext = {key(k)[0]: list(U('<QQi', v)) for k, v in a.exts}   # block -> length and kind, owner, references
        s.alloced = 0
    # ---- blocks
    def bit(s, p, on):
        for c in s.a.chunks:
            if c[2] <= p < c[2] + c[3]:
                j = p - c[2]; was = c[6][j >> 3] >> (j & 7) & 1; assert was != on, 'block %d is %s already' % (p, 'used' if on else 'free')
                c[6][j >> 3] ^= 1 << (j & 7); c[4] += -1 if on else 1; s.alloced += 1 if on else -1; return
        raise ValueError(p)
    def runs(s, n):
        """n free blocks in as few runs as a first fit gives."""
        def free():
            for c in s.a.chunks:
                j = 0
                while j < c[3]:
                    if j % 8 == 0 and c[6][j >> 3] == 255: j += 8; continue
                    if c[6][j >> 3] >> (j & 7) & 1: j += 1; continue
                    k = j
                    while k < c[3] and k - j < n and not c[6][k >> 3] >> (k & 7) & 1: k += 1
                    yield c[2] + j, k - j; j = k
        best = []
        for p, l in free():
            if l >= n: best = [(p, n)]; break
            best.append((p, l))
        else:
            best.sort(key=lambda r: -r[1]); out, left = [], n
            for p, l in best:
                if left <= 0: break
                out.append((p, min(l, left))); left -= l
            if left > 0: raise IOError('the volume is full')
            best = out
        for p, l in best:
            for q in range(p, p + l): s.bit(q, 1)
        return best
    # ---- files
    def drop_stream(s, i):
        for k, v in s.byid.get(i, []):
            if key(k)[1] == EXTENT:
                ln, pb, _ = U('<QQQ', v); n = (ln & (1 << 56) - 1) // s.a.bs
                if not pb: continue
                e = s.ext.get(pb); assert e and e[0] & T64 - 1 == n, 'shared extent at %d' % pb
                e[2] -= 1
                if not e[2]:
                    del s.ext[pb]
                    for q in range(pb, pb + n): s.bit(q, 0)
    def remove(s, path):
        i = s.find(path)
        if i is None: return False
        for n in list(s.kids.get(i, {})): s.remove(path + '/' + n)
        up, name = path.rstrip('/').rsplit('/', 1); p = s.find(up); m = s.mode(i) & 0xf000
        assert m == 0x4000 or U('<i', s.ino[i], 56)[0] == 1, 'hard link: ' + path
        s.drop_stream(U('<Q', s.ino[i], 8)[0]); s.gone |= {i, U('<Q', s.ino[i], 8)[0]}
        for k, v in s.byid[i]:
            if key(k)[1] == XATTR and U('<H', v)[0] & 1: x = U('<Q', v, 4)[0]; s.drop_stream(x); s.gone.add(x)
        del s.kids[p][name], s.ino[i]; s.kids.pop(i, None); s.nlink(p, -1); s.d[{0x4000: 1, 0xa000: 2}.get(m, 0)] -= 1; return True
    def nlink(s, i, by):
        v = bytearray(s.ino[i]); struct.pack_into('<i', v, 56, U('<i', v, 56)[0] + by); s.ino[i] = bytes(v)
    def add(s, path, mode, data=None, link=None):
        up, name = path.rstrip('/').rsplit('/', 1); p = s.find(up); assert p is not None, up; assert name not in s.kids.get(p, {}), path
        i = s.next; s.next += 1; kind = mode & 0xf000; t = s.now; nm = name.encode() + b'\0'; pad = lambda b: b + bytes(-len(b) % 8)
        x = [(4, 2, nm)]; recs = s.byid[i] = []
        if kind == 0x8000:
            n = -(-len(data) // s.a.bs); x.append((8, 0x20, P('<5Q', len(data), n * s.a.bs, 0, 0, 0))); at = 0; recs.append((P('<Q', i | DSTREAM * T64), P('<I', 1)))
            for b, l in s.runs(n) if n else []:
                recs.append((P('<QQ', i | EXTENT * T64, at), P('<QQQ', l * s.a.bs, b, 0))); s.ext[b] = [l | T64, i, 1]
                s.a.d[b * s.a.bs:(b + l) * s.a.bs] = data[at:at + l * s.a.bs].ljust(l * s.a.bs, b'\0'); at += l * s.a.bs
        if link is not None: l = link.encode() + b'\0'; recs.append((P('<QH', i | XATTR * T64, 21) + b'com.apple.fs.symlink\0', P('<HH', 6, len(l)) + l))
        body = [pad(d) for _, _, d in x]
        s.ino[i] = P('<QQ4QQiIIIIIHHQ', p, i, t, t, t, t, 0x8000, 0 if kind == 0x4000 else 1, 0, 0, 0, 0, 0, mode, 0, 0) + P('<HH', len(x), sum(map(len, body))) + b''.join(P('<BBH', a, f, len(d)) for a, f, d in x) + b''.join(body)
        s.kids.setdefault(p, {})[name] = (i, drec_key(p, name), P('<QQH', i, t, kind >> 12)); s.nlink(p, 1); s.d[{0x4000: 1, 0xa000: 2}.get(kind, 0)] += 1
        if kind == 0x4000: s.kids.setdefault(i, {})
        return i
    def overwrite(s, path, data):
        """The same file with other contents, uncompressed."""
        m = s.mode(s.find(path)); s.remove(path); return s.add(path, m, data)
    # ---- laying it all out
    def tree(s, recs, sub, flags, fixed, alloc, root):
        """Nodes from the leaves up. alloc() gives (identifier, block); root is the root's."""
        bs, out, lvl, n = s.a.bs, [], 0, len(recs); lk, lv = max(len(k) for k, v in recs), max(len(v) for k, v in recs); kvl = 4 if fixed else 8; count = 0
        phys = 0x40000000 if sub != 14 else 0
        while True:
            groups, cur, used = [], [], 0; room = bs - 56
            for k, v in recs:
                z = kvl + len(k) + len(v)
                if used + z > room: groups.append(cur); cur, used = [], 0
                cur.append((k, v)); used += z
            groups.append(cur)
            if len(groups) == 1 and used > room - 40: h = len(cur) // 2; groups = [cur[:h], cur[h:]]
            up = []
            for g in groups:
                top = len(groups) == 1; oid, pa = root if top else alloc(); b = bytearray(bs); toc = len(g) * kvl; k0 = 56 + toc; e = bs - (40 if top else 0); ko = vo = 0
                for j, (k, v) in enumerate(g):
                    b[k0 + ko:k0 + ko + len(k)] = k; vo += len(v); b[e - vo:e - vo + len(v)] = v
                    struct.pack_into('<HH' if fixed else '<HHHH', b, 56 + j * kvl, *((ko, vo) if fixed else (ko, len(k), vo, len(v)))); ko += len(k)
                struct.pack_into('<8xQQIIHHIHHHHHHHH', b, 0, oid, s.a.xid, (2 if top else 3) | phys, sub, (1 if top else 0) | (0 if lvl else 2) | (4 if fixed else 0), lvl, len(g), 0, toc, ko, e - vo - k0 - ko, 0xffff, 0, 0xffff, 0)
                count += 1
                if top: struct.pack_into('<IIIIIIQQ', b, bs - 40, flags, bs, 16 if fixed else 8 if sub == 15 else 0, 16 if fixed else 20 if sub == 15 else 0, lk, lv, n, count)
                b[:8] = fletcher(b); s.a.d[pa * bs:(pa + 1) * bs] = b; up.append((g[0][0], P('<Q', oid)))
            if len(groups) == 1: return
            recs, lvl = up, lvl + 1
    def seal(s, p, b, n=1): b[:8] = fletcher(b); s.a.d[p * s.a.bs:(p + n) * s.a.bs] = b
    def save(s):
        a = s.a; recs = []
        for i, v in s.ino.items():
            recs.append((P('<Q', i | INODE * T64), v))
        for i, l in s.byid.items():
            if i not in s.gone: recs += [(k, v) for k, v in l if key(k)[1] not in (INODE, DREC)]
        for l in s.kids.values(): recs += [(k, v) for _, k, v in l.values()]
        recs.sort(key=order)
        # the trees' old blocks are free again
        old = set(a.nodes) if a.nodes else set(); fsn = set(a.vomap.values())
        exn, omn = [], []
        def collect(p, into, get=lambda o: o):
            n = Node(a.blk(p)); into.append(p)
            if not n.leaf:
                for k, v in n.items(16, 16): collect(get(U('<Q', v)[0]), into)
        collect(a.extp, exn); collect(a.vomtree, omn)
        for p in [*fsn, *exn, *omn]: s.bit(p, 0)
        noid = U('<Q', a.nx, 88)[0]; spare = sorted(set(a.vomap) - {a.rootoid}); om = {}; self = s
        def one(): return s.runs(1)[0][0]
        def fsalloc():
            nonlocal noid
            if spare: o = spare.pop(0)
            else: o = noid; noid += 1
            om[o] = one(); return o, om[o]
        def palloc(): p = one(); return p, p
        om[a.rootoid] = one(); s.tree(recs, 14, U('<I', a.blk(a.vomap[a.rootoid]), a.bs - 40)[0], False, fsalloc, (a.rootoid, om[a.rootoid]))
        r = palloc(); s.tree([(P('<Q', p | 2 * T64), P('<QQi', *e)) for p, e in sorted(s.ext.items())], 15, 0x52, False, palloc, r); struct.pack_into('<Q', a.vol, 144, r[0])
        r = palloc(); s.tree([(P('<QQ', o, a.xid), P('<IIQ', 0, a.bs, p)) for o, p in sorted(om.items())], 11, 0x12, True, palloc, r)
        b = a.blk(a.vomp); struct.pack_into('<Q', b, 48, r[0]); s.seal(a.vomp, b)
        v = a.vol; f = U('<4Q', v, 176); struct.pack_into('<4Q', v, 176, s.next, f[1] + s.d[0], f[2] + s.d[1], f[3] + s.d[2])
        struct.pack_into('<Q', v, 88, U('<Q', v, 88)[0] + s.alloced); w = 224 if s.alloced > 0 else 232; struct.pack_into('<Q', v, w, U('<Q', v, w)[0] + abs(s.alloced)); s.seal(a.volp, v)
        struct.pack_into('<Q', a.nx, 88, noid); s.seal(a.nxp, a.nx)
        for c in {c[0] for c in a.chunks}:
            b = a.blk(c)
            for q in a.chunks:
                if q[0] == c:
                    struct.pack_into('<I', b, 40 + 32 * q[1] + 20, q[4])
                    if q[5]: a.d[q[5] * a.bs:(q[5] + 1) * a.bs] = q[6]
                    else: assert not any(q[6]), 'a chunk without a bitmap'
            s.seal(c, b)
        struct.pack_into('<Q', a.sm, 48 + 24, sum(c[4] for c in a.chunks)); s.seal(a.smp, a.sm, a.smn); return bytes(a.d)
def check(data):
    """Reads an image again from nothing: every checksum, the order of the records, and every block's owner."""
    a = Apfs(data); t = Tree(a); a.space(); o = [order(r) for r in a.recs]; assert o == sorted(o) and len(set(o)) == len(o), 'order'
    for i, l in t.kids.items():
        for n, (c, k, v) in l.items(): assert k == drec_key(i, n), n; assert c in t.ino, n; assert U('<Q', t.ino[c])[0] == i, n
        assert i == 1 or U('<i', t.ino[i], 56)[0] == len(l), i
    ext = {key(k)[0]: U('<QQi', v) for k, v in a.exts}; refs = {}; owned = set()
    for k, v in a.recs:
        if key(k)[1] == EXTENT:
            ln, p, _ = U('<QQQ', v)
            if p: refs[p] = refs.get(p, 0) + 1; assert ext[p][0] & T64 - 1 == (ln & (1 << 56) - 1) // a.bs
    assert set(refs) == set(ext), 'extents'; assert all(ext[p][2] == n for p, n in refs.items()), 'references'
    used = lambda p: any(c[2] <= p < c[2] + c[3] and c[6][p - c[2] >> 3] >> (p - c[2] & 7) & 1 for c in a.chunks)
    for p, e in ext.items():
        for q in range(p, p + (e[0] & T64 - 1)): assert q not in owned and used(q), q; owned.add(q)
    for p in list(a.vomap.values()): assert p not in owned and used(p), p; owned.add(p)
    c = [0, 0, 0]
    for i in t.ino:
        if i != 2 and i != 3: c[{0x4000: 1, 0xa000: 2}.get(t.mode(i) & 0xf000, 0)] += 1
    return a, t, c, U('<QQQ', a.vol, 184), a.dev[4], len(owned), U('<Q', a.vol, 88)[0]
