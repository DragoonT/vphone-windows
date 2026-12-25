# maker

Makes a phone on Windows alone, without WSL. This is what the window's **Start** runs since 0.6.0.
[docs/how-it-works.md](../docs/how-it-works.md) says how it works, and
[docs/research-no-wsl.md](../docs/research-no-wsl.md) how it was found out.

| Path | What it is |
|---|---|
| `vphone_make.py` | The maker: downloads, the parts in order, what a stop leaves, the log the window reads |
| `usbhost.py` | The USB host of the phone in DFU, recovery and restore mode; no USB driver |
| `apfs.py`, `apfsw.py`, `apfsfile.py` | Reading an APFS image that nothing has mounted, and changing the small ones |
| `restore/` | `restore.exe` (idevicerestore on a USB library that talks to `usbhost.py`), `vssh.exe`, `zbm.dll` |
| `cli/` | What turns vphone-linux's Swift package into a Windows one: `vphone-cli.exe` |
| `build.sh` | Builds the programs and lays out `_work/out/maker`, which `app/package.ps1` packs |

It also uses a few scripts of `vphone-linux/tools` and `vphone-linux/setup` unchanged; `build.sh` copies them.

## Building

The sources of the libraries are not in this repository. Unpack `vphone-maker-<version>-source.tar.gz`
of a release into `_work/maker-src`:

- `src/`: libimobiledevice, libtatsu, lzfse, libzbitmap, and the restore code vphone-cli carries
- `swift.orig/`: vphone-linux's Swift package (`linux-create`), as its setup leaves it in WSL
- `pkgs/MachOKit`: MachOKit with `cli/MachOKit.diff`

Then, in an MSYS2 CLANG64 shell:

```bash
bash maker/build.sh
```

The head of `build.sh` lists what has to be installed.
