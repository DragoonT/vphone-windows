---
title: Requirements
---

## Windows and hardware

| Part | Requirement and evidence |
|---|---|
| Windows | Windows 10/11 x64. Windows 11 was tested; Windows 10 remains unverified. |
| CPU | x86-64. Testing used an Intel Core i9-14900F hybrid CPU, with QEMU pinned to its 16 performance-core threads. CPUs without efficiency cores remain untested by us. Processors without AVX (before 2011, and some Pentium and Celeron models) work from 0.5.70, checked only with AVX left out on the test PC ([issue 58](https://github.com/atomsprout/vphone-windows/issues/58)); expect apps to open several times slower than with AVX. From 0.5.12 the phone gets no more CPUs than the PC has performance cores (or cores, without efficiency cores): with six, the phone has six. Before that, a PC with fewer than eight such cores started very slowly; see [Troubleshooting](troubleshooting.md). |
| RAM | 16 GB or more. The test machine has 32 GB; the launcher defaults to 8 GB of guest RAM. Two phones at once left less than 1 GB of the 32 free. |
| GPU | Vulkan support with `VK_EXT_external_memory_host`. Only NVIDIA has been tested, on an RTX 4080 SUPER. AMD: from 0.5.14 a reporter's RX 9070 XT reaches the Home Screen, with a picture that has blocks of noise; not usable yet. One user [reported](https://github.com/atomsprout/vphone-windows/issues/3) that version 0.1.1 drew the Lock Screen and Home Screen on an Intel Arc B390; we have not tested Intel. On an Intel Arc A770 the emulator stopped at the first start until the reporter set `VPHONE_HOST_MEMORY=copy` ([issue 40](https://github.com/atomsprout/vphone-windows/issues/40)); since 0.5.27 that is the default on an Intel card. AMD GPUs are not known to work: on Radeon RX 9070 and 9070 XT the emulator started and then stopped ([issue 12](https://github.com/atomsprout/vphone-windows/issues/12)); 0.5.10 changes how it handles the request that driver refused, untested on an AMD card. Also, one user [reported](https://github.com/atomsprout/vphone-windows/issues/6) that the emulator does not start on a Radeon 780M. |
| Phone | Most testing used iPhone17,3 (iPhone 16), iOS 27.0.1, at 2x display scale. iPhone19,4 (iPhone Duo), iOS 27.1, at 3x: first start, touch, folding, restart and apps. iPad16,1 (iPad mini), iPadOS 27.0.1, at 2x: made and tried with 49 apps on 2026-12-11. Other combinations are not established here. |

`VK_EXT_external_memory_host` lets the graphics stack import host memory into Vulkan. The user guides do not establish a standalone extension-check procedure. Try starting the phone; if the window stays black for more than a few minutes, follow [Troubleshooting](troubleshooting.md) and inspect the logs.

These are project requirements and one-machine results, not evidence that every matching PC works. The installer was also tested on only that machine. The longest run was two hours of scripted play in two games, without a crash (0.5.59, 2026-12-21).

## Space, downloads and time

| Stage | Allowance or measured size |
|---|---|
| Default maker on one drive | 150 GiB free: 80 GiB for its new WSL environment and 70 GiB for the Windows phone |
| Existing distribution selected with `-Distro` | At least 100 GiB free in its Linux filesystem, plus 70 GiB at the Windows destination |
| Copy it to Windows | At least 70 GiB free at the Windows destination |
| Phone storage | `Disk.img` can be up to 64 GB; keep the rest of the phone folder with it |
| Firmware downloads | About 13.5 GB: 12.3 GB iPhone firmware (12.7 GB for an iPhone Duo, 11.8 GB for an iPad mini) and 1.2 GB cloudOS, plus tools and sources |
| Earlier tools-only source setup (2026-12-06, Ubuntu 26.04, kernel 6.18.58.1) | Grew to 21 GB, including 9 GB of kernel source; this is not the prebuilt flow |
| Optional Windows source build | About 7 GB for sources plus build, excluding tools, packaging output and the phone image |

The repository does not give a separate installed-emulator disk-space requirement. The WSL and Windows allowances above are for different stages; you need room for both when making and copying a phone.

On the test machine a new phone is ready to use after about 50 minutes (iPhone 16) or 55 (iPhone Duo), 17 of them the download; see [How long it takes](phone-folder.md#how-long-it-takes). A slower PC or connection takes longer. See [Make a phone folder](phone-folder.md) for setup details and the release verification record.

## WSL2 for phone creation

The button needs Windows Subsystem for Linux 2 (WSL2; the WSL 3 program also works, the test PC has 3.0.5) and creates its own
Ubuntu 26.04 x86-64 environment, `vphone-make`. Your own Linux distributions
do not need to be prepared. Prebuilt tools avoid compilation with a matching
APFS module; setup builds a module for other kernels. See
[Make a phone folder](phone-folder.md) for modules, cleanup and manual options.

The four non-current modules were built but not loaded. The new flow's
verification record is in the [changelog](https://github.com/atomsprout/vphone-windows/blob/main/CHANGELOG.md).
WSL2 is used for creation; normal phone runtime is native Windows.
