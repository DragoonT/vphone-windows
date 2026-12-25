"""apfsfile.py get|put IMAGE PATH FILE: one file out of an APFS image, or back into it with the same mode. For vphone-cli,
where it would mount the restore ramdisk (cli/edits.py)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from apfsw import Apfs, Tree, Writer, check, payload
what, image, path, file = sys.argv[1:]
with open(image, 'rb') as f: im = bytearray(f.read())
at, n = payload(im)
if what == 'get':
    t = Tree(Apfs(im[at:at + n])); i = t.find(path)
    if i is None: sys.exit('no %s in the image' % path)
    os.makedirs(os.path.dirname(file), exist_ok=True)
    with open(file, 'wb') as f: f.write(t.contents(i))
else:
    w = Writer(Apfs(im[at:at + n]))
    with open(file, 'rb') as f: w.overwrite(path, f.read())
    new = w.save(); check(new); im[at:at + n] = new
    with open(image, 'wb') as f: f.write(im)
