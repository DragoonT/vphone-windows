---
title: Make a phone folder
---

Read [Why there is no ready-made phone](why-no-phone-image.md) before starting.

Since 0.6.0 this happens on Windows alone. The app downloads Apple's firmware, installs iOS from it on a disk
image in the emulator, and changes it so that it runs there. WSL, Ubuntu or developer tools are not needed.
The way in WSL that 0.5.71 and before used is still there; see [Make it in WSL](#make-it-in-wsl).

## How long it takes

From an installed app to a usable phone, on the test PC (i9-14900F, NVMe drive, about 13 MB/s from Apple's
servers), with 0.6.0:

| | iPhone 16 | iPhone Duo | iPad mini |
|---|---|---|---|
| Download the firmware, about 13.5 GB | 17 min | 17 min | 16 min |
| Prepare it, install iOS and set it up | 15 minutes | 19 minutes | 15 minutes |
| First start | 8 minutes | 8 minutes | 8 minutes |
| **Together** | **about 40 min** | **about 45 min** | **about 40 min** |

The rows below the download are one run each on 2026-12-24 and 25; the first start counts until the setup assistant is skipped. The download depends on your connection:
13.5 GB take about 18 minutes at 100 Mbit/s and 36 at 50. A slower processor or drive takes longer; no other
PC was timed.

## Use the button

Open the app and click **Make an iPhone 16**, **Make an iPhone Duo** or **Make an iPad mini** (see
[which phone](#which-phone)). The **Make a phone folder** window opens and starts at once in the
default folder, unless its check of the PC names a problem; then it waits, and you can choose
another folder and click **Start**. If you already have a phone, use **Make a phone...** under
**Phones** in the Start menu: there you choose the phone and an empty folder and click **Start** yourself.
The default folder is `%LOCALAPPDATA%\vphone-windows\phone`, or `iphone-duo` or `ipad-mini` there. When the phone is
made, the app selects it and starts it.

What it needs while it works:

- **Free space:** 60 GiB on the drive of the phone's folder and about 14 GiB for the downloads, which go into the folder
  `vphone-make-files` beside it. On the test PC the folder of an unfinished iPhone Duo held 55 GB. The finished phone uses about 20 GB at first and can grow to 64.
- **Memory:** 10 GB that Windows can still give out, 8 of them for the phone being made. Shut down a running phone first.
- **The internet**, for these files, each checked against a known SHA-256:

| File | Size | From |
|---|---|---|
| The phone's firmware | 11.8 to 12.7 GB | Apple |
| cloudOS 26.4, for the graphics driver and the boot files of Apple's virtual phone | 1.2 GB | Apple |
| vphone-cli 2.17.1 and 2.20.0, for the open boot ROMs and the parts that go inside the phone | 91 MB | GitHub (Lakr233/vphone-cli) |
| `ssh.tar.gz`, the tools of the helper system that changes iOS | 12 MB | GitHub (verygenericname/sshtars) |

If this PC cannot reach one of them, the maker names the address and where to put the file.

Before a creation starts, the box at the bottom says what this PC is, one line each for the
processor, memory, graphics card, free space and the Windows system drive, marked **OK**,
**Note** or **Problem**. The system drive's line asks for 20 GiB free there even when the phone is
on another drive, because Windows' paging file is there by default; 20 is a
round figure, not a measurement. It is
information: the maker has its own rules and stops with a reason where it must.

While it works, the box lists the creation's parts: **Done** with the time each took, **Now** with
the minutes so far and the test machine's time for that part, and the parts to come with the test
machine's time. **Show log** puts the maker's log in the box, and **Show steps** brings the list back. The line above says about
how long is left, for example **Part 6 of 8: Install iOS. 5 min so far. About 15 min left on a PC like the test PC.**
That is the test machine's time for the parts to come. It is not fitted to your PC; a part that runs a quarter over says
**This part is taking longer than on the test PC**. The download is not in the estimate.

**Cancel** stops the work; start again with the same folder to go on. The app remembers a creation that did not finish:
the next time it opens, the first page offers **Continue making it**. Downloads go on where they stopped, and finished
parts are kept, with one exception: when **Set iOS up** was cut short, iOS is installed again on a blank disk first,
because that part changes the disk. The unfinished phone is in the folder `.make` inside the one you chose.

**Delete the downloaded firmware afterwards** removes the downloads when the phone is made. Without it they stay for the
next phone. You can also delete the folder `vphone-make-files` yourself at any time no phone is being made.

The phone folder's path can be at most 110 characters long.

What the maker checked and changed is told in [How it works](../how-it-works.md#phone-folder-creation).

## Which phone

| | iPhone 16 | iPhone Duo | iPad mini |
|---|---|---|---|
| Apple's model | iPhone17,3 | iPhone19,4 | iPad16,1 (A17 Pro) |
| iOS | 27.0.1 (24A446) | 27.1 (24A94425) | iPadOS 27.0.1 (24A446) |
| Picture | 860 x 1864 (2x) | 1398 x 2034 (3x) | 1488 x 2266 (2x) |
| Firmware from Apple | 12.3 GB | 12.7 GB | 11.8 GB |
| State | What this project is tested with | Start, touch, folding and apps tested | 46 of 49 apps drew their screen (2026-12-11, one made with older tools) |
| Time to make it, without downloads (test machine, 0.6.0) | 15 minutes | 19 minutes | 15 minutes |
| Speed | See [benchmarks](../benchmarks.md) | Slower, above all in the first five minutes after a start | Not measured |

Using the iPad mini by hand in the window (mouse, the Rotate items, landscape apps) was not checked.

All three run on the same virtual hardware; the choice decides which iOS is installed and the screen. A
phone cannot be turned into another one later, but you can make all of them. Each further one reuses the
downloads they share. A second phone of the same model is made faster by
[copying the first](daily-use.md#a-second-phone-from-one-you-have). The iPhone Duo stays at 3x: at 2x its Home Screen
mishandles touch.

## Make it in WSL

This is how the app made phones up to 0.5.71. It takes longer and needs more space, and it is kept in case the other way
does not work on your PC. Tick **Make it in WSL instead** in the **Make a phone folder** window, or use `-Wsl` with
`vphone-make.ps1`.

Install WSL2 if it is missing. In an administrator PowerShell, run:

```powershell
wsl --install --no-distribution
```

Restart Windows, open the window, tick the box and click **Start**. The maker creates its own Ubuntu
26.04 environment named `vphone-make`; you do not need to set up Ubuntu yourself.
It does not install packages into or remove your own Linux distributions.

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

Select **Remove the build environment afterwards (frees about 60 GB)** to remove
`vphone-make` after a successful copy. The command-line equivalent is
`-RemoveDistro`. Without it, the environment and its downloads remain for reuse.
Removal deletes that environment's tools, firmware cache and working phone;
the Windows phone copy remains. Removal is not performed after a failed run.

### How long it took

With 0.5.67's tools an iPhone 16 took about 50 minutes on the test PC and an iPhone Duo about 55, with the downloads, the
copy to Windows and the first start.

Without the downloads, the same PC needed for an iPhone 16: 62 minutes with 0.5.11, 56 with 0.5.64, 33 with 0.5.65,
22 to 23 since 0.5.66. An iPhone Duo: 3 h 58 min with 0.5.3, 1 h 28 min with 0.5.11, 48 minutes with 0.5.66, 28 since
0.5.67. What made the difference:

- iOS's two large system images, and an iPhone Duo's 4 GB of changed system cache, go in over a virtual disk. If that
  fails, the maker says so and copies them over the emulated USB cable, which takes about 25 minutes more.
- The graphics driver is read straight from the cloudOS image, in 8 seconds. Before 0.5.64 that was a whole
  installation of cloudOS on a temporary phone.
- A phone made from 0.5.64 on leaves out drawing the launch images of all apps at the first start: one method
  of `SpringBoard.migrator` in the phone's system is changed, and the original is kept beside it as
  `SpringBoard.bak`.

The environment used 45 GB after one phone (2026-12-07).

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

### A phone that was made before

The build environment keeps each phone it has made. If you start the maker again for the same model
and the environment still has a finished one, it does not make a new phone: it copies the one it has,
which takes a few minutes. From 0.5.12 the window says so when it is done, with the date that phone
was made: **A phone of this model was made here on DATE; it is copied, not made again.** To get a new
one instead, choose a new empty folder and tick **Install iOS again**.

### Install iOS again

**Install iOS again** repeats only the part after the firmware was prepared, on a blank disk. Use it when
a phone made here [stops in recovery mode](troubleshooting.md#recovery-mode). It needs the build
environment of the first run and a new empty folder. The command-line equivalent is `-Reinstall`.
With 0.5.3 this took about 1 h 40 min for an iPhone 16 on the test machine; it was not timed since.

### Manual steps

This alternative builds tools in a distribution you manage. There are three stages: install WSL2, run `setup.sh` (builds the tools), run `create-vm.sh`
(downloads the firmware and builds the phone).

#### 1. Install WSL2 with Ubuntu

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

#### 2. Build the tools: `setup.sh`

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

#### 3. Build the phone: `create-vm.sh`

```bash
./setup/create-vm.sh --device iPhone17,3 --ios 27.0.1 --scale 2 --name ios27 --no-first-boot
```

This downloads the firmware, restores it onto a disk image and patches it. `--no-first-boot`
leaves the first start to Windows. Allow an hour or two. iPhone17,3 with iOS 27.0.1 is the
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

### Copy the phone folder to Windows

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

Open **vphone-windows** and choose the Windows folder with `Disk.img` directly inside. The maker selects it by itself when it is done. See [First start](first-start.md) and [Daily use](daily-use.md).
