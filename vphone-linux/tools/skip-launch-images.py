#!/usr/bin/env python3
"""Keep the first boot from drawing every system app's launch image.

    tools/skip-launch-images.py VPHONE-CLI     # SSH ramdisk up, System mounted at /mnt1

On the first boot SpringBoard.migrator asks for the launch images of all system apps and waits for
them for up to 300 seconds; under emulation it uses up the whole wait, most of it with idle CPUs.
iOS then goes on without the rest. The images are a cache: iOS makes a missing one when it is
needed. iOS itself leaves this out on a device in "rapid return to service", through one method,
-shouldRecreateSystemAppLaunchImages. This makes that method answer NO, signs the file again (ad
hoc, as `cfw install` signs what it patches) and keeps the original beside it as SpringBoard.bak.
All other migration, the installing of the system apps included, stays as it is.

Exit status 0: done, or done before. 3: this iOS's file is not the one expected, nothing changed.
"""
import hashlib, os, struct, subprocess, sys, tempfile

PATH = "/mnt1/System/Library/DataClassMigrators/SpringBoard.migrator/SpringBoard"
METHOD = b"shouldRecreateSystemAppLaunchImages"
PROLOGUE = (0xD503237F, 0xDAC1A7FE)   # pacibsp; pacibsppc, as on the iPhone Duo's processor
PATCH = struct.pack("<II", 0x52800000, 0xD65F03C0)  # mov w0, #0; ret
HERE = os.path.dirname(os.path.abspath(__file__))


def ssh(command, data=None):
    r = subprocess.run([os.path.join(HERE, "ssh-ramdisk.sh"), command], input=data, timeout=300,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       **({} if data is not None else {"stdin": subprocess.DEVNULL}))
    if r.returncode:
        raise RuntimeError("%s: %s" % (command, r.stderr.decode(errors="replace")[-400:]))
    return r.stdout


def method_offset(d):
    """File offset of the method, from the relative method lists of a thin arm64 Mach-O."""
    if d[:4] != b"\xcf\xfa\xed\xfe":
        return None
    count, = struct.unpack_from("<I", d, 16)
    at, sections = 32, {}
    for _ in range(count):
        cmd, size = struct.unpack_from("<II", d, at)
        if cmd == 0x19:  # LC_SEGMENT_64
            n, = struct.unpack_from("<I", d, at + 64)
            segment, _, off, in_file = struct.unpack_from("<4Q", d, at + 24)
            if in_file and segment != off:   # the search relies on file offset = address
                return None
            for i in range(n):
                name, _, addr, length = struct.unpack_from("<16s16sQQ", d, at + 72 + 80 * i)
                sections[name.rstrip(b"\0")] = (addr, length)
        at += size
    if b"__objc_methlist" not in sections or b"__text" not in sections:
        return None
    text, text_len = sections[b"__text"]
    at, length = sections[b"__objc_methlist"]
    end, found = at + length, []
    while at + 8 <= end:
        kind, n = struct.unpack_from("<II", d, at)
        if not kind & 0x80000000 or kind & 0xFFFC != 12 or at + 8 + 12 * n > end:
            at += 8
            continue
        for i in range(n):
            entry = at + 8 + 12 * i
            sel, _, imp = struct.unpack_from("<iii", d, entry)
            if not 0 <= entry + sel <= len(d) - 8:
                continue
            name = struct.unpack_from("<I", d, entry + sel)[0]   # chained pointer: low 32 bits
            if d[name:name + len(METHOD) + 1] == METHOD + b"\0":
                found.append(entry + 8 + imp)
        at = (at + 8 + 12 * n + 7) & ~7
    if len(found) != 1 or not text <= found[0] < text + text_len or found[0] % 4:
        return None
    return found[0]


def main():
    vc = os.path.abspath(sys.argv[1])
    data = ssh("cat " + PATH)
    at = method_offset(data)
    if at is None:
        print("    SpringBoard.migrator is not the file expected; left as it is", file=sys.stderr)
        return 3
    if data[at:at + 8] == PATCH:
        print("    launch images: already left out of the first boot")
        return 0
    if struct.unpack_from("<I", data, at)[0] not in PROLOGUE:
        print("    SpringBoard.migrator's method does not begin as expected; left as it is", file=sys.stderr)
        return 3
    with tempfile.TemporaryDirectory() as tmp:
        f = os.path.join(tmp, "SpringBoard")
        with open(f, "wb") as out:
            out.write(data[:at] + PATCH + data[at + 8:])
        subprocess.run([vc, "sign", f, "--identifier", "com.apple.sbmigrator", "--merge", "--apple-adhoc"],
                       check=True, stdin=subprocess.DEVNULL)
        with open(f, "rb") as signed:
            new = signed.read()
    if new[at:at + 8] != PATCH:
        raise RuntimeError("signing changed the patched code")
    # A new file with the owner and mode of the old, renamed into place: the System volume hard-links
    # identical files, and the ramdisk has no chown.
    ssh("cp -p %s %s.new && cat > %s.new" % (PATH, PATH, PATH), new)
    if hashlib.sha256(ssh("cat %s.new" % PATH)).digest() != hashlib.sha256(new).digest():
        ssh("rm -f %s.new" % PATH)
        raise RuntimeError("the file did not arrive whole")
    ssh("set -e; p=%s; [ -e $p.bak ] || cp -p $p $p.bak; mv -f $p.new $p; sync" % PATH)
    print("    launch images: left out of the first boot (method at 0x%x)" % at)
    return 0


if __name__ == "__main__":
    sys.exit(main())
