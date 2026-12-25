---
title: First start
---

You need the installed emulator and a complete Windows phone folder. If you have not made one, follow [Make a phone folder](phone-folder.md).

## Choose the folder

1. Open **vphone-windows** from the Start menu.
2. The page titled **vphone-windows: choose your phone folder** explains that the emulator does not include iOS. It offers **Open the step-by-step guide**, a link to the tested Apple firmware, **Make an iPhone 16**, **Make an iPhone Duo**, **Make an iPad mini**, **Choose phone folder...**, **Open an exported phone...** and **Close**. If a creation was started and did not finish, the page says so and also has **Continue making it**.
3. Click **Choose phone folder...**. Pick the folder containing `Disk.img` directly, rather than its parent. If the disk is `C:\vphone\ios27\Disk.img`, choose `C:\vphone\ios27`.
4. The app checks for `Disk.img`, `nvram.bin`, `ecid` and `config.plist`. If anything is absent, it says **That folder is not a phone folder: it has no ...** and lists the missing files. Choose the correct folder or complete the copy.

Keep the whole folder together, including `SEPStorage` and the boot ROMs. The four-file check does not replace keeping all the files produced during creation.

The app remembers your phones in `%APPDATA%\vphone-windows\phones.txt` and the last one used in `vm-folder.txt` beside it. Use **Phones** from the Start menu to see, add or change them later.

To move your own phone from another PC, choose **Open an exported phone...**,
then select its ZIP and an empty folder. See [Move to another PC](move-to-another-pc.md).
The archive contains Apple software and personal data; do not share or publish it.

## Wait for iOS

A newly made phone has not started yet. Its first start happens on Windows.
The window waits for iOS to prepare its data and shows
**First start: iOS is preparing its data (N of about 7 min)**. Let it finish. N counts from the
start of the emulator; 7 minutes is what the whole first start took on the test machine (a phone made
with 0.5.64, 2026-12-23), and a PC with fewer performance cores takes longer. A phone made before
0.5.64 took about 10 minutes that day: iOS also drew the launch images of all its apps ahead.
It then skips the setup assistant and unlocks. The status is **First start finished**.

If the bar under the Apple logo has not moved for ten minutes and the emulator uses almost no processor time (Task Manager,
`qemu-system-aarch64.exe`), iOS waits for something that does not come. Choose **Phone > Shut down** and start the phone
again: it goes on preparing its data. It was seen once in 11 first starts with 0.6.0; the cause is not known.

If the status changes to **First start: iOS is running very slowly on this PC (a disk write waited
N s). This can take hours** (from the version after 0.5.11; 0.5.11 itself says "the drive of this
phone folder is slow", which names a cause that is not always the right one), iOS's own log shows
single writes to its disk waiting three seconds or more. The phone is not stuck. The one known cause,
more guest CPUs than the PC has performance cores, is fixed in 0.5.12; see
[Troubleshooting](troubleshooting.md).

Like a real iPhone, a new phone locks itself after a minute without input and its screen goes dark.
The status bar then says **Locked: press Ctrl+H to unlock**. To keep the screen on, choose
**Phone > Auto-lock > Never** once; it stays after a restart. iOS has the same setting under
Settings > Display & Brightness > Auto-Lock; go back one page after
choosing, or the choice is not saved.

An iPhone Duo's first start took about 8 minutes (0.5.67, 2026-12-24). App icons can stay grey squares for the first minutes.

On later starts, the window has a menu bar above the phone picture and a status bar below it.
It says **iOS is starting (about a minute)**. The previously tested phone reaches the lock
screen in about a minute; this is not a timing for a new phone's data preparation.
The launcher waits for the control daemon, sets the clock and unlocks; the status becomes **Ready**.

If the phone is locked later, **Phone > Home** unlocks it. **Phone > Lock / Wake** locks or wakes it. The first minutes after boot are slower while iOS background work settles.

**Phone** contains phone controls, app installation and shutdown. **View** changes the displayed size. **Help** opens project resources and checks for updates. The status bar shows action results, install progress, failure reasons and zoom. A newer release can appear as a **Version X is available** link.

If the picture stays black for more than a few minutes, inspect `qemu.err.log` and `serial.log` in the phone folder and follow [Troubleshooting](troubleshooting.md). A GPU or driver without `VK_EXT_external_memory_host` is the documented usual cause. If the app says **already running**, shut down the existing phone first.

Continue with [Daily use](daily-use.md) for every menu, shortcuts and shutdown.
