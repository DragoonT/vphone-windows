#!/bin/bash
# Exercise the actual attach function with mocked usbip output, no root or USB.
set -eu
HOST=127.0.0.1
source <(sed -n '/^attach_once() {$/,/^}$/p' "$(dirname "$0")/../usbip-autoattach.sh")
calls=$(mktemp)
trap 'rm -f "$calls"' EXIT
usbip() {
  case "$1" in
    port) printf '%s\n' "$ports";;
    list) printf '%s\n' '  1-1: Apple device';;
    attach) echo attach >> "$calls"; return "$result";;
  esac
}
result=0
ports='Port 00: Port in Use
  2-1 -> usbip://192.0.2.1:3240/1-1'
attach_once
[ "$(wc -l < "$calls")" -eq 1 ]
ports='Port 01: Port in Use
  3-1 -> usbip://127.0.0.1:3240/1-1'
attach_once
[ "$(wc -l < "$calls")" -eq 1 ]
ports='Port 02: Port in Use
  3-1 -> unknown host, remote port and remote busid'
attach_once
[ "$(wc -l < "$calls")" -eq 1 ]
ports='Port 00: Port in Use
  2-1 -> usbip://192.0.2.1:3240/1-1
Port 01: Port in Use
  3-1 -> unknown host, remote port and remote busid'
attach_once
[ "$(wc -l < "$calls")" -eq 1 ]
ports='Port 01: Port in Use
  3-1 -> usbip://127.0.0.1:3240/1-10'
attach_once
[ "$(wc -l < "$calls")" -eq 2 ]
ports=''
result=1
if attach_once; then exit 1; fi
[ "$(wc -l < "$calls")" -eq 3 ]
echo 'OK: USB/IP attachment selection'
