---
title: Install
---

Install the Windows emulator first, then make or choose a separate **phone folder** containing iOS. Check [Requirements](requirements.md) before downloading.

## Install the Windows app

1. Open the [latest release](https://github.com/atomsprout/vphone-windows/releases/latest).
2. Download `vphone-windows-<version>-setup.exe`.
3. Run it. The installer is not code-signed. If SmartScreen warns, choose **More info**, then **Run anyway**. If Microsoft Defender removes it, see [Defender removes the installer](troubleshooting.md#defender-removes-the-installer).
4. Read the welcome and licence pages. The welcome page explains that the emulator does not include iOS.
5. On the directory page, use the default `%LOCALAPPDATA%\Programs\vphone-windows` or choose another directory. Installation is for the current user and needs no administrator rights.
6. Let installation finish. The finish page offers to open the README about making the phone image.

The Start menu has a **vphone-windows** folder:

| Shortcut | Purpose |
|---|---|
| vphone-windows | Start the app |
| Phones | Show the list of phones: start, make, add or remove one |
| README | Open the installed README |
| Uninstall | Remove the installed emulator |

## First start

Read [Why there is no ready-made phone](why-no-phone-image.md), then [Make a phone folder](phone-folder.md). The first-start page offers **Make an iPhone 16**, **Make an iPhone Duo**, **Make an iPad mini**, **Choose phone folder...** and
**Open an exported phone...**. The maker creates its own `vphone-make` Ubuntu
environment and uses prebuilt tools; your own distributions need no setup.
See [Move to another PC](move-to-another-pc.md) for moving your own phone.

Choose the folder containing `Disk.img` directly, together with `nvram.bin`, `ecid` and `config.plist`. The app remembers it. You can add more phones later; see [Daily use](daily-use.md#shut-down-and-change-phones). Follow [First start](first-start.md) for checks and boot behavior.

## Portable folder

Packaging also produces a self-contained `dist/vphone-windows` folder with QEMU, its DLLs and the launcher. It runs without MSYS2. Keep its contents together and run `vphone.cmd` from it. It still needs a separate phone folder. The repository documents this packaging output; it does not establish a separate portable archive as a release download.

## Update

Shut down with **Phone > Shut down** before updating. Download the newer setup executable and install it into the same directory. The installer reuses the recorded installation directory. Its install section clears the old `bin`, `share`, `licenses` and `docs` directories before copying the new package.

Keep your phone folder separate from the installed emulator. Updating the emulator does not make a new phone. **Help > Check for updates** checks GitHub's public release list; download and run the installer yourself.

What an update does and does not touch:

| Part | On update |
|---|---|
| The app (emulator, launcher, menus) | Replaced by the installer. No uninstall first. |
| Your phone folder | Not touched. iOS, installed apps and data stay; the phone is not made again. Start it as before. |
| The maker's tools in WSL | Only used when a phone is made. When a release brings new ones, the maker downloads them the next time it runs. |
| The list of phones the app remembers | Kept. |

There is no automatic update: the app only says that a newer version exists. A phone made with an older version starts with a newer app; on 2026-12-10 an iPhone 16 made with 0.5.11 was started with 0.5.15 on the test machine and reached the Home Screen. Going back to an older app with the same phone folder was not tested.

## Uninstall

Shut down the phone, then use the **Uninstall** Start-menu shortcut or the Windows installed-app entry. The uninstaller removes installed files, shortcuts and the remembered list of phones. It leaves your separate phone folder alone. Keep that folder if you want to use the phone again. The maker's `vphone-make`
environment is separate too; use its removal checkbox or `-RemoveDistro` after
a successful maker run to remove it. See [Make a phone folder](phone-folder.md).
