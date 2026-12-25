"""mk.py LIBRARY NAME STEP...: make a phone on Windows without WSL, from a prepared folder with config.plist, ecid and the
boot ROMs. Trial. Steps: prepare patch restore ramdisk cfw finish; `all` is every one.
The order and the commands are those of vphone-linux/setup/create-vm.sh."""
import glob, hashlib, os, plistlib, re, secrets, shutil, socket, struct, subprocess, sys, time, zlib
H = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/'); R = H + '/../..'; T = R + '/vphone-linux/tools'; sys.path.insert(0, H)
from apfsw import *
LIB, NAME = sys.argv[1].replace('\\', '/'), sys.argv[2]; VM = LIB + '/' + NAME; WORK = VM + '/.work'; FW = os.environ['FW']
QEMU = os.environ.get('QEMU', R + '/_work/out/qemu-release/qemu-system-aarch64.exe'); PORT = 4499
PATHS = [os.environ.get('MSYS_BIN', 'C:/msys64/clang64/bin'), os.environ['LOCALAPPDATA'].replace('\\', '/') + '/Programs/Swift/Runtimes/6.4.4/usr/bin']
CLI = H + '/swift/.build/release/vphone-cli.exe'; SSH = 'C:/Windows/System32/OpenSSH/ssh.exe'
SSHARGS = '-p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o LogLevel=ERROR -o NumberOfPasswordPrompts=1 -o ConnectTimeout=20 -o PreferredAuthentications=password,keyboard-interactive root@127.0.0.1'
ENV = dict(os.environ, PATH=';'.join(PATHS + [os.environ['PATH']]), VPHONE_RESTORE_TIMEOUT_SCALE='10', VPHONE_RESTORE_EXE=H + '/restore.exe', USBMUXD_SOCKET_ADDRESS='127.0.0.1:27015', PYTHONUTF8='1',
           SSH_ASKPASS=(H + '/askpass.cmd').replace('/', '\\'), SSH_ASKPASS_REQUIRE='force', DISPLAY=':0', VPHONE_SSH=SSH, VPHONE_SSH_ARGS=SSHARGS, VPHONE_SFTP='%s %s /usr/libexec/sftp-server' % (SSH.replace('/', '\\'), SSHARGS),
           VPHONE_TARGET_PAGE_BITS='14', VPHONE_TLB_RANGE_PAGES='1', VPHONE_XPAGE_LINKS='1', VPHONE_RET_PREFETCH='2', VPHONE_LONG_TB='3', QEMU_TLB_UNSYNCED='2', VPHONE_XHCI_NONREMOVABLE='0x1fe')
T0 = time.time()
def say(*a): print('[%5d s]' % (time.time() - T0), *a, flush=True)
def cli(*a, log=None, **e):
    say('vphone-cli', *a[:3]); f = open(WORK + '/' + log, 'w') if log else None
    r = subprocess.run([CLI, *a], env=dict(ENV, **e), stdout=f, stderr=subprocess.STDOUT if f else None, stdin=subprocess.DEVNULL)
    if r.returncode: sys.exit('vphone-cli %s failed (%d)%s' % (a[0], r.returncode, '; see %s/%s' % (WORK, log) if log else ''))
def py(script, *a): subprocess.run([sys.executable, T + '/' + script, *a], check=True, env=ENV)
def ssh(cmd, timeout=600, data=None, check=True):
    r = subprocess.run([SSH, *SSHARGS.split(), cmd], env=ENV, timeout=timeout, input=data, stdin=None if data is not None else subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if check and r.returncode: raise RuntimeError('%s: %s' % (cmd[:80], (r.stderr or r.stdout).decode(errors='replace')[-400:]))
    return r.stdout.decode(errors='replace')
def tree(): t = glob.glob(glob.escape(VM) + '/*_Restore'); assert len(t) == 1, t; return t[0].replace('\\', '/')
def sparse(path, size):
    if os.path.exists(path): os.remove(path)
    open(path, 'wb').close(); subprocess.run(['fsutil', 'sparse', 'setflag', path.replace('/', '\\')], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['powershell', '-NoProfile', '-Command', "$f=[IO.File]::Open('%s','Open','ReadWrite');$f.SetLength(%d);$f.Close()" % (path.replace("'", "''"), size)], check=True)
# ---- the emulator and the USB host
procs = []
def down():
    for p in procs[::-1]:
        if p.poll() is None: p.kill(); p.wait()
    procs.clear(); time.sleep(2)
def up(extra=None):
    down(); q = VM.replace(',', ',,'); say('starting the phone in DFU')
    a = [QEMU, '-L', R + '/external/qemu-vphone/pc-bios', '-M', 'vresearch101,ecid=%s,sep-rom=%s/OpenSEP.bin' % (open(VM + '/ecid').read().strip(), q), '-accel', 'tcg,tb-size=2048', '-smp', '8,maxcpus=9', '-m', '8G', '-bios', VM + '/OpenAVB.bin',
         '-drive', 'file=%s/nvram.bin,if=pflash,format=raw,offset=16384,file.locking=off' % q, '-drive', 'file=%s/Disk.img,if=pflash,format=raw,file.locking=off' % q, '-drive', 'file=%s/Disk.img,if=none,id=root-pci,format=raw,file.locking=off' % q,
         '-drive', 'file=%s/nvram.bin,if=none,id=aux-pci,format=raw,offset=16384,file.locking=off' % q, '-drive', 'file=%s/SEPStorage,if=none,id=sep-storage,format=raw,file.locking=off' % q, '-serial', 'file:%s/serial.log' % WORK, '-monitor', 'none', '-display', 'none',
         '-chardev', 'socket,id=vusb,host=127.0.0.1,port=%d,server=on,wait=off' % PORT, '-global', 'vresearch-vusb.chardev=vusb']
    if extra: a += ['-drive', 'file=%s,if=none,id=extra,format=raw,file.locking=off' % extra.replace(',', ',,'), '-device', 'virtio-blk-pci,drive=extra']
    procs.append(subprocess.Popen(a, env=ENV, stdout=open(WORK + '/qemu.log', 'w'), stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=0x08000000))
    time.sleep(22)
    if procs[0].poll() is not None: sys.exit('the emulator ended: ' + open(WORK + '/qemu.log').read()[-500:])
    procs.append(subprocess.Popen([sys.executable, H + '/usbhost.py', str(PORT)], env=ENV, stdout=subprocess.DEVNULL, stderr=open(WORK + '/usbhost.log', 'w'), creationflags=0x08000000)); time.sleep(4)
# ---- the restore tree
def digest(path, tag):
    d = open(path, 'rb').read(); i = d.find(b'\x16\x04IM4P', 0, 32); assert i >= 0 and d[i + 6:i + 8] == b'\x16\x04', path
    return hashlib.sha384(d[:i + 8] + tag + d[i + 12:]).digest()
TAGS = {'RestoreKernelCache': b'rkrn', 'RestoreRamDisk': b'rdsk', 'RestoreTrustCache': b'rtsc', 'Ap,RestoreTrustedExecutionMonitor': b'rtrx'}
def manifest(change=None):
    p = tree() + '/BuildManifest.plist'; m = plistlib.load(open(p, 'rb')); names = {}
    for b in m['BuildIdentities']:
        for k, tag in TAGS.items():
            c = b['Manifest'].get(k)
            if not c or not c.get('Info', {}).get('Path'): continue
            if change:
                if k == 'RestoreKernelCache' and 'kernel' in change: c['Info']['Path'] = change['kernel']
                if 'Digest' in c and k in change['keys']: c['Digest'] = digest(tree() + '/' + c['Info']['Path'], tag)
            names[k] = c['Info']['Path']
        c = b['Manifest'].get('KernelCache')
        if c and c.get('Info', {}).get('Path'): names.setdefault('KernelCache', c['Info']['Path'])
    if change: plistlib.dump(m, open(p, 'wb'))
    return names
def fast_mtree():
    p = tree() + '/' + manifest()['RestoreRamDisk']; im = bytearray(open(p, 'rb').read()); at, n = payload(im); w = Writer(Apfs(im[at:at + n]))
    f = '/usr/local/share/restore/options.plist'
    if w.find(f): return
    for d in ('/usr/local/share', '/usr/local/share/restore'):
        if w.find(d) is None: w.add(d, 0o40755)
    w.add(f, 0o100644, plistlib.dumps({'SealedVolumeUseFastMtree': True})); im[at:at + n] = w.save(); open(p, 'wb').write(im); manifest({'keys': ['RestoreRamDisk']}); say('option added to the restore ramdisk')
def ssh_mode():
    import tarfile
    t, n = tree(), manifest(); saved = ['BuildManifest.plist', n['RestoreRamDisk'], n['RestoreTrustCache'], n['Ap,RestoreTrustedExecutionMonitor']]
    for f in saved:
        if not os.path.exists(t + '/' + f + '.full-restore'): shutil.copyfile(t + '/' + f, t + '/' + f + '.full-restore')
    shutil.copyfile(t + '/' + n['Ap,RestoreTrustedExecutionMonitor'] + '.full-restore', t + '/' + n['Ap,RestoreTrustedExecutionMonitor'])
    stage = WORK + '/ssh-root'; shutil.rmtree(stage, ignore_errors=True); os.makedirs(stage); tar = H + '/rd/stage.tar'
    with tarfile.open(tar) as f:   # only the programs, for their code hashes
        for m in f:
            if m.isreg(): p = stage + '/' + m.name.lstrip('./'); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'wb').write(f.extractfile(m).read())
    subprocess.run([sys.executable, H + '/inject.py', t + '/' + n['RestoreRamDisk'] + '.full-restore', tar, t + '/' + n['RestoreRamDisk']], check=True, env=ENV)
    py('ssh-ramdisk-trustcache.py', t + '/' + n['RestoreTrustCache'] + '.full-restore', stage, t + '/' + n['RestoreTrustCache'])
    cli('fw', 'patch', '-l', LIB, NAME, '--restore-txm-precheck', log='txm.log')
    manifest({'kernel': n['KernelCache'], 'keys': list(TAGS)}); say('the tree boots the SSH ramdisk')
def full_mode():
    for f in glob.glob(glob.escape(tree()) + '/**/*.full-restore', recursive=True): os.replace(f, f[:-13])
# ---- iOS's two system images on a disk, and the dyld cache from one of them
def cryptexes():
    t = tree(); m = plistlib.load(open(t + '/iPhone-BuildManifest.plist', 'rb')); p = {tuple(i['Manifest'].get(k, {}).get('Info', {}).get('Path', '') for k in ('Cryptex1,SystemOS', 'Cryptex1,AppOS')) for i in m['BuildIdentities']}; p = {x for x in p if any(x)}; assert len(p) == 1; o, a = p.pop()
    plain = WORK + '/os.dmg'
    if open(t + '/' + o, 'rb').read(4) == b'AEA1': cli('fw', 'aea-decrypt', '-i', t + '/' + o, '-o', plain)
    else: shutil.copyfile(t + '/' + o, plain)
    say('reading the dyld cache from the system image'); v = Tree(Apfs(Mapped(plain))); out = WORK + '/os/System/Library/Caches/com.apple.dyld'; shutil.rmtree(WORK + '/os', ignore_errors=True); os.makedirs(out); i = v.find('/System/Library/Caches/com.apple.dyld')
    for n, (c, k, x) in v.kids[i].items():
        if v.mode(c) & 0xf000 == 0x8000: v.save_to(c, out + '/' + n)
    del v
    M = 1 << 20; up_ = lambda n: (n + M - 1) // M; A, B, X = up_(os.path.getsize(plain)), up_(os.path.getsize(t + '/' + a)), 8192; img = WORK + '/cryptex.img'; total = A + B + X + 3; sparse(img, total * M)
    apfs, rawt = '7C3457EF-0000-11AA-AA11-00306543ECAC', '0FC63DAF-8483-4772-8E79-3D69D8477DE4'; import uuid
    parts = [(2048, A * 2048, apfs), ((A + 1) * 2048, B * 2048, apfs), ((A + B + 1) * 2048, X * 2048, rawt)]; last = total * 2048 - 1; ents = b''.join(uuid.UUID(g).bytes_le + uuid.uuid4().bytes_le + struct.pack('<QQQ', s, s + n - 1, 0) + bytes(72) for s, n, g in parts).ljust(128 * 128, b'\0'); disk = uuid.uuid4().bytes_le
    def head(me, other, table): h = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', 0x10000, 92, 0, 0, me, other, 34, last - 33, disk, table, 128, 128, zlib.crc32(ents)); return (h[:16] + struct.pack('<I', zlib.crc32(h)) + h[20:]).ljust(512, b'\0')
    with open(img, 'r+b') as f:
        f.write(bytes(446) + struct.pack('<B3sB3sII', 0, b'\0\2\0', 0xee, b'\xff\xff\xff', 1, min(last, 0xffffffff)) + bytes(48) + b'\x55\xaa' + head(1, last, 2) + ents); f.seek((last - 32) * 512); f.write(ents + head(last, 1, last - 32))
        for src, at in ((plain, M), (t + '/' + a, (A + 1) * M)):
            with open(src, 'rb') as g:
                f.seek(at)
                while d := g.read(8 * M): f.write(d) if any(d[::4096]) or d.strip(b'\0') else f.seek(len(d), 1)
    os.remove(plain); say('system images on a disk'); return img, parts[2][0]
class Mapped:
    """A big image, read as it is needed; quacks like the bytearray that apfs.py takes."""
    def __init__(s, p): s.f = open(p, 'rb'); s.n = os.path.getsize(p)
    def __getitem__(s, k): a, b, _ = k.indices(s.n); s.f.seek(a); return bytearray(s.f.read(b - a))
COPY = open(T + '/cryptex-disk.sh', encoding='utf-8').read().split("COPY='", 1)[1].split("'\n", 1)[0]
GIGA = '''x=; for n in 1 2 3 4 5 6 7; do t=$(/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/DISKs$n 2>/dev/null); [ "$t" = xART ] && x=/dev/DISKs$n; done
[ -n "$x" ] || x=/dev/DISKs3
/sbin/mount_apfs "$x" /mnt7 2>/dev/null
if [ -f /mnt7/AA.gl ]; then
  out=$(/usr/libexec/seputil --gigalocker-init /mnt7 2>&1)
  case $out in *"doesn't exist"*) want=${out#*Gigalocker file (}; want=${want%%)*}; mv /mnt7/AA.gl "$want" && echo "gigalocker: AA.gl -> $want";; esac
fi
true'''
def listing(p):
    o = []
    for l in ssh('cd %s && ls -lnR .' % p, 1800).splitlines():
        if l.startswith('total '): continue
        l = re.sub(r' +', ' ', re.sub(r'^l[rwx-]{9}', 'l', l)); l = re.sub(r'^([^d ][^ ]*) \d+ (\d+ \d+ \d+ )', r'\1 \2', l); o.append(re.sub(r'^([^ ]+ [0-9 ]+) [A-Z][a-z]{2} \d+ [0-9:]+ ', r'\1 ', l))
    return o
# ---- steps
def prepare(): cli('fw', 'prepare', '-p', H + '/run', '-l', LIB, NAME, '-i', FW + '/iPhone17,3_27.0.1_24A446_Restore.ipsw', '-c', FW + '/cloudOS-26.4.ipsw', '--gpu-driver-bundle', FW + '/AppleParavirtGPUMetalIOGPUFamily.bundle', log='prepare.log')
def patch(): cli('fw', 'set-patches', '-l', LIB, NAME, '--block', 'kernel-cfw-paravirt_gles_renderer'); open(VM + '/.opengles-pending', 'w').close(); cli('fw', 'patch', '-l', LIB, NAME, log='patch.log')
def restore():
    down()
    for n, z in (('Disk.img', 64 << 30), ('nvram.bin', 33570816), ('SEPStorage', 524288)): sparse(VM + '/' + n, z)
    fast_mtree(); up(); cli('restore', '-l', LIB, NAME, '--ecid', open(VM + '/ecid').read().strip(), '-v', log='restore.log'); down()
state = {}
def ramdisk():
    py('nvram-autoboot.py', VM + '/nvram.bin', '--auto-boot', 'false'); ssh_mode(); state['img'], state['start'] = cryptexes(); up(state['img']); say('sending the SSH ramdisk')
    shutil.copyfile(CLI, WORK + '/ramdisk-cli.exe'); procs.append(subprocess.Popen([WORK + '/ramdisk-cli.exe', 'restore', '-l', LIB, NAME, '--ecid', open(VM + '/ecid').read().strip(), '--boot-ramdisk', '-v'], env=dict(ENV, VPHONE_RESTORE_BOOT_ARGS_EXTRA='serial=3'), stdout=open(WORK + '/ramdisk.log', 'w'), stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=0x08000000))
    for i in range(60):
        time.sleep(5)
        try:
            if 'uid=0' in ssh('id', 60, check=False): break
        except subprocess.TimeoutExpired: pass
    else: sys.exit('the SSH ramdisk did not answer')
    say('the SSH ramdisk answers')
    o = re.findall(r'iosdisk:(disk\d)', ssh('for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/disk${d}s2 ] && [ "$(/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/disk${d}s1 2>/dev/null)" = System ] && echo "iosdisk:disk$d"; done; true')); assert len(o) == 1, o; ios = o[0]
    print(ssh(GIGA.replace('DISK', ios))); print(ssh('sed s/disk1s/%ss/g /usr/bin/mount_filesystems | /bin/bash; /sbin/mount' % ios, 1800)); say('copying the system images inside the phone'); ssh(COPY, 1800)
    for a, b in (('/mnt8', 'OS'), ('/mnt9', 'App')):
        x, y = listing(a), listing('/mnt1/System/Cryptexes/' + b); assert len(x) > 10 and x == y, 'the copy of %s differs' % b; say(b, 'copied,', len(x), 'lines agree')
    ssh('/sbin/umount /mnt8; /sbin/umount /mnt9; true', check=False)
    mark = 'vphone-transfer-' + secrets.token_hex(8)
    with open(state['img'], 'r+b') as f: f.seek(state['start'] * 512); f.write(mark.encode().ljust(4096))
    d = re.findall(r'transfer:(/dev/rdisk\ds3)', ssh('for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/rdisk${d}s3 ] && dd if=/dev/rdisk${d}s3 bs=4096 count=1 2>/dev/null | grep -q %s && echo transfer:/dev/rdisk${d}s3; done; true' % mark)); state['transfer'] = '%s|%d|%d|%s' % (state['img'], state['start'] * 512, 8192 << 20, d[0]) if d else ''; say('transfer disk', d)
def cfw():
    os.makedirs(WORK + '/tmp', exist_ok=True)
    cli('cfw', 'install', '-l', LIB, NAME, '--work-parent', WORK + '/tmp', '--keep-artifacts', log='cfw.log', VPHONE_CRYPTEX_OS_MOUNT=WORK + '/os', VPHONE_TRANSFER_DISK=state.get('transfer', os.environ.get('TRANSFER', '')))
    say('launch images'); launch_images(); ssh('sync; /sbin/umount /mnt2; /sbin/umount /mnt6; /sbin/umount /mnt1; sync', check=False); down()
def launch_images():
    import importlib.util, tempfile
    s = importlib.util.spec_from_file_location('sli', T + '/skip-launch-images.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
    def run(command, data=None):
        r = subprocess.run([SSH, *SSHARGS.split(), command], env=ENV, input=data if data is not None else b'', timeout=300, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode: raise RuntimeError(r.stderr.decode(errors='replace')[-400:])
        return r.stdout
    m.ssh = run; sys.argv = ['skip-launch-images.py', CLI]; os.environ['PATH'] = ENV['PATH']
    try: m.main()
    except SystemExit as e: say('launch images:', e.code)
def finish():
    down(); cli('cfw', 'flip-snapshot', VM + '/Disk.img'); cli('fw', 'set-patches', '-l', LIB, NAME); py('nvram-autoboot.py', VM + '/nvram.bin', '--auto-boot', 'true'); full_mode(); py('display-scale.py', VM + '/nvram.bin', '2')
    d = open(VM + '/nvram.bin', 'rb').read(); assert b'auto-boot=true' in d and b'auto-boot=false' not in d; say('done')
if __name__ == '__main__':
    os.makedirs(WORK, exist_ok=True); steps = sys.argv[3:]
    if steps == ['all']: steps = ['prepare', 'patch', 'restore', 'ramdisk', 'cfw', 'finish']
    try:
        for s in steps: t = time.time(); say('==', s); globals()[s](); say('==', s, 'took %d s' % (time.time() - t))
    finally:
        if 'KEEP' not in os.environ: down()
