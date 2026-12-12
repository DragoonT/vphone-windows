---
title: Overview
---

vphone-windows runs a full iOS 27 virtual iPhone in a normal window on x86-64 Windows, with graphics rendered by your GPU. It is an early proof of feasibility for people willing to make their own phone folder and work within the [tested limits](../compatibility.md). It has been tested on one machine.

You get an installer for the emulator, a window with phone controls, and tools for installing unencrypted apps. iOS is not included. WSL2 is needed to make the phone folder; the phone then runs natively on Windows.

Release 0.5.31 (2026-12-12) is the current version; translated code stays longer in a buffer sized for the PC's memory, and the crash record names render shaders too. With release 0.5.30 the maker fetches a new WSL tools archive and a crash record names the shader a graphics driver was compiling. With release 0.5.29 a crash of the emulator leaves a record in the log and a small dump file for a report. With release 0.5.28 **View > Rotate** tells iOS that the device was turned, so an iPad mini goes to landscape. With release 0.5.27 an Intel graphics card works on copies of the phone's memory by default, after a report from an Arc A770 (not run here on an Intel card). With release 0.5.26 a restart from inside iOS brings the phone back. Release 0.5.25 added **Phone > Jailbreak**, which installs the Irisin package manager on a phone when asked. Release 0.5.24 put the first page's buttons in the order iPhone 16, iPhone Duo, iPad mini. With release 0.5.23 DevilutionX, and likely other apps that draw with SDL2's Metal renderer, draw where the screen stayed black. Release 0.5.22 put the iPad mini on the first page. Release 0.5.21 fixes two faults in making a phone that a user reported (a stop with "Device did not disconnect", and a file that had to come from GitHub each time). In release 0.5.20 an iPad mini with iPadOS 27.0.1 can be made beside the two phones (new: made and started once on the test machine). In release 0.5.19 making a phone starts with one click on the first page, shows a list of steps, and is offered again if it did not finish. In release 0.5.18 making a phone is about a quarter of an hour shorter (an iPhone 16 took 52 minutes on the test machine without the downloads). Release 0.5.17 uses, on AMD Radeon RX 9000 cards, the setting that kept two reporters' phones from crashing (the noise in the picture on AMD cards is not fixed), and a comma in a phone folder's path works. Release 0.5.16's creation window says what the PC has and, while a phone is made, which part it is at and about how long is left. Release 0.5.15 adds a tool for reports about a wrong picture on AMD graphics cards (the picture is not fixed yet). Release 0.5.14 has fixes to the launcher, the maker and the WSL scripts from a contributor's review. Release 0.5.13 adds a switch for AMD graphics cards to test (`VPHONE_PIXEL_INTERLOCK=0`; not known to help yet). Release 0.5.12 fixes a very slow start on PCs with fewer than eight performance cores (the phone now gets no more CPUs than the PC has such cores; measured on the test machine held to six cores, not yet confirmed on such a PC). Release 0.5.11 removes another 17 minutes from making a phone (an iPhone 16 took 62 minutes without downloads on the test machine), adds Help > Save logs for a report, and names a slow drive on the first start. Release 0.5.10 runs every system-cache patch on the PC when a phone is made (changing iOS took 81 minutes for an iPhone Duo on the test machine, 126 in 0.5.8) and copies memory an AMD graphics driver refuses to use directly (not tested on an AMD card). Release 0.5.9 fixes a copy failure the maker did not notice, Phone > Mute, the installer in a folder that is not its own, and more, from issues and a contributor's pull requests. Release 0.5.8 made phone creation faster (an iPhone Duo in 2 h 32 min without downloads on the test machine, 3 h 58 min in 0.5.3). Release 0.5.7 works around the call an AMD graphics driver refused (not yet confirmed on an AMD card), checks memory before making a phone, and fixes Mute, quiet sound and location. Release 0.5.6 made apps open about 7–9% sooner on the test machine. Release 0.5.5 fixed a start failure on some PCs and says why when the emulator stops. Release 0.5.4 made a folded iPhone Duo's window half as wide. Release 0.5.3 added the iPhone Duo and a list of phones.
Release 0.5.2 added game controls, rotation and multi-touch. Release 0.5.1 starts on processors with fewer than eight usable threads.
Release 0.5.0 stopped the window from freezing while iOS is busy and added Pause. Release 0.4.1 left Auto-lock as iOS has it. Release 0.4.0 (2026-12-07) added a separate `vphone-make` WSL environment,
prebuilt tools and phone export/import. Your own Linux distributions need no
setup. See [Make a phone folder](phone-folder.md) for requirements and the
[changelog](https://github.com/atomsprout/vphone-windows/blob/main/CHANGELOG.md) for verification. Opening an exported phone on
a second PC remains unverified.

## Your setup path

1. Check [Requirements](requirements.md).
2. [Install](install.md) the Windows app.
3. Read [Why there is no ready-made phone](why-no-phone-image.md).
4. [Make a phone folder](phone-folder.md).
5. Follow [First start](first-start.md).
6. Learn [Daily use](daily-use.md).
7. [Install apps](install-apps.md).

```mermaid
flowchart TD
    A[Requirements] --> B[Install]
    B --> C[Why no phone image]
    C --> D[Make phone folder]
    D --> E[First start]
    E --> F[Daily use]
    F --> G[Install apps]
```

Use [Troubleshooting](troubleshooting.md) when a step fails and the [FAQ](faq.md) for common questions.
