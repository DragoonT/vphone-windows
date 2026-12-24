#!/bin/bash
# Bring iOS's two system images (the OS and App cryptexes, about 7 GB) into a phone being made over a
# virtual disk instead of the emulated USB cable. create-vm.sh's cfw step uses it.
#
#   tools/cryptex-disk.sh build <vphone-cli> <restore-tree> <work-dir>
#     Decrypts the OS image and writes <work-dir>/cryptex.img, a disk with one partition for each
#     image and an empty one for `transfer`. Start the SSH ramdisk with EXTRA_DISK=<work-dir>/cryptex.img (tools/dfu-up.sh).
#   tools/cryptex-disk.sh ios-disk
#     Prints the guest's name of the disk iOS is on: with one more disk it is not always disk1.
#   tools/cryptex-disk.sh copy
#     In the guest, with System mounted at /mnt1: copies both images to /mnt1/System/Cryptexes and
#     compares the listings of the copies with those of the images. On any failure the copies are
#     removed, so that `cfw install` copies the images itself, as it does without this tool.
#   tools/cryptex-disk.sh mount <work-dir>  |  umount <work-dir>
#     Mounts the OS image read-only at <work-dir>/os on this host (root, linux-apfs-rw), for
#     `cfw install` to read the dyld cache from (VPHONE_CRYPTEX_OS_MOUNT).
#   tools/cryptex-disk.sh transfer <work-dir>
#     Prints "<image>|<offset>|<size>|<guest raw device>" of the empty partition, for `cfw install`
#     to send large changed files through (VPHONE_TRANSFER_DISK).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ssh_() { "$here/ssh-ramdisk.sh" "$@"; }
APFS_TYPE=7C3457EF-0000-11AA-AA11-00306543ECAC
RAW_TYPE=0FC63DAF-8483-4772-8E79-3D69D8477DE4
TRANSFER_MIB=8192   # sparse: only what is sent takes space
MIB=1048576

build() {
  local vc=$1 tree=$2 work=$3 os app a b
  [ -s "$tree/iPhone-BuildManifest.plist" ] || { echo "no iPhone-BuildManifest.plist in $tree" >&2; return 1; }
  read -r os app < <(python3 - "$tree/iPhone-BuildManifest.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    identities = plistlib.load(f)["BuildIdentities"]
paths = {tuple(i["Manifest"].get(k, {}).get("Info", {}).get("Path", "") for k in ("Cryptex1,SystemOS", "Cryptex1,AppOS"))
         for i in identities}
paths = {p for p in paths if any(p)}   # some identities (recovery) have no cryptexes
if len(paths) != 1 or not all(next(iter(paths))) or any(c.isspace() for p in next(iter(paths)) for c in p):
    sys.exit("the manifest does not name one pair of cryptex images")
print(*next(iter(paths)))
PY
) || return 1
  if [ -z "$os" ] || [ -z "$app" ]; then return 1; fi
  mkdir -p "$work"
  rm -f "$work/os.dmg" "$work/cryptex.img"
  if [ "$(head -c 4 "$tree/$os")" = AEA1 ]; then
    "$vc" fw aea-decrypt -i "$tree/$os" -o "$work/os.dmg" || return 1
  else
    cp "$tree/$os" "$work/os.dmg" || return 1
  fi
  local f
  for f in "$work/os.dmg" "$tree/$app"; do   # raw APFS containers
    [ "$(tail -c +33 "$f" | head -c 4)" = NXSB ] || { echo "$f is not an APFS image" >&2; return 1; }
  done
  a=$(( ($(stat -c %s "$work/os.dmg") + MIB - 1) / MIB ))
  b=$(( ($(stat -c %s "$tree/$app") + MIB - 1) / MIB ))
  truncate -s $((a + b + TRANSFER_MIB + 3))M "$work/cryptex.img" || return 1
  printf 'label: gpt\nstart=%s, size=%s, type=%s\nstart=%s, size=%s, type=%s\nstart=%s, size=%s, type=%s\n' \
    2048 $((a * 2048)) $APFS_TYPE $(((a + 1) * 2048)) $((b * 2048)) $APFS_TYPE \
    $(((a + b + 1) * 2048)) $((TRANSFER_MIB * 2048)) $RAW_TYPE |
    sfdisk -q "$work/cryptex.img" || return 1
  dd if="$work/os.dmg" of="$work/cryptex.img" bs=1M seek=1 conv=notrunc,sparse status=none || return 1
  dd if="$tree/$app" of="$work/cryptex.img" bs=1M seek=$((a + 1)) conv=notrunc,sparse status=none || return 1
  rm -f "$work/os.dmg"
  echo "=== $work/cryptex.img: $os and $app"
}

# The single quotes below are the point: the scripts run in the guest, whose ramdisk has few tools.
# shellcheck disable=SC2016
ios_disk() {
  local out
  out=$(ssh_ 'for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/disk${d}s2 ] && [ "$(/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/disk${d}s1 2>/dev/null)" = System ] && echo "iosdisk:disk$d"; done; true' 2>/dev/null) || return 1
  out=$(sed -n 's/^iosdisk:\(disk[0-9]\)$/\1/p' <<< "$out")
  [[ $out =~ ^disk[0-9]$ ]] || return 1
  echo "$out"
}

# shellcheck disable=SC2016
COPY='u=/System/Library/Filesystems/apfs.fs/apfs.util; os=; app=
for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/disk${d}s1 ] || continue
  case $($u -p /dev/disk${d}s1 2>/dev/null) in *SystemCryptex) os=$os/dev/disk${d}s1;; *AppCryptex) app=$app/dev/disk${d}s1;; esac
done
[ -b "$os" ] && [ -b "$app" ] || { echo "cryptex volumes not found: $os $app"; exit 1; }
[ -d /mnt1/System/Library ] || { echo "System is not mounted at /mnt1"; exit 1; }
/sbin/mount_apfs -o ro "$os" /mnt8 && /sbin/mount_apfs -o ro "$app" /mnt9 || exit 1
c=/mnt1/System/Cryptexes; mkdir -p $c && rm -rf $c/OS $c/App &&
cp -Rp /mnt9 $c/App && cp -Rp /mnt8 $c/OS && sync'
# Everything but the dates, the totals, the mode of links and how many hard links a file has (the
# images hard-link identical files; a copy, this one or sshfs, does not).
listing() {
  ssh_ "cd $1 && ls -lnR ." 2>/dev/null | sed -E '/^total /d; s/^l[rwx-]{9}/l/; s/ +/ /g;
    s/^([^d ][^ ]*) [0-9]+ ([0-9]+ [0-9]+ [0-9]+ )/\1 \2/;
    s/^([^ ]+ [0-9 ]+) [A-Z][a-z]{2} [0-9]+ [0-9:]+ /\1 /'
}
copy() {
  local ok=1 pair a b
  if ssh_ "$COPY" 2> >(grep -vE '^\*\* |^Warning: Perm' >&2); then
    for pair in /mnt8:OS /mnt9:App; do
      a=$(listing "${pair%%:*}") && b=$(listing "/mnt1/System/Cryptexes/${pair##*:}") || { ok=0; break; }
      if [ "$(wc -l <<< "$a")" -lt 10 ] || [ "$a" != "$b" ]; then
        echo "the copy of the ${pair##*:} image differs from the image" >&2
        diff <(echo "$a") <(echo "$b") | head -10 >&2 || true
        ok=0; break
      fi
      echo "=== ${pair##*:} image copied inside the phone: $(grep -c '^-' <<< "$b") files, $(awk '/^-/ {s += $4} END {printf "%d", s / 1048576}' <<< "$b") MB"
    done
  else
    ok=0
  fi
  ssh_ '/sbin/umount /mnt8; /sbin/umount /mnt9; true' >/dev/null 2>&1 || true
  [ "$ok" = 1 ] && return 0
  ssh_ 'rm -rf /mnt1/System/Cryptexes/OS /mnt1/System/Cryptexes/App' >/dev/null 2>&1 || true
  return 1
}

# The guest numbers its disks anew at each start: a mark written into the partition finds it.
transfer() {
  local image=$1/cryptex.img start mark device
  start=$(sfdisk -l -o start "$image" | grep -E '^ *[0-9]+ *$' | tail -1 | tr -d ' ')
  [ $((start % 2048)) = 0 ] && [ "$start" -gt 2048 ] || return 1
  mark=vphone-transfer-$(od -An -N8 -tx8 /dev/urandom | tr -d ' ')
  printf '%-4096s' "$mark" | dd of="$image" bs=4096 seek=$((start / 8)) conv=notrunc status=none || return 1
  device=$(ssh_ "for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/rdisk\${d}s3 ] && dd if=/dev/rdisk\${d}s3 bs=4096 count=1 2>/dev/null | grep -q $mark && echo transfer:/dev/rdisk\${d}s3; done; true" 2>/dev/null) || return 1
  device=$(sed -n 's/^transfer:\(.*\)$/\1/p' <<< "$device")
  [[ $device =~ ^/dev/rdisk[0-9]s3$ ]] || return 1
  echo "$image|$((start * 512))|$((TRANSFER_MIB * MIB))|$device"
}

case ${1:-} in
  build)    [ $# = 4 ] || exit 2; build "$2" "$3" "$4" ;;
  ios-disk) ios_disk ;;
  copy)     copy ;;
  transfer) [ $# = 2 ] || exit 2; transfer "$2" ;;
  mount)
    [ $# = 2 ] || exit 2
    grep -q '^apfs ' /proc/modules || sudo insmod "$here/../.build/linux-apfs-rw/apfs.ko"
    mkdir -p "$2/os"
    size=$(sfdisk -l -o size --bytes "$2/cryptex.img" | grep -E '^ *[0-9]+ *$' | head -1 | tr -d ' ')
    sudo mount -t apfs -o "ro,loop,offset=$MIB,sizelimit=$size" "$2/cryptex.img" "$2/os" ;;
  umount)
    [ $# = 2 ] || exit 2
    if mountpoint -q "$2/os"; then sudo umount "$2/os"; fi ;;
  *) sed -n '2,20p' "$0" >&2; exit 2 ;;
esac
