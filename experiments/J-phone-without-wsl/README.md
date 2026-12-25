# A phone made on Windows, without WSL

The trial of 2026-12-24 that puts [H](../H-restore-on-windows) and [I](../I-vphone-cli-on-windows) together: from Apple's two
firmware files to a phone that starts, with programs that run on Windows. The results are in
[the no-WSL notes](../../docs/research-no-wsl.md). It is a trial, not the maker: paths are set by hand, nothing is downloaded or checked, and
a run that stops is started again from the beginning of a step.

| File | What it does |
|---|---|
| `mk.py LIBRARY NAME all` | The steps of `vphone-linux/setup/create-vm.sh`: prepare, patch, restore, ramdisk, cfw, finish |
| `gpudriver.py CLOUDOS.ipsw OUT` | Takes the paravirtual GPU's driver out of the cloudOS system image |
| `zbm.c` | Unpacks LZBITMAP files of an APFS image, as `zbm.dll`, with `libzbitmap.c` of linux-apfs-rw (MIT or GPL) |

In one folder: these files, those of H and I, `restore.exe`, `zbm.dll`, the built `swift/`, `askpass.cmd` (prints the SSH ramdisk's
password), `rd/stage.tar` (the tree that `ssh-ramdisk-stage.sh` makes), and `guest-resources` and an empty `scripts` from vphone-cli's
release. The phone's folder holds `config.plist`, `ecid`, `cid`, `gfx-res`, `OpenAVB.bin` and `OpenSEP.bin`, as `tools/new-vm.sh` and
`create-vm.sh` make them. `FW` names the folder with the two IPSW files and the driver.
