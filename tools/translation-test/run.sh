#!/usr/bin/env bash
# Compare QEMU's translation options on random ARM64 code, without a phone.
#
#   bash tools/translation-test/run.sh [first seed] [last seed]
#
# Run in Git Bash or the MSYS2 CLANG64 shell after build/build.sh. Each seed is 400 random routines, run
# 24 times each with the options off and then on; registers, flags and memory must come out the same.
# Two CPUs are given, though only one runs: with one, QEMU does not use atomic instructions.
# CLANG_BIN: folder with clang and ld.lld. QEMU: the emulator.
set -eu
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
bin=${CLANG_BIN:-/clang64/bin}
export PATH="$bin:$PATH"
qemu=${QEMU:-$root/_work/out/qemu-release/qemu-system-aarch64.exe}
out=$root/_work/translation-test; mkdir -p "$out"; cd "$out"
first=${1:-1}; last=${2:-20}; bad=0
run() {
    timeout 120 env "$@" "$qemu" -M virt -cpu max -smp 2 -m 256 -display none -serial none \
        -semihosting-config enable=on,target=native -kernel t.elf 2>&1 | tr -d '\r'
}
for seed in $(seq "$first" "$last"); do
    python "$here/gen.py" "$seed" 400 > t.S
    clang --target=aarch64-none-elf -march=armv8.5-a -c "$here/boot.S" t.S
    ld.lld -m aarch64elf --image-base=0x40180000 -Ttext=0x40210000 --section-start=.boot=0x40200000 \
        -e _start boot.o t.o -o t.elf
    off="VPHONE_FAST_UNALIGNED=0 VPHONE_INLINE_ATOMICS=0"
    # shellcheck disable=SC2086
    run VPHONE_LONG_TB=0 VPHONE_FLAGS=0 $off > base.txt
    [ "$(grep -cE '^[0-9a-f]{16}$' base.txt)" = 400 ] || { echo "seed $seed: the test itself failed"; exit 1; }
    for v in "VPHONE_LONG_TB=3 VPHONE_FLAGS=0" "VPHONE_LONG_TB=3 VPHONE_FLAGS=1" "VPHONE_LONG_TB=0 VPHONE_FLAGS=1" \
             "VPHONE_LONG_TB=3 VPHONE_FLAGS=1 VPHONE_FAST_UNALIGNED=0" "VPHONE_LONG_TB=0 VPHONE_FLAGS=0 VPHONE_INLINE_ATOMICS=0"; do
        # shellcheck disable=SC2086
        run $v > new.txt
        cmp -s base.txt new.txt || { bad=1; echo "seed $seed: $v differs"; }
    done
done
[ $bad = 0 ] && echo "seeds $first to $last: all the same"
exit $bad
