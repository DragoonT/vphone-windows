---
title: Licensing
---


vphone-windows is made of several parts under different licences. This page is an overview, not legal advice; each project's own licence files take precedence.

| Part | Where | Licence |
|---|---|---|
| Launcher, window shell, scripts, documentation | This repository | MIT (see [LICENSE](https://github.com/atomsprout/vphone-windows/blob/main/LICENSE)) |
| vphone-linux | Copied into this repository's `vphone-linux` folder from [atomsprout/vphone-linux](https://github.com/atomsprout/vphone-linux) on 2026-12-09; upstream [YahiaAngelo/vphone-linux](https://github.com/YahiaAngelo/vphone-linux) | MIT for its own scripts; dependencies keep their own licences |
| QEMU fork | [atomsprout/qemu-vphone](https://github.com/atomsprout/qemu-vphone), upstream [YahiaAngelo/qemu-vphone](https://github.com/YahiaAngelo/qemu-vphone), based on [ChefKissInc/QEMUAppleSilicon](https://github.com/ChefKissInc/QEMUAppleSilicon); pinned at `external/qemu-vphone` | GPL-3.0 as a whole; the parts ChefKiss wrote are AGPL-3.0; original QEMU code keeps its own licences, mostly GPL-2.0-or-later |
| reims-vgpu fork | [atomsprout/reims-vgpu](https://github.com/atomsprout/reims-vgpu), upstream [YahiaAngelo/reims-vgpu](https://github.com/YahiaAngelo/reims-vgpu), based on [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu); pinned at `external/reims-vgpu` | GPL-2.0-or-later or LGPL-3.0-or-later, at your choice |
| metal2vulkan fork | [atomsprout/metal2vulkan](https://github.com/atomsprout/metal2vulkan), upstream [YahiaAngelo/metal2vulkan](https://github.com/YahiaAngelo/metal2vulkan), based on [steelbrain/metal2vulkan](https://github.com/steelbrain/metal2vulkan); pinned at `external/metal2vulkan` | GPL-2.0-or-later or LGPL-3.0-or-later, at your choice |
| vphone-cli | [atomsprout/vphone-cli](https://github.com/atomsprout/vphone-cli), upstream [Lakr233/vphone-cli](https://github.com/Lakr233/vphone-cli); fetched at a pinned version by vphone-linux | [MIT](https://github.com/atomsprout/vphone-cli/blob/main/LICENSE) for its own code; bundled dependencies retain their licences |
| linux-apfs-rw | [atomsprout/linux-apfs-rw](https://github.com/atomsprout/linux-apfs-rw), upstream [linux-apfs/linux-apfs-rw](https://github.com/linux-apfs/linux-apfs-rw); fetched at a pinned commit by vphone-linux | [GPL-2.0](https://github.com/atomsprout/linux-apfs-rw/blob/master/LICENSE) |
| usbmuxd | [atomsprout/usbmuxd](https://github.com/atomsprout/usbmuxd), upstream [libimobiledevice/usbmuxd](https://github.com/libimobiledevice/usbmuxd); fetched at a pinned commit by vphone-linux | [GPL-2.0-only or GPL-3.0-only](https://github.com/atomsprout/usbmuxd/blob/master/README.md#license), at your choice; utility files are LGPL-2.1-or-later |

## Conventions

- **Changes to a fork keep the fork's licence.** These changes live as commits in the respective fork repositories, outside the scope of this repository's MIT licence. The three submodules use branch `vphone-windows`; the parent repository pins their exact commits. vphone-linux is a folder of this repository and keeps its own MIT licence file there. The smaller forks are dependencies of vphone-linux's WSL phone-creation tools, not additional Windows runtime submodules.
- **The shell and QEMU are two separate processes.** They communicate through the command line and sockets. The shell does not link QEMU's code, so the shell can stay MIT.
- **The QEMU executable is a combination of all three.** QEMU statically links reims-vgpu (which includes metal2vulkan). Whoever distributes this executable takes on the source-provision obligations of GPL-3.0 and AGPL-3.0.
- **No Apple code, firmware or binaries are included.**

Build instructions and the submodule update procedure are in
[Build from source](build.md). The installer source archives use the
QEMU, reims-vgpu and metal2vulkan submodule commits rather than local working-tree
changes. QEMU also links lzfse, built from its pinned upstream revision; its
licence notices are in the dependency source. MSYS2 DLL notices and
package metadata are collected by `app/package.ps1`.

## The programs that make a phone

Since 0.6.0 the installer holds them, in `bin/` and `maker/`: vphone-cli (MIT) with its Swift packages, idevicerestore,
libirecovery, libimobiledevice and libtatsu (LGPL 2.1 or later) in `restore.exe`, Python (PSF licence), and the runtimes of Swift
(Apache 2.0) and Visual C++. The list with every part is
[maker/LICENSES.md](https://github.com/atomsprout/vphone-windows/blob/main/maker/LICENSES.md), installed with the licence texts as
`licenses/maker/`. Their corresponding source is attached to each release as
`vphone-maker-<version>-source.tar.gz`. They contain no Apple software.

## Prebuilt WSL tools archive

The archive contains no Apple software. Its components retain their licences:
QEMU GPL-3.0, linux-apfs-rw GPL-2.0, usbmuxd GPL, rcodesign MPL-2.0 and the
Swift runtime Apache-2.0. Other bundled libraries retain their own notices.
Source is in the pinned forks and commits listed in the archive's `PREBUILT`
file. Preserve that manifest and the component licence files with the archive;
the top-level MIT licence does not replace their source obligations.

The archive is made by `setup/prebuilt.sh` in the `vphone-linux` folder. See
[Build from source](build.md#make-the-wsl-tools-archive) for packing and recording
its source commit and SHA256 in `app/wsl-tools.txt`.
