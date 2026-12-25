"""vphone_make.py --dest FOLDER [--files FOLDER] [--device ID] [--log FILE] ...: makes a phone on Windows alone.

Started by app/vphone-make.ps1, which has checked the PC and the folder. Everything it needs is beside it
(maker/build.sh puts it there): ../bin/ has the programs, python/ this interpreter, tools/ and setup/ the scripts
of vphone-linux it shares with the way through WSL. The order and the commands are those of
vphone-linux/setup/create-vm.sh. What it writes to the log is what the window reads: "==> ▶ part",
"==>   part took M min S s" and PROGRESS lines.

While it works, everything is in FOLDER/.make; the phone moves up into FOLDER when it is whole. The downloads
are in the --files folder, which a second phone uses again."""
import argparse, contextlib, ctypes, glob, hashlib, http.client, json, msvcrt, os, plistlib, re, secrets, shutil, socket, struct
import subprocess, sys, tarfile, threading, time, traceback, urllib.request, uuid, zipfile, zlib
from ctypes import wintypes
H = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/'); sys.path.insert(0, H)
from apfsw import Apfs, Tree, Writer, check, payload
GB = 1 << 30; QUIET = 0x08000000   # CREATE_NO_WINDOW
CDN = 'https://updates.cdn-apple.com/'; CLI_URL = 'https://github.com/Lakr233/vphone-cli/releases/download/%s/VPhone-%s.zip'
CLOUDOS = dict(name='cloudOS-26.4.ipsw', size=1199454323, sha='c0ecdb4b310cf5239ab2b248dd3098eec297dc5aa3bbe6ada27273262b0b8b64',
    url=CDN + 'private-cloud-compute/c0ecdb4b310cf5239ab2b248dd3098eec297dc5aa3bbe6ada27273262b0b8b64')
IOS = {
    'iPhone17,3': dict(name='iPhone17,3_27.0.1_24A446_Restore.ipsw', size=12343857610, sha='fc87bb9da8c03d0154d87531950f4a170195f6663ee5208653fa7a26bafb9469',
        url=CDN + '2026FallFCS/38dca0ee-bb5d-4132-ad13-62d57bcd6d32/iPhone17,3_27.0.1_24A446_Restore.ipsw'),
    'iPhone19,4': dict(name='iPhone19,4_27.1_24A94425_Restore.ipsw', size=12724731538, sha='58fbfda85615e90221136d55288f64c9f41386510f8cd77feb8c9d20cc0a782e',
        url=CDN + '2026FallFCS/3f41a447-d8a6-48ae-83ae-056a64f57fd4/iPhone19,4_27.1_24A94425_Restore.ipsw'),
    'iPad16,1': dict(name='iPad16,1,iPad16,2_27.0.1_24A446_Restore.ipsw', size=11759417454, sha='8279171abaa2627899cc25d120cbb5d52a985c81a00396a4d202703c45fca8c9',
        url=CDN + '2026FallFCS/46399de6-53d0-47ec-baea-c203630bcee9/iPad16,1,iPad16,2_27.0.1_24A446_Restore.ipsw'),
}
# The boot ROMs come from one release of vphone-cli and the parts put inside the phone from a later one, as in WSL.
ROMS = dict(name='VPhone-2.17.1.zip', size=43422675, sha='3aa6b4e97278b2fa4d0cede80569f135316310d69daf75ecd5a4ccfdd0b317e9', url=CLI_URL % ('2.17.1', '2.17.1'))
PARTS = dict(name='VPhone-2.20.0.zip', size=47419154, sha='ba906cc7c3cc2aa1527a3102e06ea8a9f5251b356f64230cba15dd33c8f7419f', url=CLI_URL % ('2.20.0', '2.20.0'))
SSHTAR = dict(name='ssh.tar.gz', size=11689859, sha='ddfa230acd2789c7e61ddb0d2ec3df9a6c741f2ddcab58fc1a826d278be1d74d',
    url='https://github.com/verygenericname/sshtars/raw/9f9551a14a268148d920370635e9c1bce33bf49c/ssh.tar.gz')
DRIVER = 'AppleParavirtGPUMetalIOGPUFamily.bundle'

class Failed(Exception): pass
class Again(Exception):
    """A start of the restore OS or the SSH ramdisk that did not answer: not a failure of what it was for."""

# ---- the log
T0 = time.time()
def line(text): sys.stdout.write(text + '\n'); sys.stdout.flush()
def progress(text): line('PROGRESS ' + text)
def say(*a): line('[%5d s] %s' % (time.time() - T0, ' '.join(map(str, a))))
def tail(path, n=15):
    try:
        with open(path, 'rb') as f: return '\n'.join('    ' + l for l in f.read()[-20000:].decode(errors='replace').splitlines()[-n:])
    except OSError: return ''

# ---- Windows
k32 = ctypes.WinDLL('kernel32', use_last_error=True)
k32.CreateFileW.restype = k32.CreateJobObjectW.restype = k32.GetCurrentProcess.restype = wintypes.HANDLE
k32.DeviceIoControl.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p, ctypes.c_void_p]
k32.SetFilePointerEx.argtypes = [wintypes.HANDLE, ctypes.c_longlong, ctypes.c_void_p, wintypes.DWORD]
k32.SetEndOfFile.argtypes = k32.CloseHandle.argtypes = [wintypes.HANDLE]
k32.SetInformationJobObject.argtypes = k32.SetProcessInformation.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
k32.TerminateJobObject.argtypes = [wintypes.HANDLE, wintypes.UINT]
k32.SetThreadExecutionState.argtypes = [wintypes.DWORD]
k32.SetProcessAffinityMask.argtypes = [wintypes.HANDLE, ctypes.c_size_t]
def new_job(process):
    """A job object with this process in it: it and everything it starts end when the job does, at the latest with this program."""
    class Limits(ctypes.Structure):
        _fields_ = [('times', ctypes.c_int64 * 2), ('flags', wintypes.DWORD), ('sizes', ctypes.c_size_t * 2), ('active', wintypes.DWORD),
                    ('affinity', ctypes.c_size_t), ('classes', wintypes.DWORD * 2), ('io', ctypes.c_uint64 * 6), ('memory', ctypes.c_size_t * 4)]
    job = k32.CreateJobObjectW(None, None); l = Limits(); l.flags = 0x2000   # KILL_ON_JOB_CLOSE
    if not (k32.SetInformationJobObject(job, 9, ctypes.byref(l), ctypes.sizeof(l)) and k32.AssignProcessToJobObject(job, process)):
        say('no job object:', ctypes.get_last_error())
    return job
def sparse(path, size):
    """An empty file that takes no room until it is written to."""
    h = k32.CreateFileW(path, 0xC0000000, 0, None, 2, 0x80, None)
    if h in (None, wintypes.HANDLE(-1).value): raise ctypes.WinError(ctypes.get_last_error())
    try:
        n = wintypes.DWORD()
        if not k32.DeviceIoControl(h, 0x900C4, None, 0, None, 0, ctypes.byref(n), None) and size > GB:
            progress('This drive has no sparse files: the phone will take its full 64 GB.')
        if not k32.SetFilePointerEx(h, size, None, 0) or not k32.SetEndOfFile(h): raise ctypes.WinError(ctypes.get_last_error())
    finally: k32.CloseHandle(h)
def free_port(want):
    """`want`, or another one where a program has it: iTunes' own service sits on 27015."""
    for p in (want, 0):
        with socket.socket() as s:
            try: s.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1); s.bind(('127.0.0.1', p)); return s.getsockname()[1]
            except OSError: pass
    raise Failed('no free local port')
def remove(path):
    """A scanner can hold a file that was just written: try for a while."""
    for i in range(20):
        try:
            if os.path.isdir(path): shutil.rmtree(path)
            elif os.path.lexists(path): os.remove(path)
            return
        except OSError:
            if i == 19: raise
            time.sleep(1)

# ---- programs
class Maker: pass
M = Maker()   # what main() sets: folders, device, ports, environment
def cli(*a, log, **env):
    say('vphone-cli', *a[:2]); p = M.run + '/' + log
    with open(p, 'w') as f:
        r = subprocess.run([M.cli, *a], env=dict(M.env, **env), stdout=f, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=QUIET)
    if r.returncode: line(tail(p)); raise Failed('vphone-cli %s failed (%d); its log is %s' % (' '.join(a[:2]), r.returncode, p.replace('/', '\\')))
def py(script, *a):
    r = subprocess.run([sys.executable, H + '/' + script, *a], env=M.env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=QUIET)
    out = r.stdout.decode(errors='replace').replace('\r', '').strip()
    if out: line(out)
    if r.returncode: raise Failed('%s failed (%d)' % (script, r.returncode))
def ssh_raw(cmd, data=None, timeout=600):
    return subprocess.run([M.vssh, str(M.ssh), cmd], env=M.env, timeout=timeout, input=data if data is not None else b'', stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=QUIET)
def ssh(cmd, timeout=600, data=None, check=True):
    try: r = ssh_raw(cmd, data, timeout)
    except subprocess.TimeoutExpired:
        if check: raise Failed('the phone did not finish in %d minutes: %s' % (timeout // 60, cmd[:80]))
        return ''
    if check and r.returncode: raise Failed('in the phone: %s: %s' % (cmd[:80], (r.stderr or r.stdout).decode(errors='replace')[-400:].strip()))
    return r.stdout.decode(errors='replace')

# ---- downloads
def good(item, path):
    """Whether a file is whole. Its hash is read once; afterwards its size and time stand for it."""
    if not os.path.exists(path) or os.path.getsize(path) != item['size']: return False
    mark = '%s %d' % (item['sha'], os.stat(path).st_mtime_ns)
    with contextlib.suppress(OSError), open(path + '.ok') as f:
        if f.read() == mark: return True
    if item['sha']:
        say('checking', item['name'])
        with open(path, 'rb') as f:
            if hashlib.file_digest(f, 'sha256').hexdigest() != item['sha']: return False
    with open(path + '.ok', 'w') as f: f.write(mark)
    return True
@contextlib.contextmanager
def alone(name):
    """Two makers must not write the same thing in the downloads' folder. The lock goes with the program."""
    with open(M.files + '/.lock-' + name, 'w') as f:
        said = False
        while True:
            try: msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1); break
            except OSError:
                if not said: progress('Another phone is being made that needs %s too; waiting for it to have it.' % name); said = True
                time.sleep(3)
        try: yield
        finally: f.seek(0); msvcrt.locking(f.fileno(), msvcrt.LK_UNLCK, 1)
def fetch(item):
    with alone(item['name']): get(item)
def get(item):
    path = M.files + '/' + item['name']; part = path + '.part'; size = item['size']; name = item['name']
    if good(item, path): return
    if os.path.exists(path): progress('%s is not the expected file; it is downloaded again.' % name); remove(path)
    have = os.path.getsize(part) if os.path.exists(part) else 0
    if have > size: remove(part); have = 0
    progress('Downloading %s (%s)%s.' % (name, '%.1f GB' % (size / 1e9) if size > 1e9 else '%d MB' % (size / 1e6), ', going on after %.1f GB' % (have / 1e9) if have > 1e8 else ''))
    stuck, said, seen, why = 0, time.time(), have, ''
    while have < size:
        before = have
        try:
            q = urllib.request.Request(item['url'], headers={'User-Agent': 'vphone-windows', **({'Range': 'bytes=%d-' % have} if have else {})})
            with urllib.request.urlopen(q, timeout=60) as r, open(part, 'ab' if have and r.status == 206 else 'wb') as f:
                if r.status != 206: have = 0
                while b := r.read(1 << 20):
                    f.write(b); have += len(b); now = time.time()
                    if now - said >= 10:
                        progress('Downloading %s: %.2f of %.2f GB, %.1f MB/s.' % (name, have / 1e9, size / 1e9, (have - seen) / 1e6 / (now - said))); said, seen = now, have
            why = 'the server ended the download early'
        except (OSError, ValueError, http.client.HTTPException) as e:
            if getattr(e, 'errno', 0) == 28: raise Failed('The drive is full: %s could not be downloaded.' % name)
            why = str(e) or repr(e)
        if have >= size: break
        stuck = stuck + 1 if have <= before else 0
        # A dead address never adds a byte; a slow link that keeps adding some is never given up.
        if stuck >= 20:
            raise Failed('Could not download %s: %s. Address: %s . If this PC cannot reach it, get the file another way, put it at %s and start again.' % (name, why, item['url'], path.replace('/', '\\')))
        if stuck in (1, 5, 10, 15): progress('The download of %s stopped (%s); trying again.' % (name, why))
        time.sleep(min(30, 3 * stuck + 1))
    os.replace(part, path)
    if not good(item, path): remove(path); raise Failed('%s arrived damaged and was deleted. Start again to download it again.' % name)

# ---- the restore tree
def tree():
    t = [p.replace('\\', '/') for p in glob.glob(glob.escape(M.vm) + '/*_Restore')]
    if len(t) != 1: raise Failed('the prepared firmware is not there')
    return t[0]
def read(path):
    with open(path, 'rb') as f: return f.read()
def write(path, data):
    with open(path, 'wb') as f: f.write(data)
def digest(path, tag):
    d = read(path); i = d.find(b'\x16\x04IM4P', 0, 32)
    if i < 0 or d[i + 6:i + 8] != b'\x16\x04': raise Failed('not an IM4P file: ' + path)
    return hashlib.sha384(d[:i + 8] + tag + d[i + 12:]).digest()
TAGS = {'RestoreKernelCache': b'rkrn', 'RestoreRamDisk': b'rdsk', 'RestoreTrustCache': b'rtsc', 'Ap,RestoreTrustedExecutionMonitor': b'rtrx'}
def manifest(change=None):
    """The names of the restore's boot files; with `change`, their digests (and the kernel's name) brought along."""
    t = tree(); m = plistlib.loads(read(t + '/BuildManifest.plist')); names = {}
    for b in m['BuildIdentities']:
        for k, tag in TAGS.items():
            c = b['Manifest'].get(k)
            if not c or not c.get('Info', {}).get('Path'): continue
            if change:
                if k == 'RestoreKernelCache' and 'kernel' in change: c['Info']['Path'] = change['kernel']
                if 'Digest' in c and k in change['keys']: c['Digest'] = digest(t + '/' + c['Info']['Path'], tag)
            names[k] = c['Info']['Path']
        c = b['Manifest'].get('KernelCache')
        if c and c.get('Info', {}).get('Path'): names.setdefault('KernelCache', c['Info']['Path'])
    if change: write(t + '/BuildManifest.plist', plistlib.dumps(m))
    return names
OPTIONS = '/usr/local/share/restore/options.plist'
def fast_mtree(on):
    """The option that seals the System volume without checking every file first (tools/restore-options.py)."""
    p = tree() + '/' + manifest()['RestoreRamDisk']; im = bytearray(read(p)); at, n = payload(im); w = Writer(Apfs(im[at:at + n]))
    if bool(w.find(OPTIONS)) == on: return
    if on:
        for d in ('/usr/local/share', '/usr/local/share/restore'):
            if w.find(d) is None: w.add(d, 0o40755)
        w.add(OPTIONS, 0o100644, plistlib.dumps({'SealedVolumeUseFastMtree': True}))
    else: w.remove(OPTIONS)
    im[at:at + n] = w.save(); write(p, im); manifest({'keys': ['RestoreRamDisk']})
# Not needed in the SSH ramdisk, and what the ramdisk gives up for the room (tools/ssh-ramdisk-stage.sh, -inject.sh).
LEAVE = ('/usr/share/misc/magic.mgc', '/usr/trollstore')
DROP = ('/usr/bin/img4tool', '/usr/bin/img4', '/usr/sbin/dietappleh13camerad', '/usr/sbin/dietappleh16camerad', '/usr/local/bin/wget', '/usr/local/bin/procexp', '/usr/standalone/firmware/S6TUUP1')
def ssh_ramdisk(stock, out, stage):
    """The stock restore ramdisk with the SSH tools in it; their programs also go to `stage`, for their code hashes."""
    under = lambda p, l: any(p == d or p.startswith(d + '/') for d in l)
    im = bytearray(read(stock)); at, n = payload(im); w = Writer(Apfs(im[at:at + n]))
    for p in DROP: w.remove(p)
    with tarfile.open(M.files + '/' + SSHTAR['name']) as tar:
        for m in tar:
            p = '/' + m.name.lstrip('./').rstrip('/')
            if p == '/' or under(p, LEAVE): continue
            if '..' in p.split('/'): raise Failed('unexpected entry in ssh.tar.gz: ' + p)
            data = tar.extractfile(m).read() if m.isreg() or m.islnk() else None
            if m.isreg(): os.makedirs(os.path.dirname(stage + p), exist_ok=True); write(stage + p, data)
            if under(p, DROP): continue
            i = w.find(p)
            if i is not None and w.mode(i) & 0xf000 != 0x4000: w.remove(p); i = None
            if m.isdir():
                if i is None: w.add(p, 0x4000 | m.mode & 0o7777)
            elif m.issym(): w.add(p, 0xa000 | 0o755, link=m.linkname)
            elif data is not None: w.add(p, 0x8000 | m.mode & 0o7777, data)
            else: raise Failed('unexpected entry in ssh.tar.gz: ' + p)
    for i, v in w.ino.items():
        if struct.unpack_from('<II', v, 72) != (0, 0): v = bytearray(v); struct.pack_into('<II', v, 72, 0, 0); w.ino[i] = bytes(v)   # all of it root's
    new = w.save(); check(new); im[at:at + n] = new; write(out, im)
def ssh_mode():
    t, n = tree(), manifest()
    for f in ('BuildManifest.plist', n['RestoreRamDisk'], n['RestoreTrustCache'], n['Ap,RestoreTrustedExecutionMonitor']): shutil.copyfile(t + '/' + f, t + '/' + f + '.full-restore')
    stage = M.run + '/ssh-root'; remove(stage); os.makedirs(stage)
    ssh_ramdisk(t + '/' + n['RestoreRamDisk'] + '.full-restore', t + '/' + n['RestoreRamDisk'], stage)
    py('tools/ssh-ramdisk-trustcache.py', t + '/' + n['RestoreTrustCache'] + '.full-restore', stage, t + '/' + n['RestoreTrustCache'])
    cli('fw', 'patch', '-l', M.lib, M.name, '--restore-txm-precheck', log='txm.log')
    manifest({'kernel': n['KernelCache'], 'keys': list(TAGS)}); say('the firmware starts the SSH ramdisk')
def full_mode():
    for f in glob.glob(glob.escape(tree()) + '/**/*.full-restore', recursive=True): os.replace(f, f[:-len('.full-restore')])

# ---- the phone in the emulator, without a window, and its USB host
class Phone:
    def __init__(s): s.procs = []; s.qemu = None
    def down(s):
        for p in s.procs[::-1]: s.end(p)
        if s.procs: time.sleep(2)
        s.procs = []; s.qemu = None
    def start(s, args, log, **env):
        with open(M.run + '/' + log, 'w') as f:
            p = subprocess.Popen(args, env=dict(M.env, **env), stdout=f, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=QUIET)
        p.job = new_job(int(p._handle)); s.procs.append(p); return p
    def end(s, p):
        """With what it started: vphone-cli runs restore.exe."""
        if p.job: k32.TerminateJobObject(p.job, 1); k32.CloseHandle(p.job); p.job = None
        p.wait()
    def up(s, extra=None, bulk='16384'):
        s.down(); q = M.vm.replace(',', ',,'); port = free_port(4499); raw = 'format=raw,file.locking=off'
        a = [M.qemu, '-L', M.share, '-M', 'vresearch101,ecid=%s,sep-rom=%s/OpenSEP.bin' % (M.ecid(), q), '-accel', 'tcg,tb-size=2048', '-smp', '%d,maxcpus=9' % M.smp, '-m', '8G', '-bios', M.vm + '/OpenAVB.bin',
             '-drive', 'file=%s/nvram.bin,if=pflash,offset=16384,%s' % (q, raw), '-drive', 'file=%s/Disk.img,if=pflash,%s' % (q, raw), '-drive', 'file=%s/Disk.img,if=none,id=root-pci,%s' % (q, raw),
             '-drive', 'file=%s/nvram.bin,if=none,id=aux-pci,offset=16384,%s' % (q, raw), '-drive', 'file=%s/SEPStorage,if=none,id=sep-storage,%s' % (q, raw),
             '-serial', 'file:%s/serial.log' % M.run, '-monitor', 'none', '-display', 'none', '-chardev', 'socket,id=vusb,host=127.0.0.1,port=%d,server=on,wait=off' % port, '-global', 'vresearch-vusb.chardev=vusb']
        if extra: a += ['-drive', 'file=%s,if=none,id=extra,%s' % (extra.replace(',', ',,'), raw), '-device', 'virtio-blk-pci,drive=extra']
        remove(M.run + '/serial.log'); say('starting the phone in DFU'); s.qemu = s.start(a, 'qemu.log'); h = int(s.qemu._handle)
        if M.affinity: k32.SetProcessAffinityMask(h, M.affinity)
        k32.SetProcessInformation(h, 4, (wintypes.DWORD * 3)(1, 1, 0), 12)   # it has no window: keep Windows from slowing it down for that
        for _ in range(22): time.sleep(1); s.alive()   # the USB host's own tries reach a minute beyond this
        s.start([sys.executable, H + '/usbhost.py', str(port), str(M.rpc), str(M.mux), str(M.ssh)], 'usbhost.log', VUSB_BULK=bulk); time.sleep(4)
    def alive(s):
        if s.qemu.poll() is not None: line(tail(M.run + '/qemu.log')); raise Failed('the emulator ended by itself (0x%x)' % (s.qemu.returncode & 0xffffffff))
    def silent(s):
        """The restore OS was started and never appeared on USB (as in tools/restore-wait.sh)."""
        with contextlib.suppress(OSError):
            l = read(M.run + '/usbhost.log').decode(errors='replace')
            return 'no answer to the USB reset' in (l.rstrip().splitlines() or [''])[-1] and not re.search('discovered: 05ac:12a[8c]', l)
        return False
phone = Phone()

# ---- the parts, in order
def firmware(done):
    if 'prepare' not in done: fetch(CLOUDOS); fetch(IOS[M.device])
    for item in (ROMS, PARTS, SSHTAR): fetch(item)
    with alone('parts'): resources()
def resources():
    res = M.files + '/resources'; want = (ROMS['sha'] + PARTS['sha']).encode()
    with contextlib.suppress(OSError):
        if read(res + '/.whole') == want: return
    new = res + '.new'; remove(res); remove(new); os.makedirs(new + '/scripts'); inside = 'VPhone.bundle/Contents/Resources/'
    for item, wants in ((ROMS, ('OpenAVB/OpenAVB.bin', 'OpenSEP/OpenSEP.bin')), (PARTS, ('guest-resources/',))):
        with zipfile.ZipFile(M.files + '/' + item['name']) as z:
            for i in z.infolist():
                n = i.filename[len(inside):] if i.filename.startswith(inside) else ''
                if not n.startswith(wants) or i.is_dir() or '..' in n.split('/'): continue
                os.makedirs(os.path.dirname(new + '/' + n), exist_ok=True); write(new + '/' + n, z.read(i))
    for f in ('OpenAVB/OpenAVB.bin', 'OpenSEP/OpenSEP.bin', 'guest-resources/vphoned', 'guest-resources/launchdhook-vphone.dylib', 'guest-resources/SystemHook-vphone.dylib'):
        if not os.path.exists(new + '/' + f): raise Failed("vphone-cli's release package has no " + f)
    write(new + '/.whole', want); os.replace(new, res)
def aea_key(p):
    with open(p, 'rb') as f:
        h = f.read(12)
        if h[:4] != b'AEA1': return None
        d = f.read(struct.unpack_from('<I', h, 8)[0])
    at = 0
    while at + 4 <= len(d):
        n = struct.unpack_from('<I', d, at)[0]
        if n < 5 or at + n > len(d): break
        k, _, v = d[at + 4:at + n].partition(b'\0'); at += n
        if k == b'encryption_key' and re.fullmatch(rb'[0-9a-fA-F]{64}', v): return 'hex:' + v.decode()
class Mapped:
    """A big image, read as it is needed; stands for the bytearray that apfs.py takes."""
    def __init__(s, p): s.f = open(p, 'rb'); s.n = os.path.getsize(p)
    def __getitem__(s, k): a, b, _ = k.indices(s.n); s.f.seek(a); return bytearray(s.f.read(b - a))
def gpu_driver(done):
    if 'prepare' in done: return
    with alone('parts'): driver()
def driver():
    """The paravirtual GPU's driver, out of the system image in the cloudOS firmware. One for all phones."""
    whole = lambda d: all(os.path.exists(d + '/' + f) and os.path.getsize(d + '/' + f) for f in ('AppleParavirtGPUMetalIOGPUFamily', 'Info.plist', '_CodeSignature/CodeResources'))
    out = M.files + '/' + DRIVER; new = out + '.new'; path = '/System/Library/Extensions/' + DRIVER; a, d = M.run + '/image.aea', M.run + '/image.dmg'
    if whole(out): return
    remove(out); remove(new)
    with zipfile.ZipFile(M.files + '/' + CLOUDOS['name']) as z:
        for i in sorted((i for i in z.infolist() if i.filename.endswith('.dmg.aea')), key=lambda i: -i.file_size):
            with z.open(i) as s, open(a, 'wb') as t: shutil.copyfileobj(s, t, 1 << 23)
            key = aea_key(a)
            if not key: continue
            cli('fw', 'aea-decrypt', '-i', a, '-o', d, '--key-value', key, log='aea.log'); f = Mapped(d)
            try:
                v = Tree(Apfs(f)); n = v.find(path)
                if n is None: continue
                os.makedirs(new)
                for p, c in v.walk(n):
                    if v.mode(c) & 0xf000 == 0x4000: os.makedirs(new + p, exist_ok=True)
                    else: os.makedirs(os.path.dirname(new + p), exist_ok=True); v.save_to(c, new + p)
                break
            finally: f.f.close()
    remove(a); remove(d)
    if not whole(new): raise Failed('the graphics driver is not in ' + CLOUDOS['name'])
    os.replace(new, out)
def bundle(done):
    remove(M.vm); M.env['ZERO_DISK'] = '0'; py('setup/lib/make-bundle.py', M.vm, M.device, str(M.scale)); write(M.vm + '/cid', b'3\n')
    for f in ('OpenAVB', 'OpenSEP'): shutil.copyfile('%s/resources/%s/%s.bin' % (M.files, f, f), '%s/%s.bin' % (M.vm, f))
def prepare(done):
    for t in glob.glob(glob.escape(M.vm) + '/*_Restore') + [M.vm + '/FirmwareOriginals']: remove(t)
    cli('fw', 'prepare', '-p', M.files + '/resources', '-l', M.lib, M.name, '-i', M.files + '/' + IOS[M.device]['name'], '-c', M.files + '/' + CLOUDOS['name'], '--gpu-driver-bundle', M.files + '/' + DRIVER, log='prepare.log')
GLES = 'kernel-cfw-paravirt_gles_renderer'   # it keeps the SSH ramdisk off USB: the phone gets it at its first start (create-vm.sh, defer_gles)
def patch(done):
    cli('fw', 'set-patches', '-l', M.lib, M.name, '--block', GLES, log='patches.log'); write(M.vm + '/.opengles-pending', b''); cli('fw', 'patch', '-l', M.lib, M.name, log='patch.log')
SAYS = {'upload filesystem': 'sending the system image', 'verify filesystem': 'checking the system image'}
def restore_once(fast, bulk):
    phone.down(); full_mode()
    for n, z in (('Disk.img', 64 * GB), ('nvram.bin', 33570816), ('SEPStorage', 524288)): remove(M.vm + '/' + n); sparse(M.vm + '/' + n, z)
    fast_mtree(fast); phone.up(bulk=bulk); say('vphone-cli restore'); log = M.run + '/restore.log'
    p = phone.start([M.cli, 'restore', '-l', M.lib, M.name, '--ecid', M.ecid(), '-v'], 'restore.log')
    done, last, sizes, at, said, moved = None, '', None, 0, time.time(), time.time(); finished = lambda t: re.search('restore finished', t, re.I)
    while p.poll() is None:
        time.sleep(3); phone.alive(); now = time.time()
        with open(log, 'rb') as f: f.seek(at); new = f.read()
        at += len(new); new = new.decode(errors='replace')
        for a, b in re.findall(r'STEP ([a-zA-Z ]+?) (\d+)%', new):
            if a in SAYS: last = '%s, %s%%' % (SAYS[a], b) if b != '100' or a != 'verify filesystem' else 'setting the installed system up'
        if 'Sealing System Volume' in new: last = 'sealing the system volume'
        if done is None and finished(new): done = now
        # The tool can wait for the device to come back after a finished restore (issue 19).
        if done and now - done > 120: say('the phone reports the restore finished; the tool is stopped'); phone.end(p); return
        if done is None and phone.silent(): raise Again('the restore system did not answer on USB')
        z = [os.path.getsize(M.run + '/' + f) if os.path.exists(M.run + '/' + f) else 0 for f in ('restore.log', 'serial.log', 'usbhost.log')]
        if z != sizes: sizes, moved = z, now
        if now - moved > 3600: raise Failed('nothing happened in the phone for an hour')
        if last and now - said >= 60: progress('Installing iOS: %s.' % last); said = now
    if p.returncode and not finished(read(log).decode(errors='replace')): line(tail(log)); raise Failed('the restore ended with %d' % p.returncode)
def restore(done):
    tries, starts = 1, 0
    while True:
        try: return restore_once(*((True, '16384') if tries < 3 else (False, '0')))   # the last one as a real device is restored
        except Again as e:
            starts += 1; why = str(e)
            if starts <= 3: progress('%s; starting it again (%d of 3).' % (why[0].upper() + why[1:], starts)); continue
        except Failed as e: why = str(e)
        finally: phone.down()
        keep = '%s/failed-restore-%d' % (M.run, tries); remove(keep); os.makedirs(keep)
        for f in ('restore.log', 'serial.log', 'usbhost.log', 'qemu.log'):
            with contextlib.suppress(OSError): shutil.copyfile(M.run + '/' + f, keep + '/' + f)
        if tries == 3: raise Failed('Installing iOS failed three times: ' + why)
        tries += 1; progress('Installing iOS failed (%s); trying again on a blank disk (%d of 3).' % (why, tries))
def system_images():
    """iOS's two system images on a virtual disk, with a third part for large changes; and the dyld cache out of one."""
    t = tree(); m = plistlib.loads(read(t + '/iPhone-BuildManifest.plist'))
    p = {tuple(i['Manifest'].get(k, {}).get('Info', {}).get('Path', '') for k in ('Cryptex1,SystemOS', 'Cryptex1,AppOS')) for i in m['BuildIdentities']}; p = [x for x in p if all(x)]
    if len(p) != 1: raise Failed('the firmware names %d pairs of system images' % len(p))
    plain = []
    for n, f in zip(('os', 'app'), p[0]):
        with open(t + '/' + f, 'rb') as g: sealed = g.read(4) == b'AEA1'
        if sealed: cli('fw', 'aea-decrypt', '-i', t + '/' + f, '-o', M.run + '/' + n + '.dmg', log='aea.log')
        plain.append(M.run + '/' + n + '.dmg' if sealed else t + '/' + f)
    say('reading the dyld cache from the system image'); where = '/System/Library/Caches/com.apple.dyld'; remove(M.run + '/os'); os.makedirs(M.run + '/os' + where)
    f = Mapped(plain[0]); v = Tree(Apfs(f))
    for n, (c, _, _) in v.kids[v.find(where)].items():
        if v.mode(c) & 0xf000 == 0x8000: v.save_to(c, M.run + '/os' + where + '/' + n)
    f.f.close(); del v
    MB = 1 << 20; up = lambda n: (n + MB - 1) // MB; A, B, X = up(os.path.getsize(plain[0])), up(os.path.getsize(plain[1])), 8192; img = M.run + '/system.img'; total = A + B + X + 3; sparse(img, total * MB)
    apfs, other = '7C3457EF-0000-11AA-AA11-00306543ECAC', '0FC63DAF-8483-4772-8E79-3D69D8477DE4'; last = total * 2048 - 1; disk = uuid.uuid4().bytes_le
    parts = [(2048, A * 2048, apfs), ((A + 1) * 2048, B * 2048, apfs), ((A + B + 1) * 2048, X * 2048, other)]
    table = b''.join(uuid.UUID(g).bytes_le + uuid.uuid4().bytes_le + struct.pack('<QQQ', s, s + n - 1, 0) + bytes(72) for s, n, g in parts).ljust(128 * 128, b'\0')
    def head(me, twin, at):
        h = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', 0x10000, 92, 0, 0, me, twin, 34, last - 33, disk, at, 128, 128, zlib.crc32(table)); return (h[:16] + struct.pack('<I', zlib.crc32(h)) + h[20:]).ljust(512, b'\0')
    with open(img, 'r+b') as f:
        f.write(bytes(446) + struct.pack('<B3sB3sII', 0, b'\0\2\0', 0xee, b'\xff\xff\xff', 1, min(last, 0xffffffff)) + bytes(48) + b'\x55\xaa' + head(1, last, 2) + table)
        f.seek((last - 32) * 512); f.write(table + head(last, 1, last - 32))
        for src, at in ((plain[0], MB), (plain[1], (A + 1) * MB)):
            with open(src, 'rb') as g:
                f.seek(at)
                while d := g.read(8 * MB): f.write(d) if d.strip(b'\0') else f.seek(len(d), 1)
    for f in plain:
        if f.startswith(M.run): remove(f)
    return img, parts[2][0] * 512, X * MB
GIGALOCKER = '''x=; for n in 1 2 3 4 5 6 7; do t=$(/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/DISKs$n 2>/dev/null); [ "$t" = xART ] && x=/dev/DISKs$n; done
[ -n "$x" ] || x=/dev/DISKs3
/sbin/mount_apfs "$x" /mnt7 2>/dev/null
if [ -f /mnt7/AA.gl ]; then
  out=$(/usr/libexec/seputil --gigalocker-init /mnt7 2>&1)
  case $out in *"doesn't exist"*) want=${out#*Gigalocker file (}; want=${want%%)*}; mv /mnt7/AA.gl "$want" && echo "gigalocker: AA.gl -> $want";; esac
fi
true'''
def listing(p):
    """What is under a folder of the phone, without the things two copies differ in."""
    o = []
    for l in ssh('cd %s && ls -lnR .' % p, 1800).splitlines():
        if l.startswith('total '): continue
        l = re.sub(r' +', ' ', re.sub(r'^l[rwx-]{9}', 'l', l)); l = re.sub(r'^([^d ][^ ]*) \d+ (\d+ \d+ \d+ )', r'\1 \2', l); o.append(re.sub(r'^([^ ]+ [0-9 ]+) [A-Z][a-z]{2} \d+ [0-9:]+ ', r'\1 ', l))
    return o
def start_ramdisk(img):
    phone.up(img); say('sending the SSH ramdisk'); log = M.run + '/ramdisk.log'; end = time.time() + 1800
    p = phone.start([M.cli, 'restore', '-l', M.lib, M.name, '--ecid', M.ecid(), '--boot-ramdisk', '-v'], 'ramdisk.log', VPHONE_RESTORE_BOOT_ARGS_EXTRA='serial=3')
    while time.time() < end:
        time.sleep(5); phone.alive()
        if 'uid=0' in ssh('id', 60, check=False): say('the SSH ramdisk answers'); return
        if p.poll() is not None and re.search(b'Unable to (send|upload)', read(log)): line(tail(log)); raise Again('sending the helper system to the phone failed')
        if phone.silent(): raise Again('the helper system did not answer on USB')
    line(tail(M.run + '/serial.log')); raise Again('the helper system did not answer in 30 minutes')
def set_up(done):
    """iOS's system images into the phone and the changes that make it usable, from a helper system (the SSH ramdisk)."""
    py('tools/nvram-autoboot.py', M.vm + '/nvram.bin', '--auto-boot', 'false'); full_mode(); ssh_mode(); progress('Laying the system images on a virtual disk.'); img, start, size = system_images()
    for i in range(1, 5):
        try: start_ramdisk(img); break
        except Again as e:
            if i == 4: raise Failed(str(e))
            why = str(e); progress('%s; starting it again (%d of 3).' % (why[0].upper() + why[1:], i))
    o = re.findall(r'iosdisk:(disk\d)', ssh('for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/disk${d}s2 ] && [ "$(/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/disk${d}s1 2>/dev/null)" = System ] && echo "iosdisk:disk$d"; done; true'))
    if len(o) != 1: raise Failed('the helper system does not see the disk with iOS on it')
    ssh(GIGALOCKER.replace('DISK', o[0])); line(ssh('sed s/disk1s/%ss/g /usr/bin/mount_filesystems | /bin/bash; /sbin/mount' % o[0], 1800)); progress("Copying iOS's system files inside the phone.")
    ssh(read(H + '/tools/cryptex-disk.sh').decode().replace('\r', '').split("COPY='", 1)[1].split("'\n", 1)[0], 3600)
    for a, b in (('/mnt8', 'OS'), ('/mnt9', 'App')):
        x, y = listing(a), listing('/mnt1/System/Cryptexes/' + b)
        if len(x) < 10 or x != y: raise Failed("the phone's copy of the %s files differs" % b)
        say(b, 'copied,', len(x), 'lines agree')
    ssh('/sbin/umount /mnt8; /sbin/umount /mnt9; true', check=False); mark = 'vphone-transfer-' + secrets.token_hex(8)
    with open(img, 'r+b') as f: f.seek(start); f.write(mark.encode().ljust(4096))
    d = re.findall(r'transfer:(/dev/rdisk\ds3)', ssh('for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/rdisk${d}s3 ] && dd if=/dev/rdisk${d}s3 bs=4096 count=1 2>/dev/null | grep -q %s && echo transfer:/dev/rdisk${d}s3; done; true' % mark))
    if not d: say('no transfer disk: large changes go over USB')
    progress('Changing iOS for the emulator.'); os.makedirs(M.run + '/tmp', exist_ok=True)
    cli('cfw', 'install', '-l', M.lib, M.name, '--work-parent', M.run + '/tmp', '--keep-artifacts', log='cfw.log', VPHONE_CRYPTEX_OS_MOUNT=M.run + '/os', VPHONE_TRANSFER_DISK='%s|%d|%d|%s' % (img, start, size, d[0]) if d else '')
    launch_images(); ssh('sync; /sbin/umount /mnt2; /sbin/umount /mnt6; /sbin/umount /mnt1; sync', check=False); phone.down()
def launch_images():
    """Leaves the launch images of all system apps out of the first start; a failure here only makes that start longer."""
    import importlib.util
    s = importlib.util.spec_from_file_location('sli', H + '/tools/skip-launch-images.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
    def run(command, data=None):
        r = ssh_raw(command, data, 300)
        if r.returncode: raise RuntimeError(r.stderr.decode(errors='replace')[-400:])
        return r.stdout
    m.ssh = run; old, sys.argv = sys.argv, ['skip-launch-images.py', M.cli]; os.environ['PATH'] = M.env['PATH']
    try:
        with contextlib.redirect_stderr(sys.stdout): m.main()
    except Exception as e: say('launch images: %s; iOS will draw them at the first start (up to 5 minutes longer)' % e)
    finally: sys.argv = old
def finish(done):
    cli('cfw', 'flip-snapshot', M.vm + '/Disk.img', log='flip.log'); cli('fw', 'set-patches', '-l', M.lib, M.name, log='patches.log'); py('tools/nvram-autoboot.py', M.vm + '/nvram.bin', '--auto-boot', 'true')
    py('tools/display-scale.py', M.vm + '/nvram.bin', '0' if M.scale == 3 else str(M.scale)); d = read(M.vm + '/nvram.bin')
    if b'auto-boot=true' not in d or b'auto-boot=false' in d: raise Failed('The phone was made but would stop in recovery mode (auto-boot is off).')
    # The firmware it was made from, 13 GB, is of no use to it; its folder's name says which iOS this is.
    full_mode(); t = tree(); keep = {f: read(t + '/' + f) for f in ('BuildManifest.plist', 'Restore.plist')}; remove(t); os.makedirs(t)
    for f, b in keep.items(): write(t + '/' + f, b)
    remove(M.vm + '/FirmwareOriginals'); write(M.vm + '/.gles-mipmap-pending', b'')
def move(done):
    """Up into the folder the user chose; config.plist last, so that a half moved phone is no phone."""
    for n in sorted(os.listdir(M.vm), key=lambda n: n == 'config.plist'):
        for i in range(30):
            try: os.replace(M.vm + '/' + n, M.dest + '/' + n); break
            except OSError:
                if i == 29: raise
                time.sleep(1)
PIPE = [('firmware', firmware), ('gpu-driver', gpu_driver), ('bundle', bundle), ('prepare', prepare), ('patch', patch), ('restore', restore), ('cfw', set_up), ('finish', finish), ('move', move)]
SHARED = ('firmware', 'gpu-driver')   # these see for themselves what is there
def watch_cancel(path):
    while True:
        time.sleep(1)
        if os.path.exists(path): say('cancelled'); os._exit(3)   # the job takes the programs along
def main():
    a = argparse.ArgumentParser(); a.add_argument('--dest', required=True); a.add_argument('--files'); a.add_argument('--device', default='iPhone17,3', choices=list(IOS)); a.add_argument('--scale', type=int, default=2)
    a.add_argument('--qemu', required=True); a.add_argument('--share', required=True); a.add_argument('--smp', type=int, default=8); a.add_argument('--affinity', type=int, default=0); a.add_argument('--log')
    a.add_argument('--remove-files', action='store_true', help='delete the downloads when the phone is made'); a.add_argument('--stop-after', help='for tests: end after this part'); o = a.parse_args()
    sys.stdout.reconfigure(encoding='utf-8', errors='replace', newline='\n')
    if o.log: sys.stdout = sys.stderr = open(o.log, 'a', encoding='utf-8', errors='replace', newline='\n')
    if o.log: threading.Thread(target=watch_cancel, args=(o.log + '.cancel',), daemon=True).start()
    slash = lambda p: os.path.abspath(p).replace('\\', '/').rstrip('/')
    k32.SetThreadExecutionState(0x80000001)   # the PC does not go to sleep meanwhile; the screen may
    M.job = new_job(k32.GetCurrentProcess()); M.dest = slash(o.dest); M.files = slash(o.files) if o.files else os.path.dirname(M.dest) + '/vphone-make-files'
    M.device, M.scale, M.smp, M.affinity, M.qemu, M.share = o.device, o.scale, o.smp, o.affinity, slash(o.qemu), slash(o.share)
    M.lib = M.dest + '/.make'; M.name = 'phone'; M.vm = M.lib + '/phone'; M.run = M.lib + '/run'; M.bin = os.path.dirname(H) + '/bin'; M.cli = M.bin + '/vphone-cli.exe'; M.vssh = M.bin + '/vssh.exe'
    M.ecid = lambda: read(M.vm + '/ecid').decode().strip(); M.rpc, M.mux, M.ssh = free_port(3241), free_port(27015), free_port(2222); scale = os.environ.get('VPHONE_RESTORE_TIMEOUT_SCALE', '')
    for d in (M.run, M.files): os.makedirs(d, exist_ok=True)
    M.env = {k: v for k, v in os.environ.items() if not k.upper().startswith(('VPHONE_', 'PYTHON'))}
    M.env['PYTHONDONTWRITEBYTECODE'] = '1'
    M.env.update(PATH=M.bin.replace('/', '\\') + ';' + os.environ.get('PATH', ''), VPHONE_ROOT=M.run + '/root', VPHONE_RESOURCES=M.files + '/resources', VPHONE_RESTORE_EXE=M.bin + '/restore.exe', VPHONE_PYTHON=sys.executable, VPHONE_APFS_FILE=H + '/apfsfile.py', VPHONE_SSH=M.vssh, VPHONE_SSH_ARGS=str(M.ssh),
        VPHONE_SFTP='"%s" %d /usr/libexec/sftp-server' % (M.vssh.replace('/', '\\'), M.ssh), USBMUXD_SOCKET_ADDRESS='127.0.0.1:%d' % M.mux, VUSB_RPC_PORT=str(M.rpc), PYTHONUTF8='1',
        VPHONE_RESTORE_TIMEOUT_SCALE=scale if re.fullmatch(r'[1-9]\d?|100', scale) else '10',   # issue 58: a slow PC needs more than ten times a real device's time
        VPHONE_TARGET_PAGE_BITS='14', VPHONE_TLB_RANGE_PAGES='1', VPHONE_XPAGE_LINKS='1', VPHONE_RET_PREFETCH='2', VPHONE_LONG_TB='3', QEMU_TLB_UNSYNCED='2', VPHONE_XHCI_NONREMOVABLE='0x1fe')
    state = M.lib + '/state.json'; s = {'device': o.device, 'done': [], 'changing': False}
    with contextlib.suppress(OSError, ValueError): s = json.loads(read(state))
    if s['device'] != o.device: raise Failed('This folder holds an unfinished %s. Choose another folder, or go on with that one.' % s['device'])
    def save(): write(state + '.new', json.dumps(s).encode()); os.replace(state + '.new', state)
    # What a stop leaves half done: a part patched tree, and a disk that the helper system was changing.
    if 'patch' not in s['done']: s['done'] = [d for d in s['done'] if d != 'prepare']
    if s['changing']:
        progress('Setting iOS up stopped part way in an earlier run: installing iOS again on a blank disk.'); s['done'] = [d for d in s['done'] if d != 'restore']; s['changing'] = False
    save()
    for key, part in PIPE:
        if key in s['done'] and key not in SHARED: line('==>   • %s  (already done)' % key); continue
        t = time.time()
        if key != 'move': line('==> ▶ ' + key)   # a moment, and no part of its own in the window
        if key == 'cfw': s['changing'] = True; save()
        part(s['done'])
        if key == 'cfw': s['changing'] = False
        if key not in SHARED: s['done'].append(key)
        save(); t = time.time() - t
        if key != 'move': line('==>   %s took %d min %d s' % (key, t // 60, t % 60))
        if key == o.stop_after: return 0
    if o.remove_files:
        for n in [b + x['name'] + e for x in (CLOUDOS, *IOS.values(), ROMS, PARTS, SSHTAR) for b, e in (('', ''), ('', '.ok'), ('', '.part'), ('.lock-', ''))] + ['resources', DRIVER, '.lock-parts']:
            with contextlib.suppress(OSError): remove(M.files + '/' + n)
        with contextlib.suppress(OSError): os.rmdir(M.files)
    try: remove(M.lib)
    except OSError as e: say('the work folder stays:', e)
    return 0
if __name__ == '__main__':
    try: code = main()
    except Failed as e: line('ERROR %s' % e); code = 1
    except Exception as e: line(traceback.format_exc()); line('ERROR %s: %s' % (type(e).__name__, e)); code = 1
    finally:
        with contextlib.suppress(Exception): phone.down()
    sys.stdout.flush(); os._exit(code)
