---
title: Frequently asked questions
---

## Is iOS included?

No. The installer contains the emulator and tools. Your machine downloads Apple's firmware and makes a phone folder. See [Why there is no ready-made phone](why-no-phone-image.md) and [Make a phone folder](phone-folder.md).

## How long does it take to make a phone?

About 40 minutes on the test PC for an iPhone 16 and 45 for an iPhone Duo, from the click to a phone that is ready, 17
of them the download from Apple. A slower PC or connection takes longer. See [How long it takes](phone-folder.md#how-long-it-takes).

## Can I run several phones at once?

Yes, from 0.5.69: **Phone > Start another phone...**. Each needs its own folder and about 10 GB of memory. **Copy this phone...** in the list of phones makes the second one from the first in minutes (from 0.5.71). Tick **Two phones at
once** in the list of phones so that they share the fast processor cores. See [Several phones at once](../command-line.md#several-phones-at-once).

## Windows says the installer is a virus. Is it?

One user's Microsoft Defender removed it as `Trojan:Win32/Wacatac.B!ml`. We found nothing that supports this; see
[what was checked](troubleshooting.md#defender-removes-the-installer).

## Can I sign in with Apple ID or use the App Store?

No workable route is known. The virtual research phone does not pass Apple's device check. Apple ID, App Store, iCloud and iMessage are not planned; see the [Roadmap](../ROADMAP.md#not-planned).

## Will my App Store apps run?

App Store files are FairPlay-encrypted and tied to an account. They do not run here, and the project does not remove that protection. Only unencrypted packages are supported; compatibility still varies. See [Install apps](install-apps.md) and [Compatibility](../compatibility.md).

## Does it work on AMD or Intel GPUs?

We have tested only NVIDIA. One user [reported](https://github.com/atomsprout/vphone-windows/issues/3) that version 0.1.1 drew the Lock Screen and Home Screen on an Intel Arc B390. On an Intel Arc A770 a user [reported](https://github.com/atomsprout/vphone-windows/issues/40) that the emulator stopped at the first start until `VPHONE_HOST_MEMORY=copy` was set; since 0.5.27 that is the default on an Intel card, not run here on one. AMD does not work well yet: Radeon RX 9000 cards reach the Home Screen with blocks of noise in the picture ([issue 12](https://github.com/atomsprout/vphone-windows/issues/12)), and one user [reported](https://github.com/atomsprout/vphone-windows/issues/6) that the emulator does not start on a Radeon 780M. Since 0.5.5 the log names the graphics call that failed. You need Vulkan with `VK_EXT_external_memory_host`; see [Requirements](requirements.md).

## Does it work on Windows 10?

Windows 10 x64 is listed as a target but remains unverified. Testing used Windows 11. See [Requirements](requirements.md).

## How fast is it?

Scrolling is smooth; opening apps is slow. All figures are from one PC (i9-14900F, RTX 4080 SUPER).

| iPhone 16 on the test machine | Measured |
|---|---|
| Start until the window reaches iOS | 61 to 83 s in 40 starts (2026-12-24); the very first start of a new phone took 7 minutes |
| An app appears after the launch call | about 3.5–5 s (Settings once 5.53 s) |
| Scrolling in an open app | about 70 frames/s |
| osu! tutorial level, played by a script | 54 frames/s in the median second, 25 in the slowest |
| Idle on the Home Screen | 0.4–0.6 host cores |

App, scrolling and idle figures: six minutes after a start, with trimmed services and QEMU pinned to
performance cores. The first minutes after a start are slower. The figures come from different 0.x
versions; the method is in [Benchmarks](../benchmarks.md) and, for osu!, in [Compatibility](../compatibility.md#osu-in-play).
The [iPhone Duo](phone-folder.md#which-phone) is slower, and its app and frame times have not been measured.

## Why is it slow?

The x86-64 host translates ARM64 instructions. Launches are a serial chain of guest work, limited by one translated CPU. Graphics threads used under 5% of total host CPU in the profile. The first minutes after boot are also slower. See [How it works](../how-it-works.md) and [Benchmarks](../benchmarks.md).

## Is there a macOS or Linux version?

This repository is the native Windows port. Its upstream projects are [vphone-linux](https://github.com/YahiaAngelo/vphone-linux) for Linux and [vphone-cli](https://github.com/Lakr233/vphone-cli) for macOS. Consult their own requirements; Windows results do not verify their current releases. See [Forks and upstreams](../forks.md).

## Is it legal?

This project does not provide legal advice or a blanket conclusion about your use. It distributes no Apple software and does not remove app protection. Read [Why there is no ready-made phone](why-no-phone-image.md) and [Licensing](../LICENSING.md) for the project's reasoning and code licences.

## How do I build it myself?

Follow [Build from source](../build.md). Pinned Windows forks are built by `build/build.sh`. Building the emulator does not create an iOS phone folder; the [maker](https://github.com/atomsprout/vphone-windows/blob/main/maker/README.md) has a build script of its own.

## Do I need WSL or Ubuntu?

Not since 0.6.0. The app makes the phone on Windows alone. If you made one before, you can remove the old build
environment and get about 60 GB back: `wsl --unregister vphone-make` in PowerShell. The phone on Windows is not touched.
The way in WSL is [still there](phone-folder.md#make-it-in-wsl) in case the new one does not work on your PC.

## Can I move my phone to another PC?

Use **Phone > Export phone...**, then **Open an exported phone...** on the other
PC. Stop the phone before command-line `-Export`. Exports contain Apple software
and personal data and must not be shared or published. Second-PC use remains
unverified. See [Move to another PC](move-to-another-pc.md).
