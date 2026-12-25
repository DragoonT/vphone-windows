# up.sh DIR: blank disk and QEMU in DFU, its USB socket on TCP port 4499
V=$1; W=$(cygpath -m "$V"); R=$(cd "$(dirname "$0")/../.." && pwd); Q=${QEMU:-$R/_work/out/qemu-release/qemu-system-aarch64.exe}
rm -f $V/Disk.img $V/nvram.bin $V/SEPStorage
for x in "Disk.img 68719476736" "nvram.bin 33570816" "SEPStorage 524288"; do set -- $x; fsutil file createnew "$(cygpath -w $V/$1)" 0 >/dev/null; fsutil sparse setflag "$(cygpath -w $V/$1)" >/dev/null; powershell -NoProfile -Command "\$f=[IO.File]::Open('$(cygpath -w $V/$1)','Open','ReadWrite');\$f.SetLength($2);\$f.Close()"; done
export PATH=${DLLS:-/d/msys64/clang64/bin}:$PATH VPHONE_TARGET_PAGE_BITS=14 VPHONE_TLB_RANGE_PAGES=1 VPHONE_XPAGE_LINKS=1 VPHONE_RET_PREFETCH=2 VPHONE_LONG_TB=3 QEMU_TLB_UNSYNCED=2 VPHONE_XHCI_NONREMOVABLE=0x1fe
exec "$Q" -L $R/external/qemu-vphone/pc-bios -M "vresearch101,ecid=$(tr -d ' \r\n' < $V/ecid),sep-rom=$W/OpenSEP.bin" -accel tcg,tb-size=2048 -smp 8,maxcpus=9 -m 8G -bios $W/OpenAVB.bin \
 -drive file=$W/nvram.bin,if=pflash,format=raw,offset=16384,file.locking=off -drive file=$W/Disk.img,if=pflash,format=raw,file.locking=off \
 -drive file=$W/Disk.img,if=none,id=root-pci,format=raw,file.locking=off -drive file=$W/nvram.bin,if=none,id=aux-pci,format=raw,offset=16384,file.locking=off \
 -drive file=$W/SEPStorage,if=none,id=sep-storage,format=raw,file.locking=off -serial file:$W/serial.log -monitor none -display none \
 -chardev socket,id=vusb,host=127.0.0.1,port=4499,server=on,wait=off -global vresearch-vusb.chardev=vusb > $V/qemu.log 2>&1
