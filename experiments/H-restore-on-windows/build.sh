# Builds restore.exe in the MSYS2 CLANG64 shell. src/ is described in README.md.
export PATH=/clang64/bin:$PATH; cd "$(dirname "$0")"; mkdir -p obj cfg
cat > cfg/config.h <<'C'
#define PACKAGE_NAME "libimobiledevice"
#define PACKAGE_VERSION "1.4.0"
#define PACKAGE_STRING "libimobiledevice 1.4.0"
#define PACKAGE_URL "https://libimobiledevice.org"
#define PACKAGE_BUGREPORT "x"
#define HAVE_OPENSSL 1
#define HAVE_ASPRINTF 1
#define HAVE_VASPRINTF 1
#define HAVE_STRCASECMP 1
#define HAVE_STRDUP 1
#define HAVE_GMTIME_R 1
C
I=src/libimobiledevice-1.4.0; T=src/libtatsu-1.0.5; R=src/MobileRestoreCore; V=src/MobileRecoveryCore
CF="-O1 -g -w -DHAVE_CONFIG_H -D_GNU_SOURCE -DLIBIMOBILEDEVICE_STATIC -DLIBTATSU_STATIC -Icfg -I$I/include -I$I -I$T/include"
rm -f obj/*; for f in $I/src/*.c $I/common/*.c $T/src/*.c; do o=obj/imd_$(echo $f | sed 's#^src/##;s#[/.]#_#g').o; clang $CF -c $f -o $o 2>obj/err.txt || { echo "FAIL $f"; head -8 obj/err.txt; }; done
sed 's/_WIN32/NO_WINDRV/g; s/\bWIN32\b/NO_WINDRV/g' $V/libirecovery.c > obj/libirecovery_w.c
# the string conversion and sleep helpers it takes from Windows
clang -O1 -g -w -DHAVE_CONFIG_H -DIRECV_STATIC -I$V -I$V/Include -I/clang64/include/libusb-1.0 -c obj/libirecovery_w.c -o obj/irecv.o 2>obj/err.txt || { echo FAIL irecovery; head -20 obj/err.txt; }
RF="-O1 -g -w -D_FILE_OFFSET_BITS=64 -Icompat -include compat/compat.h -Isrc/$(ls src | grep lzfse)/src -DHAVE_CONFIG_H -DIDEVICERESTORE_NOMAIN -DIRECV_STATIC -DLIBIMOBILEDEVICE_STATIC -DLIBTATSU_STATIC -I$R -I$R/Include -I$R/Bridge -I$R/Core -I$R/Recovery -I$R/Transfer -I$R/Firmware -I$R/Firmware/Containers -I$R/Firmware/Images -I$V/Include -Isrc/VLCompression/include -Isrc/CommonCrypto/include -I$I/include -I$T/include"
sed 's/\bstdout = fake_stdout;/;/; s/\bstdout = saved_stdout;/;/' $R/Bridge/vphone_restore_bridge.c > obj/bridge_w.c
for f in $(ls src/$(ls src | grep lzfse)/src/*.c | grep -v lzfse_main) compat.c obj/bridge_w.c $(find $R -name '*.c' | grep -v 'deviceinterfaced\|vphone_restore_bridge.c') src/VLCompression/compression.c; do o=obj/r_$(basename $f .c).o; clang $RF -c $f -o $o 2>obj/err.txt || { echo "FAIL $f"; grep -E "error" obj/err.txt | head -8; }; done
grep -E "^(int|void) " $R/Core/deviceinterfaced.h | sed "s/^int \(.*\);/int \1 { return 0; }/; s/^void \(.*\);/void \1 { }/" > obj/dif.c; clang -c obj/dif.c -o obj/dif.o || cat obj/dif.c
clang -O1 -g -w -c fakeusb.c -o obj/fakeusb.o || echo FAIL fakeusb; clang $RF -c main.c -o obj/main.o || echo FAIL main
clang -g -o restore.exe obj/*.o -limobiledevice-glue-1.0 -lplist-2.0 -lusbmuxd-2.0 -lcurl -lssl -lcrypto -lz -llzma -lws2_32 -liphlpapi -lole32 -lshell32 -lpthread 2>&1 | grep -E "error|undefined" | sort | uniq -c | head -40; ls -la restore.exe
