---
title: Make a phone folder
---

Read [Why there is no ready-made phone](why-no-phone-image.md) before starting.

This is done in WSL2 with
[vphone-linux](https://github.com/atomsprout/vphone-windows/tree/main/vphone-linux), kept in this project's `vphone-linux` folder, which restores Apple's firmware
onto a disk image and patches it to boot in the emulator.

## Use the button

Install WSL2 if it is missing. In an administrator PowerShell, run:

```powershell
wsl --install --no-distribution
```

Restart Windows. Open the app and click **Make an iPhone 16**, **Make an iPhone Duo** or **Make an iPad mini** (see
[which phone](#which-phone)). The **Make a phone folder** window opens and starts at once in the
default destination, unless its check of the PC names a problem; then it waits, and you can choose
another folder and click **Start**. If you already have a phone, use **Make a phone...** under
**Phones** in the Start menu: there you choose the phone and an empty Windows destination and click
**Start** yourself. The maker creates its own Ubuntu
26.04 environment named `vphone-make`; you do not need to set up Ubuntu yourself.
It does not install packages into or remove your own Linux distributions.
The default destination is `%LOCALAPPDATA%\vphone-windows\phone`, or `iphone-duo` there for an iPhone Duo.

The default path uses a prebuilt tools archive for Ubuntu 26.04 x86-64. Nothing
is compiled when a matching APFS module is included. The archive includes modules
for WSL kernels 6.18.58.1, 6.18.54.1, 6.18.33.2, 6.6.114.1 and 6.6.87.2
(`-microsoft-standard-WSL2`). For another kernel, setup builds a matching module.
The archive contains no Apple software. It is made by
[`setup/prebuilt.sh`](https://github.com/atomsprout/vphone-windows/blob/main/vphone-linux/setup/prebuilt.sh)
in that folder. Firmware is downloaded and processed on your machine.

Since 0.5.43 the maker also downloads vphone-cli 2.20.0's release package (47 MB) once from
upstream's GitHub release page, checks its SHA-256, and uses the parts of it that go inside the
phone (vphoned, the launchd hook, SystemHook and the libraries beside them). With them, tweaks
load without **Phone > Jailbreak > Fix tweak signatures**. The boot ROMs stay vphone-cli
2.17.1's. The manual route below, run without the window, still uses 2.17.1's parts.

Allow 150 GiB free on one drive while making the phone: 80 GiB for the new WSL
environment and 70 GiB for the Windows destination. `-WslFolder` can put the
environment on another drive; each drive then needs its own allowance.
Firmware downloads total about 13.5 GB, plus Ubuntu and tools. The disk has a
64 GB logical size; sparse storage uses space for its written blocks.

Before a creation starts, the box at the bottom says what this PC is, one line each for the
processor, memory, graphics card, free space, the Windows system drive and WSL, marked **OK**,
**Note** or **Problem**. The system drive's line asks for 20 GiB free there even when the phone is
on another drive, because Windows' paging file and WSL's swap file are there by default; 20 is a
round figure, not a measurement. It is
information: the maker has its own rules and stops with a reason where it must. The same lines go
into the maker's log (`PROGRESS PC: ...`), so a report has them.

While it works, the box lists the creation's parts: **Done** with the time each took, **Now** with
the minutes so far and the test machine's time for that part, and the parts to come with the test
machine's time. A bar above it shows the share of the estimated time that is behind; it does not
move during the preparing steps and the download, which have no estimate. **Show log** puts the
maker's log in the box, and **Show steps** brings the list back. The line above the box says where it is and about how long is left, for example
**Step 5 of 6, part 7 of 9: Install iOS. 5 min so far. About 20 min left on a PC like the test
PC.** The nine parts are the ones the log names: checking the tools, laying out the folder, the
firmware download, the graphics driver, unpacking, changing the boot files, installing iOS, setting
iOS up, and the copy to Windows. The time left is the test machine's time for the parts to come
(iPhone 16, one creation on 2026-12-23 with the tools of 0.5.66: installing 12 minutes, setting up 5; an
iPhone Duo on 2026-12-24 with those of 0.5.67: 13 and 8). It is not fitted to your PC, so on a slower PC
the real time is longer; a part that runs a quarter over says **This part is taking longer than on
the test PC**. The firmware download is not in the estimate.

**Cancel** stops the work; start again with the same
destination to resume completed steps. The app remembers a creation that did not finish (stopped,
failed, or cut short by a restart of Windows): the next time it opens, the first page says so and
offers **Continue making it**, and the creation window opens with that phone and folder. What was
downloaded and the steps that finished are kept. Checked on the test machine by ending the maker
and WSL in the middle of a creation, not by restarting Windows. After copying and checking, the app
selects and remembers the phone folder. The first boot happens on Windows.

Select **Remove the build environment afterwards (frees about 60 GB)** to remove
`vphone-make` after a successful copy. The command-line equivalent is
`-RemoveDistro`. Without it, the environment and its downloads remain for reuse.
Removal deletes that environment's tools, firmware cache and working phone;
the Windows phone copy remains. Removal is not performed after a failed run.

On 2026-12-07, on one machine (i9-14900F, NVIDIA, Windows 11, WSL2 kernel 6.18.58.1), the
maker made a phone from nothing in one uninterrupted run of about 2 hours 11 minutes, with no
compiling:

| Step | Time |
|---|---|
| Create the `vphone-make` environment | about 1 minute |
| Unpack the tools, install packages | 47 seconds (about 20 minutes when compiling) |
| Download the firmware, restore and patch | 2 h 06 min 52 s |
| Copy to Windows (28 GB) and check | 2 min 53 s |

The first start on Windows then took about 13 minutes. The download time depends on your
connection. The tools archive was given as a local file in this run; in a separate test
downloading it took 1 min 46 s. The environment used 45 GB.

With 0.5.67 on the same PC (2026-12-24, firmware already downloaded) making an iPhone Duo took 28 minutes,
13 of them installing iOS and 8 setting it up.

With 0.5.66 on the same PC (2026-12-23, iPhone 16, firmware already downloaded) making the phone took
22 minutes: installing iOS 12, setting it up 5, the copy to Windows 4. The first start took 7.

With 0.5.65 on the same PC (2026-12-23, iPhone 16, firmware already downloaded) making the phone took
33 minutes: installing iOS 19, setting it up 8, the copy to Windows about 3. iOS's two large system
images go in over a virtual disk; if that fails, the maker copies them over the emulated USB cable,
which takes about 25 minutes more.

With 0.5.64 on the same PC (2026-12-23, iPhone 16, firmware already downloaded) making the phone took
56 minutes, and the first start 7 minutes. Getting the graphics driver took 8 seconds of that; before
0.5.64 it was a whole installation of cloudOS on a temporary phone, about 6 minutes there. A phone made
from 0.5.64 on also leaves out drawing the launch images of all apps at the first start: one method
of `SpringBoard.migrator` in the phone's system is changed, and the original is kept beside it as
`SpringBoard.bak`.

What was verified for 0.4.0 is in the [changelog](https://github.com/atomsprout/vphone-windows/blob/main/CHANGELOG.md).
Second-PC use, AMD/Intel GPUs, other CPUs and Windows 10 remain unverified.
The four non-current APFS modules were built but not loaded.

For source builds, use `app\vphone-make.ps1 -Build`. `-Tools` selects a local
archive. `-Distro NAME` explicitly uses an existing Ubuntu 25.04 or later WSL2
distribution, with at least 100 GiB free in its Linux filesystem and 70 GiB at
the Windows destination. The prebuilt path requires Ubuntu 26.04 x86-64;
other supported environments compile tools. With `-Distro`, the maker grants
temporary password-free sudo for the run and removes its grant afterwards;
`-RemoveDistro` does not remove that distribution. See [Command line](../command-line.md).

WSL2 distributions share one kernel and network. Before creation and copying,
the maker stops this project's leftover `usbip-autoattach.sh` and
`usbmuxd-32k` helpers in all running distributions. Other distribution contents
are left alone by the default path; these shared USB helpers are the exception.

## Which phone

| | iPhone 16 | iPhone Duo | iPad mini |
|---|---|---|---|
| Apple's model | iPhone17,3 | iPhone19,4 | iPad16,1 (A17 Pro) |
| iOS | 27.0.1 (24A446) | 27.1 (24A94425) | iPadOS 27.0.1 (24A446) |
| Picture | 860 x 1864 (2x) | 1398 x 2034 (3x) | 1488 x 2266 (2x) |
| Firmware from Apple | 12.3 GB | 12.7 GB | 11.8 GB |
| State | What this project is tested with | New in 0.5.3: start, touch and folding tested | New in 0.5.20: made once; Home Screen, Settings, one app |
| Time to make it (test machine) | 62 min without downloads (0.5.11); about 2 h 10 min with downloads (0.4.0) | 1 h 28 min without downloads (0.5.11, through the maker); about 1 h 53 min, added from two runs (0.5.10; 2 h 32 min in 0.5.8, 3 h 58 min in 0.5.3) | |
| Speed | See [benchmarks](../benchmarks.md) | Slower, above all in the first five minutes after a start | Not measured |

The iPad mini's row for the time to make it is empty on purpose: one creation on 2026-12-11 took
18 minutes to install and 29 minutes to set up, without the downloads, and its first try stopped
making progress in the setting-up part and was started again. From 0.5.22 it has a button on the first page like the other two. Using it by hand in the window (mouse, the Rotate items, landscape apps) was
not checked.

All three run on the same virtual hardware; the choice decides which iOS is installed and the screen. A
phone cannot be turned into another one later, but you can make all of them. Each further one reuses the
build environment, the tools and the cloudOS download, and needs 60 GiB more in the environment and
70 GiB at its destination while it is made. The iPhone Duo stays at 3x: at 2x its Home Screen
mishandles touch.

## A phone that was made before

The build environment keeps each phone it has made. If you start the maker again for the same model
and the environment still has a finished one, it does not make a new phone: it copies the one it has,
which takes a few minutes. From 0.5.12 the window says so when it is done, with the date that phone
was made: **A phone of this model was made here on DATE; it is copied, not made again.** To get a new
one instead, choose a new empty folder and tick **Install iOS again**.

## Install iOS again

**Install iOS again** repeats only the part after the firmware was prepared, on a blank disk. Use it when
a phone made here [stops in recovery mode](troubleshooting.md#recovery-mode). It needs the build
environment of the first run and a new empty folder. The command-line equivalent is `-Reinstall`.
On the test machine this took about 1 h 40 min for an iPhone 16 with 0.5.3 (2026-12-08, from the command
line), and the phone started.

## Manual steps

This alternative builds tools in a distribution you manage. There are three stages: install WSL2, run `setup.sh` (builds the tools), run `create-vm.sh`
(downloads the firmware and builds the phone).

### 1. Install WSL2 with Ubuntu

In an administrator PowerShell, install Ubuntu 25.04 or later (24.04 is too old), then restart:

```powershell
wsl --install -d Ubuntu
```

Open **Ubuntu** from the Start menu and create your Linux user when asked. Check what you have:

```bash
lsb_release -ds
```

```bash
uname -r
```

```bash
df -h ~
```

You need about 100 GiB free. Keep everything in the Linux home directory (`~`), not under
`/mnt/c`: building on a Windows drive from WSL is many times slower.

### 2. Build the tools: `setup.sh`

```bash
git clone --depth 1 https://github.com/atomsprout/vphone-windows.git ~/vphone-windows-src
```

```bash
cd ~/vphone-windows-src/vphone-linux
```

```bash
./setup/setup.sh
```

Do not run it with `sudo`; it asks for your Linux password when it installs packages. Add `-y`
to skip its questions. It prints a `==>` line as each part starts.

It is safe to run `./setup/setup.sh` again: finished parts are skipped. To check the result:

```bash
ls -l OpenAVB/OpenAVB.bin OpenSEP/OpenSEP.bin
```

```bash
modinfo -F vermagic .build/linux-apfs-rw/apfs.ko
```

The last line must start with the same version as `uname -r`. In the 2026-12-06 tools-only run,
`apfs.ko` was built against Microsoft's kernel source and loaded into the running kernel;
both boot ROMs were present.

:::note If you see "No targets specified and no makefile found"
This happens with the original vphone-linux on recent WSL kernels, at
`Building linux-apfs-rw`, followed by `WARN missing: .../OpenAVB.bin` and
`ERROR step sanity failed` from `create-vm.sh`. This project's copy above fixes it. See
[Troubleshooting](troubleshooting.md#setupsh-stops-with-no-targets-specified-and-no-makefile-found).
:::

### 3. Build the phone: `create-vm.sh`

```bash
./setup/create-vm.sh --device iPhone17,3 --ios 27.0.1 --scale 2 --name ios27 --no-first-boot
```

This downloads the firmware, restores it onto a disk image and patches it. `--no-first-boot`
leaves the first start to Windows. Allow a few hours. iPhone17,3 with iOS 27.0.1 is the
combination this project is tested with. If it stops, fix what it reports and run the same
command again: it resumes at the failed step. Downloads are retried and resumed.
Restore is tried up to three times; a failure reported by the device
stops that attempt instead of hanging.

If either script fails in a way not covered here, its own
[README](https://github.com/atomsprout/vphone-windows/tree/main/vphone-linux#readme) is the place to look.

The firmware comes straight from Apple's servers. `create-vm.sh` fetches these two files itself
(about 13.5 GB together) and keeps them in `~/.cache/vphone`; the addresses are here so you can
see exactly what is downloaded:

- iPhone firmware, iPhone17,3, iOS 27.0.1 (24A446), 12.3 GB:
  [Firmware download](https://updates.cdn-apple.com/2026FallFCS/38dca0ee-bb5d-4132-ad13-62d57bcd6d32/iPhone17,3_27.0.1_24A446_Restore.ipsw)
- cloudOS 26.4, 1.2 GB (the graphics driver is taken from it):
  [Firmware download](https://updates.cdn-apple.com/private-cloud-compute/c0ecdb4b310cf5239ab2b248dd3098eec297dc5aa3bbe6ada27273262b0b8b64)

There is no ready-made phone folder to download: it would contain Apple's iOS, which this
project may not redistribute.

## Copy the phone folder to Windows

With `--no-first-boot`, creation leaves the phone stopped. If you started it manually in
WSL2, stop it before copying (see the vphone-linux README). Copy to a Windows drive, for example:

```bash
mkdir -p /mnt/c/vphone
```

```bash
cp -r --sparse=always ~/vphone-setup-work/devices/ios27 /mnt/c/vphone/
```

The folder holds `Disk.img` (64 GB logical size), `nvram.bin`, `ecid`,
`config.plist`, `SEPStorage` and the boot ROMs. Keep them together.

The maker keeps Disk.img sparse on Windows: only the used part takes space. Its copy check
compares nvram.bin, ecid and config.plist completely, checks the disk size and compares
256 sampled 1 MB places across the disk. It does not compare the entire disk image.
The manual copy above does not run this check.

## Open the phone

Open **vphone-windows** and choose the Windows folder with `Disk.img` directly inside. The button selects it automatically when finished. See [First start](first-start.md) and [Daily use](daily-use.md).
