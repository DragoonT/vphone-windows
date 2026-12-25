---
title: Move to another PC
---

If you already have a phone on one PC, you do not have to make it again on the next one. Export it
to a single ZIP file, copy that file, and open it on the other PC. The other PC needs no WSL.

:::note What was tested
Export and import were tested on one PC only (i9-14900F, NVIDIA, Windows 11, 2026-12-07), with the
command-line script: the imported phone started to the home screen. The buttons below run the same
script but were not clicked by hand, and opening a phone on a second PC remains unverified.
:::

## Before you start

The other PC needs:

- Windows 11 x64, 16 GB of memory or more, and an NVIDIA graphics card. Windows 10 and AMD or Intel
  graphics are untested. See [Requirements](requirements.md).
- About 85 GB free: the import checks for the phone's full size (a little over 64 GB), and the ZIP
  needs its own space. The imported phone takes less than that; the test phone used 19 GB.

You also need a way to move a large file. The test phone's ZIP was 13 GB; yours grows with what is
on the phone. A USB drive must be formatted as exFAT or NTFS, because FAT32 cannot hold a file this large.

## 1. Export on the old PC

1. Open **vphone-windows** and choose **Phone > Export phone...**.
2. Choose a new ZIP file name. An existing file is not overwritten.
3. Wait until it finishes. The app shuts the phone down first. The test phone took 7 minutes.

The phone on the old PC stays where it is.

To export from a command line instead, shut the phone down and run this in the install folder
(`%LOCALAPPDATA%\Programs\vphone-windows`):

```powershell
.\vphone.cmd -VM D:\path\to\phone -Export D:\phone.zip
```

## 2. Copy the file

Copy the ZIP to the other PC with an external drive or over your own network.

The ZIP contains Apple software and your personal data. Move it only between your own PCs. Do not
share or publish it; see [Why there is no ready-made phone](why-no-phone-image.md).

## 3. Open it on the new PC

1. Download and run the installer from the
   [latest release](https://github.com/atomsprout/vphone-windows/releases/latest). It is not signed,
   so Windows may show a warning; see [Install](install.md).
2. Open **vphone-windows** from the Start menu and click **Open an exported phone...**.
   If another phone opens instead, run **Phones** from the Start menu and start the new one.
3. Select the ZIP, then a new empty folder on an NTFS drive. The test import took about 4 minutes.
4. Start the phone. The test phone showed the home screen after about a minute.

When the phone works, you can delete the ZIP.

## If it does not work

- **Not enough free space for the uncompressed phone:** choose a folder on a drive with more room.
- **The window stays black or closes:** see [Troubleshooting](troubleshooting.md).
- Please [open an issue](https://github.com/atomsprout/vphone-windows/issues) with the PC's graphics
  card and Windows version, also when it works. Do not attach the ZIP or files from the phone folder.

## No phone to move?

Make one on the new PC with **Make an iPhone 16**, **Make an iPhone Duo** or **Make an iPad mini** on the first page. That needs about 75 GiB free and about 40 minutes on a PC like the test PC, with the downloads;
see [Make a phone folder](phone-folder.md).
