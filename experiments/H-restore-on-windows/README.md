# Restoring iOS from Windows, without WSL and without a USB driver

Trials of 2026-12-24. The first answers one question of [the no-WSL notes](../../docs/research-no-wsl.md): can a native
Windows program install iOS on the emulated phone? It can. The second makes the SSH ramdisk without the APFS kernel module. This is not a phone maker: the firmware tree and the
step after the restore still come from WSL. The results are in those notes.

| File | What it is |
|---|---|
| `up.sh DIR` | Blank disk files and the Windows QEMU in DFU, with its USB device on TCP port 4499 |
| `usbhost.py 4499` | The USB host: follows the phone's boot stages, serves `fakeusb.c` on port 3241 and speaks usbmuxd's protocol on 27015, where the Windows libusbmuxd looks for it. Port 2222 is the phone's SSH port. Uses `vphone-linux/tools/vusb-usbip.py` |
| `fakeusb.c` | The functions of libusb that libirecovery uses, over that port |
| `main.c`, `compat.c`, `compat/` | A command around vphone-cli's restore engine, and what it misses on Windows |
| `build.sh` | Builds `restore.exe` in the MSYS2 CLANG64 shell |
| `apfs.py`, `apfsw.py` | Read an APFS image without mounting it, and change it: remove, add and replace files. For small volumes that are not sealed, encrypted or in use, such as the restore ramdisk |
| `inject.py`, `restorerd.py` | The changes that `ssh-ramdisk-inject.sh` and `restore-options.py` make through the Linux module, made with it |

`build.sh` expects sources in `src/`, which are not kept here: `MobileRecoveryCore`, `MobileRestoreCore` (from
`vphone-linux/linux-create/Sources` after its `sync-sources.sh`), `VLCompression` and `CommonCrypto` (from
`vphone-linux/linux-create/Shims`), libimobiledevice 1.4.0, libtatsu 1.0.5 and lzfse 1.0; and the MSYS2 packages
libplist, libimobiledevice-glue, libusbmuxd, curl, openssl and libusb (its header only).

```bash
VPHONE_RESTORE_TIMEOUT_SCALE=10 USBMUXD_SOCKET_ADDRESS=127.0.0.1:27015 ./restore.exe RESTORE_TREE CACHE_DIR ECID
```

`DIR` holds a restore tree that `vphone-cli fw patch` made, `OpenAVB.bin`, `OpenSEP.bin`, `ecid` and `config.plist`.
The step after the restore reads `PatchReceipt.plist`: its `Guest` part has to be emptied, as `vphone-cli restore`
does, or that step takes the patches for made and iOS panics at its first start.
