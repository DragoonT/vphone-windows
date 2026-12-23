#!/bin/bash
# Get the paravirtual GPU driver for `fw prepare --gpu-driver-bundle` from the cloudOS IPSW.
#
#   tools/gpu-driver-from-cloudos.sh <cloudOS.ipsw> <out-dir>
#     -> <out-dir>/AppleParavirtGPUMetalIOGPUFamily.bundle
#
# The driver ships in the IPSW's AEA-encrypted system image. Apple's key server no longer hands out
# the key for the cloudOS build vphone-cli pairs with (26.4 23E5207q), but the image names its own
# key, in the encryption_key field of its header: the image is decrypted and 7-Zip reads the driver
# from it (no VM, no root; seconds, and about 2.5 GB free).
#
# Where that does not work (no such field, or a 7-Zip that cannot open the image), or with
# GPU_DRIVER_RESTORE=1, the driver is taken as vphone-cli does on a Mac: the stock cloudOS is
# restored into a temporary bundle (tools/new-vm.sh, OpenAVB/OpenSEP) over USB/IP and the driver read
# from the System volume of its Disk.img. Where 7-Zip cannot open the disk (7-Zip 26.04 on Arch),
# tools/apfs-copy-out.sh reads it read-only through linux-apfs-rw instead (root). The temporary VM is
# deleted afterwards (KEEP=1 keeps it). This way needs, as any Linux restore, the 32 KiB usbmuxd and
# the USB/IP attacher running as root (sudo tools/usbmuxd-32k.sh; sudo tools/usbip-autoattach.sh) and
# about 5 GB free, and takes about 6 to 30 minutes.
set -euo pipefail
cd "$(dirname "$0")/.."
IPSW=$(realpath "${1:?usage: gpu-driver-from-cloudos.sh <cloudOS.ipsw> <out-dir>}")
OUT=${2:?usage: gpu-driver-from-cloudos.sh <cloudOS.ipsw> <out-dir>}
VC=${VC:-$PWD/linux-create/vphone-cli}
NAME=gpu-recovery-$$
VM=vms/$NAME
RUN=runs/$NAME
BUNDLE=Volume1/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle

command -v 7z >/dev/null || { echo "7z (7-Zip) is needed" >&2; exit 1; }
[ -x "$VC" ] || { echo "build vphone-cli first (linux-create/)" >&2; exit 1; }
[ -e "$OUT/AppleParavirtGPUMetalIOGPUFamily.bundle" ] && { echo "$OUT/AppleParavirtGPUMetalIOGPUFamily.bundle exists" >&2; exit 1; }

# `fw prepare` needs all three files; a partly read bundle is not usable.
complete() {
  [ -s "$1/AppleParavirtGPUMetalIOGPUFamily" ] && [ -s "$1/Info.plist" ] &&
    [ -s "$1/_CodeSignature/CodeResources" ]
}
finish() {  # <bundle found>
  mkdir -p "$OUT"
  mv "$1" "$OUT/"
  echo "=== $OUT/AppleParavirtGPUMetalIOGPUFamily.bundle"
  sha1sum "$OUT/AppleParavirtGPUMetalIOGPUFamily.bundle/AppleParavirtGPUMetalIOGPUFamily"
}

# Print the key a .aea names in its own header, as `fw aea-decrypt --key-value` takes it.
header_key() {
  python3 - "$1" <<'PY'
import re, struct, sys
with open(sys.argv[1], "rb") as f:
    head = f.read(12)
    if len(head) != 12 or head[:4] != b"AEA1":
        sys.exit("not an AEA1 archive")
    size, = struct.unpack("<I", head[8:12])
    if size > 1 << 20:
        sys.exit("oversized AEA header")
    data = f.read(size)
at = 0
while at + 4 <= len(data):
    n, = struct.unpack("<I", data[at:at + 4])
    if n < 5 or at + n > len(data):
        break
    name, _, value = data[at + 4:at + n].partition(b"\0")
    at += n
    if name == b"encryption_key" and re.fullmatch(rb"[0-9a-fA-F]{64}", value):
        print("hex:" + value.decode())
        sys.exit(0)
sys.exit("the header names no key")
PY
}

from_image() {  # <work folder>
  local member members key found path=System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle
  # The system image is the largest one; try the others after it.
  members=$(python3 - "$IPSW" <<'PY'
import sys, zipfile
images = [i for i in zipfile.ZipFile(sys.argv[1]).infolist() if i.filename.endswith(".dmg.aea")]
print(*(i.filename for i in sorted(images, key=lambda i: -i.file_size)), sep="\n")
PY
) || return 1
  for member in $members; do
    echo "=== reading the driver from $member"
    rm -rf "$1/image.aea" "$1/image.dmg" "$1/out"
    unzip -p "$IPSW" "$member" > "$1/image.aea" || return 1
    key=$(header_key "$1/image.aea") || continue
    "$VC" fw aea-decrypt -i "$1/image.aea" -o "$1/image.dmg" --key-value "$key" || continue
    rm -f "$1/image.aea"
    7z x "$1/image.dmg" -o"$1/out" "$path" -r -y >/dev/null 2>&1 || true
    found=$1/out/$path
    if complete "$found"; then finish "$found"; return; fi
  done
  return 1
}
if [ "${GPU_DRIVER_RESTORE:-0}" != 1 ]; then
  mkdir -p "$PWD/.build"
  WORK=$(mktemp -d "$PWD/.build/gpu-image.XXXXXX")
  trap 'rm -rf "$WORK"' EXIT
  if from_image "$WORK"; then exit 0; fi
  rm -rf "$WORK"
  trap - EXIT
  echo "=== the driver could not be read from the image; restoring the stock cloudOS instead (6 to 30 minutes)"
fi

if [ "${VPHONE_CREATOR_USB_READY:-0}" = 1 ]; then
  case ${USBMUXD_SOCKET_ADDRESS:-} in
    UNIX:/*) ;;
    *) echo "VPHONE_CREATOR_USB_READY requires USBMUXD_SOCKET_ADDRESS=UNIX:/absolute/path" >&2; exit 1 ;;
  esac
  [ -S "${USBMUXD_SOCKET_ADDRESS#UNIX:}" ] || {
    echo "private usbmuxd socket missing: ${USBMUXD_SOCKET_ADDRESS#UNIX:}" >&2; exit 1;
  }
else
  pgrep -f 'usbmuxd-32k/usbmuxd' >/dev/null || { echo "start the 32 KiB usbmuxd first: sudo tools/usbmuxd-32k.sh" >&2; exit 1; }
  pgrep -f 'usbip-autoattach.sh' >/dev/null || { echo "start the USB/IP attacher first: sudo tools/usbip-autoattach.sh" >&2; exit 1; }
fi
stop_vm() {
  for p in $(pgrep -x qemu-system-aar || true); do
    tr '\0' ' ' </proc/$p/cmdline 2>/dev/null | grep -q -- "$PWD/$RUN/" && kill "$p"
  done
  for p in $(pgrep -x python3 || true); do
    tr '\0' ' ' </proc/$p/cmdline 2>/dev/null | grep -q -- "$PWD/$RUN/vusb.sock" && kill "$p"
  done
  return 0
}
created_vm=0
cleanup() {
  [ "$created_vm" = 1 ] || return 0
  stop_vm
  if [ "${KEEP:-0}" != 1 ]; then rm -rf "$VM"; fi
}
trap cleanup EXIT

echo "=== temporary VM $VM"
tools/new-vm.sh "$VM" >/dev/null
created_vm=1
# Lock the actual disk inode. The descriptor remains open across the restore's children.
exec {GPU_DISK_LOCK}<>"$VM/Disk.img"
flock -n "$GPU_DISK_LOCK" || { echo "temporary VM disk is already locked: $VM/Disk.img" >&2; exit 1; }
echo "=== unzipping $(basename "$IPSW") as its restore tree"
unzip -q "$IPSW" -d "$VM/iPhonePCC_Restore"
# The temporary VM reports iPhone99,11, which cloudOS releases after the 26.4 beta leave out of
# SupportedProductTypes; idevicerestore refuses a manifest that does not list the device.
python3 - "$VM/iPhonePCC_Restore/BuildManifest.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
m = plistlib.load(open(p, "rb"))
types = m.get("SupportedProductTypes", [])
if "iPhone99,11" not in types:
    m["SupportedProductTypes"] = types + ["iPhone99,11"]
    plistlib.dump(m, open(p, "wb"), fmt=plistlib.FMT_XML)
PY

echo "=== DFU"
tools/dfu-up.sh "$VM" "$RUN" >/dev/null
for _ in $(seq 1 60); do "$VC" recovery-probe >/dev/null 2>&1 && break; sleep 3; done
"$VC" recovery-probe || { tools/dfu-diagnose.sh "$RUN"; exit 1; }

echo "=== restoring the stock cloudOS (log: $RUN/restore.log)"
# restore-wait.sh: the tool can wait forever for the device to come back after a finished
# restore (issue #19).
VPHONE_RESTORE_TIMEOUT_SCALE=${VPHONE_RESTORE_TIMEOUT_SCALE:-10} \
  tools/restore-wait.sh "$RUN/restore.log" "$VC" restore -l vms "$NAME" -v \
  || { tail -20 "$RUN/restore.log" >&2; echo "restore failed; log: $RUN/restore.log" >&2; exit 1; }
grep -q -i 'restore finished' "$RUN/restore.log" || { echo "restore did not finish; log: $RUN/restore.log" >&2; exit 1; }
stop_vm
sleep 3

echo "=== reading the driver from the System volume"
TMP=$(mktemp -d "$PWD/.build/gpu-driver.XXXXXX")
if 7z x "$VM/Disk.img" -o"$TMP" "$BUNDLE" -r -y >/dev/null 2>&1 && complete "$TMP/$BUNDLE"; then
  FOUND=$TMP/$BUNDLE
else
  # 7-Zip 26.04 (Arch's 7zip) cannot open these containers ("Cannot open the file as [APFS]
  # archive"): read the System volume (volume 0) through linux-apfs-rw instead, as root.
  echo "    7-Zip could not read the whole driver from the disk; mounting it read-only through linux-apfs-rw (sudo)"
  rm -rf "$TMP" && mkdir -p "$TMP"
  tools/apfs-copy-out.sh "$VM/Disk.img" 0 "${BUNDLE#Volume1/}" "$TMP"
  FOUND=$TMP/$(basename "$BUNDLE")
fi
complete "$FOUND" || {
  echo "the driver read from the restored disk is incomplete; files found: $(cd "$FOUND" 2>/dev/null && find . -type f | tr '\n' ' ')" >&2
  echo "run again with KEEP=1 to keep the temporary VM, and report this output" >&2; exit 1; }
finish "$FOUND"
rm -rf "$TMP"
