#!/usr/bin/env bash
# Builds the programs that make a phone on Windows without WSL, and lays out what app/package.ps1 packs.
# Run in an MSYS2 CLANG64 shell. Needs, besides build/build.sh's packages: libplist, libusbmuxd,
# libimobiledevice-glue, libssh2, libarchive (pacman), Swift 6.4 for Windows with its Windows SDK, and a
# python.org Python 3.13 (its files are packed, nothing is built from it).
#   SOURCES  what is in the release's vphone-maker-<version>-source.tar.gz (default: _work/maker-src)
#   OUT      default: _work/out/maker
#   PYTHON   default: %LOCALAPPDATA%/Programs/Python/Python313
#   SKIP_SWIFT=1 keeps the vphone-cli.exe that is in OUT
set -euo pipefail
cd "$(dirname "$0")/.."; repo=$PWD
SOURCES=$(realpath "${SOURCES:-_work/maker-src}"); OUT=${OUT:-$repo/_work/out/maker}
local_=$(cygpath -u "$LOCALAPPDATA"); PYTHON=${PYTHON:-$local_/Programs/Python/Python313}
SWIFT_RUNTIME=${SWIFT_RUNTIME:-$(ls -d "$local_"/Programs/Swift/Runtimes/*/usr/bin | sort -V | tail -1)}
rm -rf "$OUT/licenses"; mkdir -p "$OUT/bin" "$OUT/licenses"; obj=$repo/_work/maker-obj; rm -rf "$obj"; mkdir -p "$obj"
R=$repo/maker/restore; src=$SOURCES/src
cc() { local o=$1; shift; clang "$@" -o "$obj/$o" 2> "$obj/err.txt" || { grep -E 'error|undefined' "$obj/err.txt" | head -20; echo "failed: $o"; exit 1; }; }

echo "== restore.exe, vssh.exe, zbm.dll"
llvm-windres "$R/utf8.rc" -I "$R" -o "$obj/utf8.o"
I=$src/libimobiledevice-1.4.0 T=$src/libtatsu-1.0.5 C=$src/MobileRestoreCore V=$src/MobileRecoveryCore Z=$src/lzfse-lzfse-1.0/src
CF="-O2 -w -DHAVE_CONFIG_H -D_GNU_SOURCE -DLIBIMOBILEDEVICE_STATIC -DLIBTATSU_STATIC -I$R/cfg -I$I/include -I$I -I$T/include"
for f in "$I"/src/*.c "$I"/common/*.c; do cc "i_$(basename "$(dirname "$f")")_$(basename "$f" .c).o" $CF -c "$f"; done
for f in "$T"/src/*.c; do cc "t_$(basename "$f" .c).o" $CF -c "$f"; done
# libirecovery with its libusb code, not its Windows driver code: maker/restore/fakeusb.c is the libusb.
sed 's/_WIN32/NO_WINDRV/g; s/\bWIN32\b/NO_WINDRV/g' "$V/libirecovery.c" > "$obj/libirecovery_w.c"
cc irecv.o -O2 -w -DHAVE_CONFIG_H -DIRECV_STATIC -I"$V" -I"$V/Include" -I/clang64/include/libusb-1.0 -c "$obj/libirecovery_w.c"
RF="-O2 -w -D_FILE_OFFSET_BITS=64 -I$R/compat -include $R/compat/compat.h -I$Z -DHAVE_CONFIG_H -DIDEVICERESTORE_NOMAIN -DIRECV_STATIC -DLIBIMOBILEDEVICE_STATIC -DLIBTATSU_STATIC -I$C -I$C/Include -I$C/Bridge -I$C/Core -I$C/Recovery -I$C/Transfer -I$C/Firmware -I$C/Firmware/Containers -I$C/Firmware/Images -I$V/Include -I$src/VLCompression/include -I$src/CommonCrypto/include -I$I/include -I$T/include"
sed 's/\bstdout = fake_stdout;/;/; s/\bstdout = saved_stdout;/;/' "$C/Bridge/vphone_restore_bridge.c" > "$obj/bridge_w.c"
for f in "$Z"/*.c "$R/compat.c" "$R/main.c" "$obj/bridge_w.c" $(find "$C" -name '*.c') "$src/VLCompression/compression.c"; do
  case $f in */lzfse_main.c|*/deviceinterfaced.c|*/vphone_restore_bridge.c) continue ;; esac
  cc "r_$(basename "$f" .c).o" $RF -c "$f"
done
grep -E '^(int|void) ' "$C/Core/deviceinterfaced.h" | sed 's/^int \(.*\);/int \1 { return 0; }/; s/^void \(.*\);/void \1 { }/' > "$obj/dif.c"; cc dif.o -c "$obj/dif.c"
cc fakeusb.o -O2 -w -c "$R/fakeusb.c"
cc restore.exe -s "$obj"/*.o -limobiledevice-glue-1.0 -lplist-2.0 -lusbmuxd-2.0 -lcurl -lssl -lcrypto -lz -llzma -lws2_32 -liphlpapi -lole32 -lshell32 -lpthread
cc vssh.exe -O2 -s "$R/vssh.c" "$obj/utf8.o" -lssh2 -lws2_32
cc zbm.dll -O2 -s -w -shared -I"$R/compat" -I"$src" "$R/zbm.c" "$src/libzbitmap.c"
cp "$obj/restore.exe" "$obj/vssh.exe" "$obj/zbm.dll" "$OUT/bin/"

if [ "${SKIP_SWIFT:-0}" != 1 ]; then
  echo "== vphone-cli.exe (Swift)"
  python "$repo/maker/cli/port.py" "$(cygpath -m "$SOURCES")" "$(cygpath -m /)"
  # Swift needs the environment of a new Windows shell, not MSYS2's.
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$repo/maker/cli/build.ps1")" "$(cygpath -w "$SOURCES/swift")" > "$obj/swift.log" 2>&1 || true
  sed 's/\x1b\[[0-9;]*m//g' "$obj/swift.log" | grep -E 'error|undefined|Build c' | sort -u | cut -c1-220 | head -20 || true
  grep -q 'Build complete' "$obj/swift.log" || { echo "Swift's build failed: $obj/swift.log"; exit 1; }
  llvm-strip -o "$OUT/bin/vphone-cli.exe" "$SOURCES/swift/.build/release/vphone-cli.exe"
  mt=$(ls "/c/Program Files (x86)/Windows Kits/10/bin/"*/x64/mt.exe | sort -V | tail -1)
  MSYS2_ARG_CONV_EXCL='*' "$mt" -nologo -manifest "$(cygpath -w "$R/utf8.manifest")" "-outputresource:$(cygpath -w "$OUT/bin/vphone-cli.exe");1"
fi
echo "== the Swift runtime it uses"
left=("$OUT/bin/vphone-cli.exe")
while [ ${#left[@]} -gt 0 ]; do
  f=${left[0]}; left=("${left[@]:1}")
  for d in $(llvm-objdump -p "$f" | sed -n 's/^ *DLL Name: *//p' | tr -d '\r'); do
    if [ -f "$SWIFT_RUNTIME/$d" ] && [ ! -f "$OUT/bin/$d" ]; then cp "$SWIFT_RUNTIME/$d" "$OUT/bin/"; left+=("$OUT/bin/$d"); fi
  done
done

echo "== Python"
rm -rf "$OUT/python"; mkdir -p "$OUT/python"
cp "$PYTHON"/{python.exe,python313.dll,python3.dll,vcruntime140.dll,vcruntime140_1.dll} "$OUT/python/"
for f in _asyncio _bz2 _ctypes _hashlib _lzma _overlapped _queue _socket _ssl _uuid _wmi pyexpat select unicodedata; do cp "$PYTHON/DLLs/$f.pyd" "$OUT/python/"; done
cp "$PYTHON"/DLLs/{libcrypto-3,libffi-8,libssl-3}.dll "$OUT/python/"
# Its library as compiled code in one file, without what a program like this never loads.
"$PYTHON/python.exe" - "$(cygpath -m "$PYTHON/Lib")" "$(cygpath -m "$OUT/python/python313.zip")" <<'PY'
import os, py_compile, sys, tempfile, zipfile
lib, out = sys.argv[1:]; skip = {'test', 'idlelib', 'tkinter', 'turtledemo', 'ensurepip', 'site-packages', '__pycache__', 'pydoc_data', 'lib2to3', 'unittest', 'venv', 'sqlite3', 'curses', 'dbm', 'wsgiref', 'xmlrpc', '_pyrepl', 'multiprocessing'}
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z, tempfile.TemporaryDirectory() as t:
    for d, ds, fs in os.walk(lib):
        ds[:] = sorted(x for x in ds if x not in skip)
        for f in sorted(fs):
            if f.endswith('.py'):
                p = os.path.join(d, f); r = os.path.relpath(p, lib).replace('\\', '/'); c = os.path.join(t, 'c'); py_compile.compile(p, c, r, doraise=True, optimize=0, invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH); z.write(c, r + 'c')
PY
printf 'python313.zip\n.\n' > "$OUT/python/python313._pth"
cp "$PYTHON/LICENSE.txt" "$OUT/licenses/Python-LICENSE.txt"

echo "== scripts"
rm -rf "$OUT/tools" "$OUT/setup"; mkdir -p "$OUT/tools" "$OUT/setup/lib" "$OUT/setup/data"
cp maker/{vphone_make,usbhost,apfs,apfsw,apfsfile}.py "$OUT/"
cp vphone-linux/tools/{vusb-usbip,nvram-autoboot,ssh-ramdisk-trustcache,display-scale,skip-launch-images}.py vphone-linux/tools/cryptex-disk.sh "$OUT/tools/"
cp vphone-linux/setup/lib/make-bundle.py "$OUT/setup/lib/"; cp vphone-linux/setup/data/compatibility.json "$OUT/setup/data/"
echo "== licences"
cp vphone-linux/LICENSE "$OUT/licenses/vphone-linux-LICENSE.txt"
for n in libimobiledevice-1.4.0 libtatsu-1.0.5 lzfse-lzfse-1.0; do for f in COPYING COPYING.LESSER LICENSE; do [ ! -f "$src/$n/$f" ] || cp "$src/$n/$f" "$OUT/licenses/$n-$f.txt"; done; done
for d in "$SOURCES"/swift/.build/checkouts/*/ "$SOURCES"/pkgs/*/; do for f in "$d"LICENSE*; do [ ! -f "$f" ] || cp "$f" "$OUT/licenses/$(basename "$d")-$(basename "$f" .txt).txt"; done; done
cp maker/LICENSES.md "$OUT/licenses/README.md"
du -sh "$OUT" "$OUT"/*
