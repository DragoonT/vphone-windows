---
title: Can the phone be made on Windows without WSL?
---

This is a source-only assessment dated 2026-12-07. It covers phone creation,
not the native Windows runtime. The current maker still needs WSL2.
There is enough separation to investigate a native maker, but these sources
do not establish that one works.

The material read was the Linux Swift package, the vphone-cli 2.17.1 source
snapshot, `setup/create-vm.sh`, `setup/lib/` and `tools/`.
Paths below are repository-relative source names, not installed locations.
The supplied Linux package snapshot lacks its generated `Sources/`, `overlay/`,
`edits/`, `excludes/` and `Vendor/` trees. Its manifest, shims, sync script and
README describe those inputs; their missing implementations were not inspected.
Upstream macOS implementations are evidence of operations, not proof of their
Linux replacements. Links identify source locations; no network was used.

## 1. Building the firmware tool on Windows

[`linux-create/Package.swift`](https://github.com/atomsprout/vphone-linux/blob/vphone-windows/linux-create/Package.swift)
builds a command-line firmware tool rather than the macOS VM application.
`linux-create/README.md` identifies vphone-cli 2.17.1 and Swift 6.4.1;
the package declares Swift tools 6.0 and compiles its Swift targets in v5 mode.
Windows needs a native build of this subset and its dependencies, not the
upstream Virtualization framework window.

The dependency inventory in `Package.swift` is:

| Dependency | Use or build boundary |
|---|---|
| swift-crypto 3.15.1 | Crypto and `_CryptoExtras`; CryptoKit replacement |
| swift-argument-parser 1.3.1 | Command-line parsing |
| MachOKit 0.55.0 | Mach-O parsing and MachOKitC headers |
| libcapstone-spm 0.1.3 | Instruction decoding for patches |
| Vendored Img4tool | IMG4 processing; README identifies libimg4-spm 0.1.1 |
| lzfse, zlib, liblzma | Compression shim and firmware payloads |
| libarchive | ArchiveKit shim and archive extraction |
| OpenSSL libcrypto | IMG4 crypto bridge and restore code |
| libusb-1.0 | Recovery-mode USB transport |
| libimobiledevice and libimobiledevice-glue | Restore-device services |
| libplist, libusbmuxd, libtatsu, libcurl | Plists, mux connections, signing requests and downloads |
| Swift Foundation and FoundationNetworking | Files, processes and URLSession |

`Package.resolved` records Swift package resolutions. C libraries need Windows
builds, importable headers and compatible linker settings. The manifest's
`/usr/include/libusb-1.0` and `Shims/libarchive/lib` assumptions need replacement.
`linux-create/build.sh` and `sync-sources.sh` are Bash orchestration, using
Linux tool installation and per-file symlinks; they are not Windows build scripts.

The existing shims remove Apple framework imports but do not remove Unix:

- `Shims/VLDarwin/VLDarwin.swift` re-exports Glibc and adapts `stat` timestamps,
  groups and filesystem calls. Windows needs another implementation.
- Its copy routines use descriptors, `openat`, `O_NOFOLLOW`, `read`/`write`,
  `fstat`, `chmod`/`chown`, symlinks and extended attributes. ACL handling is
  already a Linux stand-in, not full macOS metadata preservation.
- `Shims/LinuxSys/linuxsys.c` uses `ioctl(FICLONE)`, `copy_file_range`,
  `fallocate(FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE)` and
  `renameat2(RENAME_NOREPLACE)`. The Swift shim also uses `RENAME_EXCHANGE`.
  These are Linux APIs: Windows needs sparse-file, copy and rename equivalents
  or explicit fallbacks preserving the caller's guarantees.
- `Shims/LinuxSys/include/linuxsys.h` includes `sys/vfs.h` and `sys/xattr.h`.
  `Shims/System/System.swift` imports Glibc for errno values.
- `Shims/VLCompression/compression.c` and `Shims/Img4OpenSSL/img4openssl.c`
  need their C libraries and headers on Windows. The AppleArchive and ArchiveKit
  stand-ins also need their supported extraction paths checked there.

In vphone-cli, `VPhoneKit/VPhoneCoreKit/Process/VPhoneConfinedDirectory.swift`
uses held directory descriptors, `openat`, `fstatat`, `readlinkat`, `unlinkat`
and `renameat` with no-follow checks. A Windows port must retain confinement
and safe replacement semantics, including handling reparse points.
`VPhoneUnixSocket.swift` in that directory uses Unix-domain socket APIs;
`VPhoneProcessRunner.swift` uses terminal signal handling (`SIGTTOU`, `SIGTTIN`)
as well as process launching. Both need Windows handling.
Availability of a similarly named Windows API alone does not prove compatibility.

The scope should stay at firmware prepare/patch/sign and restore commands.
Apple host operations such as image attachment and filesystem tooling need
separate backends; a successful Swift compile would not replace them.
For example, `FirmwarePatcher/Restore/RestoreRamDiskSealPatcher.swift` in
[vphone-cli](https://github.com/atomsprout/vphone-cli) edits a file inside a ramdisk.
The Linux setup explicitly supplies APFS mounting for that operation.
The missing Linux overlays limit a complete call-by-call port estimate.

## 2. Restore over emulated USB

[`tools/dfu-up.sh`](https://github.com/atomsprout/vphone-linux/blob/vphone-windows/tools/dfu-up.sh)
starts QEMU with a socket chardev connected to `vresearch-vusb`.
`tools/vusb-usbip.py` connects to that socket and exports USB/IP over local TCP,
by default port 3240. Its `VUSB` class translates control, data, reset and abort
messages; `USBIPBridge` handles discovery, import and USB requests.
This is an emulated phone USB device, not USB passthrough from a physical phone.

`tools/usbip-autoattach.sh` loads `vhci-hcd`, lists the exporter and runs
`usbip attach`. The Linux virtual host-controller driver presents the exported
device to ordinary USB clients. The loop reattaches as DFU, iBoot/recovery and
RestoreOS disconnect and re-enumerate. Device identity and reconnect handling
are part of restore, not optional startup details.

`tools/usbmuxd-32k.sh` starts a patched usbmuxd. Its comment explains the 32 KiB
packet limit: RestoreOS uses 32 KiB buffers and larger mux packets can reset it.
libusb serves the recovery path; usbmuxd exposes the booted device's multiplexed
connections to libimobiledevice and the SSH helpers.
`tools/usbmux-connect.py` supplies the latter connection boundary.

`Package.swift` builds `MobileRecoveryCore` (libirecovery code) and
`MobileRestoreCore` (idevicerestore code, with `IDEVICERESTORE_NOMAIN`), wrapped
by `VPhoneRestore`. This restore engine sends firmware and restore data through
the device's successive modes. `setup/create-vm.sh` runs `recovery-probe`,
`restore` and `tools/restore-wait.sh`; failed restore attempts restart from blank
disk, NVRAM and SEP storage, up to three attempts.

Two Windows designs could replace the Linux kernel part:

1. Use usbip-win2 to import the exporter into a Windows virtual USB controller.
   This requires installing a kernel driver. USB client access, driver signing,
   re-enumeration and the 32 KiB mux change still need validation. This is a
   candidate architecture, not a tested dependency or installation procedure.
2. Keep USB in user space. Implement a recovery USB transport and a usbmux
   transport that talk directly to the exporter, either as USB/IP clients or
   through QEMU's vusb protocol. The latter bypasses the USB/IP wrapper too.
   This avoids a virtual host-controller driver, but needs endpoint discovery,
   control/bulk transfers, cancellation, reset, reconnect and device selection.
   Existing libusb callers and usbmuxd cannot simply use a TCP endpoint without
   an adapter. Preserve the restore engine above the new transport boundary.

The Python exporter already separates QEMU from host USB enumeration. That is
a useful port boundary. Its Unix socket connection and the shell helpers'
`/proc`, service, permissions and process-management logic still need Windows
implementations. Windows runtime support alone does not verify its DFU path.

## 3. APFS reads and writes

These are the module uses found in the supplied creation scripts and helpers:

| Source | Module use and filesystem change |
|---|---|
| `setup/setup.sh`, `setup/lib/apfs.sh` | Prepare the pinned, patched module; select an exact-kernel prebuilt module or build one. This prepares host support, not phone contents. |
| `tools/build-apfs-modules.sh`, `tools/wsl-kernel-tree.sh` | Build modules for Microsoft kernel releases and check vermagic. No phone filesystem writes. |
| `setup/create-vm.sh`, `do_patch` | For iOS 27, load the module and run `fw patch` as root for restore-ramdisk sealing compatibility. |
| `FirmwarePatcher/Restore/RestoreRamDiskSealPatcher.swift` | Read and rewrite `System/Library/Filesystems/apfs.fs/apfs_sealvolume` inside the restore ramdisk: change the hash type from SHA-256 to `sha3_256_4k`, reattest code-signature pages and record changed code hashes. The inspected implementation is upstream macOS; the Linux mount requirement is explicit in `do_patch`. |
| `tools/ssh-ramdisk-rebuild-signed.sh` | Extract the stock ramdisk APFS payload, copy it and invoke the injector, then repack the IMG4 wrapper. |
| `tools/ssh-ramdisk-inject.sh` | Load APFS support, attach a loop device and mount volume 0 read/write. Remove selected unused tools/firmware, replace files from the SSH staging tree, including `restored_external`, SSH tools and libraries, and set root ownership. |
| `tools/apfs-copy-out.sh` | Load the module, attach the restored disk read-only and mount APFS volume selection read-only. Copy files out; no APFS writes. |
| `tools/gpu-driver-from-cloudos.sh` | Restore temporary cloudOS, try 7-Zip extraction, then use `apfs-copy-out.sh` if extraction is incomplete. Read the graphics driver bundle; no host APFS writes. |

`tools/restore-tree-mode.sh` selects the rebuilt ramdisk and trust cache and
patches restore TXM admission; it delegates APFS modification to the rebuild
path. `tools/ssh-ramdisk-stage.sh` prepares files before injection.
The module's iOS 27 compatibility patch matters as well as the mount API.

Much of the final phone installation already happens through the temporary
phone system. `setup/create-vm.sh`, `do_cfw`, boots the SSH ramdisk, runs
`mount_filesystems`, fixes an old xART gigalocker name if needed, runs
`cfw install`, then syncs and unmounts guest filesystems.
`linux-create/README.md` describes Linux CFW connections through SSHFS to guest
System, xART and Preboot mounts. This uses the guest's APFS implementation;
SSHFS/FUSE on the host is distinct from the host APFS kernel module.

`do_cfw` then stops QEMU and calls `cfw flip-snapshot` on `Disk.img` directly.
That is another disk-write boundary, but the script does not mount APFS for it.
The snapshot-flip implementation is listed as an overlay in the README and is
absent from the supplied snapshot; its Windows portability is not established.

The SSH ramdisk could handle later file writes and driver extraction through
SSH/SFTP, and could potentially patch another attached APFS image using its own
filesystem driver. Each needs explicit image attachment and metadata handling.
It cannot prepare its own first boot using SSH before SSH exists. Both the
seal-tool edit and SSH injection happen before that boot today.
A native maker therefore needs a bootstrap: a host userspace APFS writer, a
different locally constructed bootable temporary system, or a demonstrated
pre-SSH guest execution path. None is demonstrated by the supplied sources.
Do not distribute a prepared Apple ramdisk as a shortcut.

## Recommendation and effort estimates

Keep the isolated WSL environment and prebuilt tools as the current creation
path. Investigate native creation in separate stages, proving a minimal DFU
exchange and a locally generated SSH ramdisk before porting the whole installer.

| Part | Rough engineering estimate, not a schedule |
|---|---|
| Swift/C dependencies and firmware-only Windows build | 2–4 weeks for an initial build and file-operation backends; missing overlays and metadata semantics may extend this. |
| USB/IP through a Windows kernel driver | 1–3 weeks for a prototype with existing driver support; driver deployment and restore stability may add work. |
| Direct userspace USB and mux transports | 3–6 weeks for a prototype covering mode changes, resets and restore transfers. |
| APFS bootstrap and guest-side installation | 3–6 weeks to investigate and prototype; a new APFS writer could take substantially longer. |
| Windows orchestration and complete restore validation | 2–4 additional weeks after working components, with failures, resume and disk consistency checks. |

These estimates assume one developer familiar with the code. They are uncertain,
overlap in places, and do not establish that any proposed bootstrap will work.

**Not tried:** nothing was built or run for this assessment. No firmware tool,
restore, driver, APFS write or native Windows maker was tested. Conclusions come
only from reading the supplied source.

## Trial of 2026-12-24: the restore works on Windows

Everything above this line was written before anything was run. On 2026-12-24 the second part, the restore over the
emulated USB, was built and run on the test PC (i9-14900F, Windows 11). No WSL, no kernel driver and no
administrator rights were needed for it. The code is in
[experiments/H-restore-on-windows](https://github.com/atomsprout/vphone-windows/tree/main/experiments/H-restore-on-windows).

- The restore engine (libirecovery and idevicerestore, as vphone-cli carries them, 19,000 lines of C) built with
  MSYS2's clang after a few small changes.
- The USB host is a Python program that talks to QEMU over a local TCP socket. It reuses the USB/IP exporter's code,
  answers in place of libusb for DFU and recovery mode, and does usbmuxd's work for restore mode.
- iOS 27.0.1 for an iPhone 16 was restored twice in a row, in 8 min 45 s and 8 min 51 s. The same step
  took 12 min 1 s in WSL that day. The firmware tree had been prepared in WSL.
- The disk from the second run went back into WSL for the step after the restore. The phone it gave was started on Windows: 444
  seconds to the end of the first start, all 258 apps there, 16 of 16 opened, no crash.

What still needed Linux after this first trial, by a look at the sources (the third trial below did it all on Windows):

| Part | What ties it to Linux |
|---|---|
| Preparing and patching the firmware (`vphone-cli fw prepare`, `fw patch`) | Part of the 99,000 lines of Swift of vphone-cli, which mostly compute. It has not been built on Windows. One patch rewrites a file inside the restore ramdisk's APFS image; the second trial's code can do that |
| The SSH ramdisk | Nothing any more, see the second trial below. Its trust cache and the patch of the restore TXM still come from vphone-cli and Python scripts |
| Changing the installed system (`cfw install`) | Reaches the phone through SSHFS mounts; SFTP could take their place. The cryptex images are read through the APFS module |

Not tried: an iPhone Duo or an iPad mini, a slower PC, a restore that breaks off part way.

### Second trial: the ramdisks without the APFS kernel module

The same day, the images that the kernel module was needed for were changed on Windows. A Python program reads all
records of the volume, changes them in memory and writes the volume's trees and block counts anew, without mounting it.

- The SSH ramdisk: 548 files, 108 folders and 48 links were added to Apple's restore ramdisk in under a second. Read back, all 2,645 entries
  have the same contents, modes and owners as in the image that the Linux module made.
- The emulated phone started from that image on Windows and answered over SSH as root about 24 seconds later. 141 of the
  added files, read inside it, were byte for byte the same.
- The restore ramdisk, made from Apple's original in the same way with the option that the maker adds, installed iOS 27.0.1 in 8 min 33 s.
  The start log shows that iOS read the option. This phone was not taken through the step after the restore.

Only volumes that are not sealed, not encrypted and not in use can be changed this way, and only this ramdisk was tried.

### Third trial: a whole phone without WSL

Still on 2026-12-24, vphone-cli was built for Windows and the remaining steps were put together. The code is in
[experiments/I-vphone-cli-on-windows](https://github.com/atomsprout/vphone-windows/tree/main/experiments/I-vphone-cli-on-windows) and
[experiments/J-phone-without-wsl](https://github.com/atomsprout/vphone-windows/tree/main/experiments/J-phone-without-wsl).

- vphone-cli's firmware tooling, 99,000 lines of Swift, builds with Swift 6.4.4 for Windows. A layer of about a thousand lines gives the
  Unix file calls their meaning, and about 30 of its files get small changes or a replacement.
- It writes the same firmware: of 186 files, 184 were byte for byte those that the Linux build had written. The other two were the restore
  ramdisk, which the Linux run had since given an option, and the manifest that holds its digest.
- The step after the restore reaches the phone over SFTP from inside the program, in place of SSHFS. Its log names the same changes to iOS as
  the Linux run's.
- An iPhone 16 with iOS 27.0.1 and a new identity was made in one go from the two firmware files, in 15 min 12 s. In WSL that day the
  same took about 18 minutes, and 5 more to copy the phone to Windows.

| Step | Time on the test PC |
|---|---|
| Prepare the firmware | 13 s |
| Patch it | 38 s |
| Install iOS | 9 min 19 s |
| Start the SSH ramdisk, copy the system images into the phone | 3 min 8 s |
| Change the installed system | 1 min 36 s |
| Finish | 16 s |

Two phones were made this way, the first one step by step while the programs were being corrected. Both were started on
Windows: first starts of 424 and 444 seconds, all 258 apps there, 16 of 16 opened on each, no crash.

Not done: downloads and checks of the firmware and the other parts, going on after a stop, the maker's window, an installer with the Swift
runtime and the other libraries. Not tried: an iPhone Duo or an iPad mini, another PC, a slow one, a PC without the development tools.

### 0.6.0: the maker does it this way

Added on 2026-12-25. The app's **Make** buttons now make a phone like this, with the programs in the installer; the code is in
[maker/](https://github.com/atomsprout/vphone-windows/tree/main/maker). Since the third trial: the downloads with their checks, going on
after a stop, new tries when a restore fails, a small SSH client in place of Windows' own, which is an optional part, and
ports that do not collide with iTunes. What was checked is in the [changelog](https://github.com/atomsprout/vphone-windows/blob/main/CHANGELOG.md).
