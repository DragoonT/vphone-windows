"""restorerd.py PRISTINE.dmg PATCHED_PROGRAM OUT.dmg: the restore ramdisk's two changes, without mounting anything."""
import plistlib, sys
from apfsw import *
im = bytearray(open(sys.argv[1], 'rb').read()); at, n = payload(im); w = Writer(Apfs(im[at:at + n])); p = '/System/Library/Filesystems/apfs.fs/apfs_sealvolume'
old, new = w.contents(w.find(p)), open(sys.argv[2], 'rb').read(); print('bytes changed:', sum(a != b for a, b in zip(old, new)), len(old) == len(new))
w.overwrite(p, new)
for d in ('/usr/local/share', '/usr/local/share/restore'):
    if w.find(d) is None: w.add(d, 0o40755)
w.add('/usr/local/share/restore/options.plist', 0o100644, plistlib.dumps({'SealedVolumeUseFastMtree': True}))
out = w.save(); im[at:at + n] = out; open(sys.argv[3], 'wb').write(im); print(check(out)[2:])
