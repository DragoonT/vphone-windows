"""gpudriver.py CLOUDOS.ipsw OUT: the paravirtual GPU's driver out of the cloudOS system image, as
tools/gpu-driver-from-cloudos.sh gets it, without 7-Zip."""
import os, re, struct, subprocess, sys, zipfile
sys.argv, argv = ['mk.py', 'x', 'y'], sys.argv
import mk
P = '/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle'
def key(p):
    with open(p, 'rb') as f: h = f.read(12); assert h[:4] == b'AEA1'; d = f.read(struct.unpack_from('<I', h, 8)[0])
    at = 0
    while at + 4 <= len(d):
        n = struct.unpack_from('<I', d, at)[0]
        if n < 5 or at + n > len(d): break
        k, _, v = d[at + 4:at + n].partition(b'\0'); at += n
        if k == b'encryption_key' and re.fullmatch(rb'[0-9a-fA-F]{64}', v): return 'hex:' + v.decode()
z = zipfile.ZipFile(argv[1]); out = argv[2]; os.makedirs(out, exist_ok=True)
for i in sorted((i for i in z.infolist() if i.filename.endswith('.dmg.aea')), key=lambda i: -i.file_size):
    a, d = out + '/image.aea', out + '/image.dmg'
    with z.open(i) as s, open(a, 'wb') as t:
        while b := s.read(1 << 23): t.write(b)
    k = key(a)
    if not k: continue
    subprocess.run([mk.CLI, 'fw', 'aea-decrypt', '-i', a, '-o', d, '--key-value', k], env=mk.ENV, check=True); v = mk.Tree(mk.Apfs(mk.Mapped(d))); n = v.find(P)
    if n is None: continue
    for p, c in v.walk(n):
        q = out + P[P.rindex('/'):] + p
        if v.mode(c) & 0xf000 == 0x4000: os.makedirs(q, exist_ok=True); continue
        os.makedirs(os.path.dirname(q), exist_ok=True); v.save_to(c, q); print(p, os.path.getsize(q))
    v.a.d.f.close(); os.remove(a); os.remove(d); break
