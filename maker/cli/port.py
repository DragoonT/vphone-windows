"""port.py SOURCES MSYS2: turn vphone-linux's Swift package (SOURCES/swift.orig) into one that builds on Windows
(SOURCES/swift). maker/build.sh runs it; maker/README.md says what is in SOURCES."""
import os, re, shutil, sys
H = os.path.dirname(os.path.abspath(__file__)); S = sys.argv[1].replace('\\', '/'); O, W = S + '/swift.orig', S + '/swift'; M = sys.argv[2].replace('\\', '/') + '/clang64'
def rd(p): return open(p, encoding='utf-8').read()
def wr(p, s):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    if not os.path.exists(p) or rd(p) != s: open(p, 'w', encoding='utf-8', newline='\n').write(s)
TYPES = 'stat|statfs|dev_t|ino_t|off_t|mode_t|uid_t|gid_t|pid_t|dirent'
FUNCS = 'open|openat|close|read|write|lseek|dup|isatty|access|chmod|mkdir|rmdir|unlink|rename|fstat|lstat|getpid|umask|link|realpath'
CONST = 'O_RDONLY|O_WRONLY|O_RDWR|O_APPEND|O_CREAT|O_TRUNC|O_EXCL|S_IFMT|S_IFDIR|S_IFREG|S_IFLNK|S_IFSOCK'
STR = r'("""[\s\S]*?"""|"(?:[^"\\\n]|\\.)*"|//[^\n]*)'
def qualify(s):
    """These names exist in the Windows C runtime too, with other meanings: ours begin with w_."""
    s = re.sub(r'\bVLDarwin\.(?=(?:%s|%s|%s)\b)' % (TYPES, FUNCS, CONST), 'w_', s)
    own = set(re.findall(r'\b(%s): (?:@escaping )?\(' % FUNCS, s)) | set(re.findall(r'(?:\bfunc |\blet |\bvar )(%s)\b' % FUNCS, s)); funcs = '|'.join(f for f in FUNCS.split('|') if f not in own) or 'nothing'
    t = re.compile(STR + r'|(?<=case )(?:S_IF\w+)|(?<![.\w`])(?<!func )(?<!case )(?<!let )(?<!var )(?<!typealias )(?:(?:%s)\b(?!\s*:)|(?:%s)\(|(?:%s)\b)' % (TYPES, funcs, CONST))
    return t.sub(lambda m: m[0] if m[1] else 'w_' + m[0], s)
EXCLUDE = set(rd(H + '/exclude.txt').split()) if os.path.exists(H + '/exclude.txt') else set()
edits, subs, pre = {}, {}, {}
if os.path.exists(H + '/edits.py'): exec(rd(H + '/edits.py'))       # edits: file name -> [(old, new), ...]
used = set()
for m in ('VPhonePatchKit', 'FirmwarePatcher', 'VPhoneSign', 'VPhoneCoreKit', 'VPhoneArchiveKit', 'VPhoneRestore', 'VPhoneCommand'):
    keep = set()
    for d, _, fs in os.walk(O + '/Sources/' + m):
        for f in fs:
            p = d.replace('\\', '/') + '/' + f; rel = p[len(O) + 1:]
            if f in EXCLUDE: continue
            keep.add(rel); s = rd(p)
            if os.path.exists(H + '/win/' + f): wr(W + '/' + rel, rd(H + '/win/' + f)); continue
            if f.endswith('.swift'):
                s = re.sub(r'(?<![.\w])stat\((?=[^)])', 'vl_stat(', s); s = re.sub(r'(?<![.\w])statfs\((?=[^)])', 'vl_statfs(', s)
                s = re.sub(r'\bimport Glibc\b', 'import VLDarwin', s); s = re.sub(r'\bGlibc\.', 'VLDarwin.', s); s = s.replace('#if os(Linux)', '#if os(Linux) || os(Windows)')
                s = re.sub(r'^import CoreFoundation$', '', s, flags=re.M); s = s.replace('CoreFoundation.CF', 'CF')
            for a, b in pre.get(f, []):
                if a not in s: sys.exit('pre-edit did not apply: %s: %r' % (f, a[:80]))
                s = s.replace(a, b); used.add(f)
            if f.endswith('.swift'): s = qualify(s)
            for a, b in edits.get(f, []):
                if s.count(a) < 1: sys.exit('edit did not apply: %s: %r' % (f, a[:80]))
                s = s.replace(a, b); used.add(f)
            for a, b in subs.get(f, []):
                s, n = re.subn(a, b, s, flags=re.M); used.add(f)
                if not n: sys.exit('substitution did not apply: %s: %s' % (f, a))
            wr(W + '/' + rel, s)
    for d, _, fs in os.walk(W + '/Sources/' + m):
        for f in fs:
            p = d.replace('\\', '/') + '/' + f
            if p[len(W) + 1:] not in keep: os.remove(p)
for f in (set(edits) | set(subs) | set(pre)) - used: print('edit for a file that is not there:', f)
for s in ('VLCryptoKit', 'AppleArchive', 'VLCompression', 'VLCoreGraphics', 'VLMachO', 'VLCoreServices', 'VLos', 'VLUniformTypeIdentifiers', 'VLzlib', 'libarchive', 'ArchiveKit', 'Img4OpenSSL', 'System'):
    shutil.copytree(O + '/Shims/' + s, W + '/Shims/' + s, dirs_exist_ok=True)
shutil.copytree(O + '/Vendor', W + '/Vendor', dirs_exist_ok=True)
p = W + '/Shims/System/System.swift'; wr(p, rd(p).replace('import Glibc', 'import ucrt'))
for d, _, fs in os.walk(W + '/Vendor'):
    for f in fs:
        if f.endswith('.swift'): p = d + '/' + f; wr(p, qualify(re.sub(r'\bimport Glibc\b', 'import VLDarwin', rd(p))))
# headers and import libraries of the C libraries, from MSYS2; not its C runtime's headers
inc, lib = W + '/clibs/include', W + '/clibs/lib'; os.makedirs(inc, exist_ok=True); os.makedirs(lib, exist_ok=True)
for h in ('zlib.h', 'zconf.h', 'lzma.h'): shutil.copy(M + '/include/' + h, inc)
for h in ('lzma', 'openssl'): shutil.copytree(M + '/include/' + h, inc + '/' + h, dirs_exist_ok=True)
p = inc + '/zconf.h'; wr(p, rd(p).replace('#    include <unistd.h>', '//'))
for l in ('z', 'lzma', 'archive', 'crypto'): shutil.copy(M + '/lib/lib' + l + '.dll.a', lib + '/' + l + '.lib')
z = S + '/src/lzfse-lzfse-1.0/src'; os.makedirs(W + '/Shims/lzfse/include', exist_ok=True)
for f in os.listdir(z):
    if f.endswith('.c') and f != 'lzfse_main.c' or f.endswith('.h'): shutil.copy(z + '/' + f, W + '/Shims/lzfse/' + ('include/' if f == 'lzfse.h' else ''))
for f in ('zlib.h', 'zconf.h'): shutil.copy(inc + '/' + f, W + '/Shims/VLzlib/')
wr(W + '/Shims/VLzlib/shim.h', '#include "zlib.h"\n')
for d, _, fs in os.walk(H + '/Shims'):   # the ones written for Windows
    for f in fs: p = d.replace('\\', '/') + '/' + f; wr(W + p[len(H):], rd(p))
wr(W + '/Package.swift', rd(H + '/Package.win.swift'))
