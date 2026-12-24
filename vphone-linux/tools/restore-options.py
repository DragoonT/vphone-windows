#!/usr/bin/env python3
"""Have a restore seal the System volume the quick way.

    tools/restore-options.py RESTORE-TREE fast-mtree=1|0

At the end of a restore the ramdisk checks every file of the System volume against a list (mtree),
four minutes of one guest thread under emulation, only to learn the few time stamps that sealing
has to put back. Then apfs_sealvolume seals the volume and compares its root hash with Apple's.

restored, the ramdisk's restore program, has an option to read those time stamps from the list
itself (SealedVolumeUseFastMtree). The seal is the same, and its root hash is still compared with
Apple's: a restore whose System volume is not right still fails. restored does not take this option
from the host, but it also reads options from a file in the ramdisk,
/usr/local/share/restore/options.plist, which Apple's ramdisk does not have. This puts the file in,
through linux-apfs-rw (sudo), and renews the manifest's digest of the ramdisk. No program is changed.

(Its option not to seal at all, SealSystemVolumeDuringRestore, was tried on 2026-12-23: iBoot does
not start the installed system then and goes to recovery mode.)

Exit status 0: the ramdisk has the option as asked. 1: it could not be set, the tree is unchanged.
"""
import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile

FILE = "usr/local/share/restore/options.plist"
OPTION = "SealedVolumeUseFastMtree"
HERE = os.path.dirname(os.path.abspath(__file__))


class Unexpected(Exception):
    pass


def der(buf, off):
    tag, length = buf[off], buf[off + 1]
    off += 2
    if length & 0x80:
        n = length & 0x7F
        length = int.from_bytes(buf[off:off + n], "big")
        off += n
    return tag, off, length


def payload_range(buf):
    """Where the IM4P's payload is; a restore ramdisk's is not compressed."""
    try:
        tag, off, length = der(buf, 0)
        end = off + length
        while tag == 0x30 and off < end:
            t, at, n = der(buf, off)
            if t == 0x04 and at + n <= len(buf) and buf[at + 32:at + 36] == b"NXSB":
                return at, n
            off = at + n
    except IndexError:
        pass
    raise Unexpected("the restore ramdisk is not an IM4P with a plain APFS image")


def sudo(*args, data=None):
    how = {"input": data} if data is not None else {"stdin": subprocess.DEVNULL}
    return subprocess.run(["sudo", *args], check=True, stdout=subprocess.PIPE, **how).stdout.decode().strip()


def set_option(raw, folder, value):
    """Write the file into the raw image. False: it says so already (or by default)."""
    with open("/proc/modules") as f:
        if not any(line.startswith("apfs ") for line in f):
            sudo("insmod", os.path.join(HERE, "../.build/linux-apfs-rw/apfs.ko"))
    mount = os.path.join(folder, "mount")
    os.mkdir(mount)
    loop, mounted = sudo("losetup", "-f", "--show", raw), False
    try:
        sudo("mount", "-t", "apfs", "-o", "readwrite,vol=0", loop, mount)
        mounted = True
        target = os.path.join(mount, FILE)
        options = {}
        if os.path.exists(target):
            with open(target, "rb") as f:
                options = plistlib.load(f)
        if options.get(OPTION, False) == value:
            return False
        options[OPTION] = value
        data = plistlib.dumps(options, fmt=plistlib.FMT_XML)
        sudo("mkdir", "-p", os.path.dirname(target))
        # The module opens no existing file for writing, but creates and removes.
        sudo("rm", "-f", target)
        sudo("tee", target, data=data)
        sudo("chmod", "644", target)
        with open(target, "rb") as f:
            if f.read() != data:
                raise Unexpected("the options could not be written into the restore ramdisk")
        return True
    finally:
        if mounted:
            sudo("umount", mount)
        sudo("losetup", "-d", loop)


def main():
    tree, value = sys.argv[1], {"fast-mtree=0": False, "fast-mtree=1": True}[sys.argv[2]]
    said = "the quick way" if value else "with a check of every file"
    manifest_path = os.path.join(tree, "BuildManifest.plist")
    with open(manifest_path, "rb") as f:
        manifest = plistlib.load(f)
    entries = [i["Manifest"]["RestoreRamDisk"] for i in manifest["BuildIdentities"]
               if i["Manifest"].get("RestoreRamDisk", {}).get("Info", {}).get("Path")]
    names = {e["Info"]["Path"] for e in entries}
    if len(names) != 1:
        raise Unexpected("the manifest names %d restore ramdisks" % len(names))
    path = os.path.join(tree, names.pop())
    with open(path, "rb") as f:
        im4p = bytearray(f.read())
    at, size = payload_range(im4p)
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "ramdisk.apfs")
        with open(raw, "wb") as f:
            f.write(im4p[at:at + size])
        if not set_option(raw, tmp, value):
            print("    the System volume is sealed %s in this restore (as before)" % said)
            return
        with open(raw, "rb") as f:
            image = f.read()
    if len(image) != size or image[32:36] != b"NXSB":
        raise Unexpected("the changed ramdisk is not as expected")
    im4p[at:at + size] = image
    # idevicerestore retypes the IM4P when it sends it; the digest is of the retyped bytes.
    i = im4p.find(b"\x16\x04IM4P", 0, 32)
    if i < 0 or im4p[i + 6:i + 8] != b"\x16\x04":
        raise Unexpected("the restore ramdisk is not an IM4P")
    digest = hashlib.sha384(im4p[:i + 8] + b"rdsk" + im4p[i + 12:]).digest()
    for entry in entries:
        if "Digest" in entry:
            entry["Digest"] = digest
    # The ramdisk first, the manifest after it, each renamed into place.
    with open(path + ".new", "wb") as f:
        f.write(im4p)
    with open(manifest_path + ".new", "wb") as f:
        plistlib.dump(manifest, f, fmt=plistlib.FMT_XML)
    os.replace(path + ".new", path)
    os.replace(manifest_path + ".new", manifest_path)
    print("    the System volume is sealed %s in this restore" % said)


if __name__ == "__main__":
    try:
        main()
    except (Unexpected, OSError, subprocess.CalledProcessError) as e:
        sys.exit("    %s" % e)
