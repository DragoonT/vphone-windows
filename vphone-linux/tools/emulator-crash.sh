#!/usr/bin/env bash
# emulator-crash.sh RUN_DIR: succeeds, and says how, when the emulator that tools/dfu-up.sh started for
# RUN_DIR has crashed. The restore tool only sees a USB device that does not come back.
set -uo pipefail
log=${1:?usage: emulator-crash.sh <run-dir>}/stderr.log
status=$(tail -n 3 "$log" 2>/dev/null | sed -n 's/^dfu-up: the emulator ended with status \([0-9]*\)$/\1/p' | tail -n 1)
# 124, 137 and 143: its time limit, or tools/dfu-stop.sh.
case ${status:-0} in 0|124|137|143) exit 1 ;; esac
echo "the emulator itself crashed (status $status$([ "$status" = 132 ] && echo ': an instruction this processor does not have')); its last words, from $log:"
grep -av '^pulseaudio: \|^dfu-up: ' "$log" | tail -n 5
