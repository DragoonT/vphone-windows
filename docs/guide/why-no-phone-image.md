---
title: Why there is no ready-made phone
---

The project provides a Windows installer for the emulator and its own tools. It does not provide a ready-made **phone folder** or disk image containing iOS.

## The installer and the phone are separate

A phone folder contains Apple's iOS and firmware. Those are Apple's copyrighted software, and this project has no right to redistribute them. That is why there is no phone-folder download, and why no Apple software is included in the repository or installer.

This is the project's reasoning, not legal advice. The [Licensing](../LICENSING.md) page explains the licences of the emulator and tools. The repository's [legal and DRM research](https://github.com/atomsprout/vphone-windows/blob/main/docs/research-legal-and-drm.md) records further discussion and its uncertainties; it does not establish permission to run iOS in every situation.

## Your machine makes the phone

Instead, your own machine downloads the firmware directly from Apple's servers. The phone-creation script fetches the two files used by the tested configuration:

| File | Size | Use |
|---|---|---|
| iPhone17,3 iOS 27.0.1 (24A446) restore firmware | 12.3 GB | The iPhone system firmware |
| or iPhone19,4 iOS 27.1 (24A94425), for an iPhone Duo | 12.7 GB | The same, for that phone |
| or iPad16,1 iPadOS 27.0.1 (24A446), for an iPad mini | 11.8 GB | The same, for the iPad |
| cloudOS 26.4 firmware | 1.2 GB | Source of the graphics driver |

The [phone-folder guide](phone-folder.md) gives the Apple download links and commands. The script downloads the files itself, installs iOS on a disk image and changes it so that it runs in the emulator.

## What this means for you

The button downloads the firmware from Apple, about 13.5 GB, and makes the phone from it on your PC. Nothing in the
installer comes from Apple. Allow about 75 GiB free meanwhile. See [Requirements](requirements.md).

**Phone > Export phone...** lets you move your own phone to another PC, where
**Open an exported phone...** imports it. Exports contain Apple software and
personal data: they must not be shared or published. Second-PC use remains
unverified. See [Move to another PC](move-to-another-pc.md).

Keep the resulting phone folder private. Please do not share built phone folders or ask other people for them in issues or Discord. Point people to [Make a phone folder](phone-folder.md) so they can build their own from Apple's downloads.

This separation also applies to apps: App Store packages are protected by FairPlay, and this project does not remove that protection. See [Install apps](install-apps.md) for the supported unencrypted packages.
