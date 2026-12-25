"""inject.py STOCK.dmg STAGE.tar OUT.dmg: what tools/ssh-ramdisk-inject.sh does, without mounting anything."""
import sys, tarfile, time
from apfsw import *
DROP = ['usr/bin/img4tool', 'usr/bin/img4', 'usr/sbin/dietappleh13camerad', 'usr/sbin/dietappleh16camerad', 'usr/local/bin/wget', 'usr/local/bin/procexp', 'usr/standalone/firmware/S6TUUP1']
def main():
    t0 = time.time(); im = bytearray(open(sys.argv[1], 'rb').read()); at, n = payload(im); w = Writer(Apfs(im[at:at + n]))
    for p in DROP: w.remove('/' + p)
    tar = tarfile.open(sys.argv[2]); got = {'dir': 0, 'file': 0, 'link': 0}
    for m in tar:
        p = '/' + m.name.lstrip('./')
        if p == '/' or any(p == '/' + d or p.startswith('/' + d + '/') for d in DROP): continue
        i = w.find(p)
        if i is not None and w.mode(i) & 0xf000 != 0x4000: w.remove(p); i = None
        if m.isdir():
            if i is None: w.add(p, 0x4000 | m.mode & 0o7777); got['dir'] += 1
        elif m.issym(): w.add(p, 0xa000 | 0o755, link=m.linkname); got['link'] += 1
        elif m.isreg() or m.islnk(): w.add(p, 0x8000 | m.mode & 0o7777, tar.extractfile(m).read()); got['file'] += 1
        else: raise IOError('unexpected entry ' + p)
    for i, v in w.ino.items():
        if U('<II', v, 72) != (0, 0): v = bytearray(v); struct.pack_into('<II', v, 72, 0, 0); w.ino[i] = bytes(v)   # as its chown -Rh 0:0
    out = w.save(); im[at:at + n] = out; open(sys.argv[3], 'wb').write(im); print(got, '%.1f s' % (time.time() - t0)); print(check(out)[2:])
if __name__ == "__main__": main()
