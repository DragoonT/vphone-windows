#!/bin/bash
# Run as root while restoring a VM over USB/IP (tools/vusb-usbip.py):
#
#   sudo tools/usbip-autoattach.sh
#
# A restore moves the guest through several boot stages (DFU, iBoot, the restore OS), and each
# presents a new USB device. The exporter unplugs the old one and offers the new one; this
# attaches whatever 127.0.0.1 offers whenever nothing from it is attached. Ctrl-C to stop.
# It only ever talks to the local exporter. It also lets the user open the device in DFU and
# recovery mode (a udev rule in /run, gone at reboot).
set -u
HOST=127.0.0.1
[ "$(id -u)" = 0 ] || { echo "run as root: sudo $0" >&2; exit 1; }
modprobe vhci-hcd
# vphone-cli's libirecovery opens the DFU/recovery device itself, as the user, through libusb.
# Without a rule the attached device is root-only, libirecovery skips it, and recovery-probe
# times out ("did not enter dfu/recovery mode in time"). Distros that ship libirecovery's own
# rule give it to a group (plugdev, storage...) the user is often not in, and Arch has none at
# all. This one lives in /run, so it is gone after a reboot, like the usbmuxd mask. MODE:= (final):
# systemd's 50-udev-default.rules, read after it, would set USB devices back to 0664.
RULE=/run/udev/rules.d/39-vphone-dfu.rules
mkdir -p "${RULE%/*}"
cat > "$RULE" <<'RULES'
# vphone-linux (tools/usbip-autoattach.sh): Apple DFU, WTF and recovery mode devices for libirecovery.
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="05ac", ATTR{idProduct}=="122[27]|128[0-3]", MODE:="0666"
RULES
udevadm control --reload 2>/dev/null || true
# A device attached before the rule existed gets it now.
udevadm trigger --action=add --subsystem-match=usb --attr-match=idVendor=05ac 2>/dev/null || true
# Match the exporter endpoint, not every occupied VHCI port.
# Preserve occupied ports with unknown endpoints for WSL compatibility.
attach_once() {
  local ports listing busid
  ports=$(usbip port 2>/dev/null) || return 2
  if printf '%s\n' "$ports" | awk '
    /^[[:space:]]*Port [0-9]+:/ { active = /Port in Use/ }
    active && /unknown host/ { found = 1 }
    END { exit !found }
  '; then
    return 0
  fi
  listing=$(usbip list -r "$HOST" 2>/dev/null) || return 2
  busid=$(printf '%s\n' "$listing" | sed -nE 's/^ *([0-9]+-[0-9.]+): .*/\1/p' | head -1)
  [ -n "$busid" ] || return 0
  if printf '%s\n' "$ports" | awk -v endpoint="usbip://$HOST:3240/$busid" '{ for (i=1; i<=NF; i++) if ($i == endpoint) found=1 } END { exit !found }'; then
    return 0
  fi
  if usbip attach -r "$HOST" -b "$busid" 2>/dev/null; then
    echo "$(date +%T) attached $HOST/$busid"
    return 0
  fi
  return 1
}

echo "attaching devices offered by $HOST (Ctrl-C to stop)"
failures=0
while true; do
  attach_once
  status=$?
  if [ "$status" = 1 ]; then
    failures=$((failures + 1))
    if [ "$failures" = 20 ] || [ $((failures % 120)) = 0 ]; then
      echo "$(date +%T) USB/IP attachment still failing; inspect usbip port and exporter log" >&2
    fi
  else
    failures=0
  fi
  sleep 0.5
done
