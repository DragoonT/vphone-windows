# The programs that make a phone, and their licences

`vphone-windows` packs these for making a phone without WSL (in `bin/` and `maker/`). The licence texts
are in this folder. The corresponding source of all of them is `vphone-maker-<version>-source.tar.gz`,
published with each release at https://github.com/atomsprout/vphone-windows/releases, together with
`maker/build.sh` in the repository, which builds them.

| File | What it is | Licence |
|---|---|---|
| `bin/vphone-cli.exe` | vphone-cli's firmware tooling (Lakr233), changed to build on Windows, with Img4tool, capstone, swift-crypto, swift-asn1, swift-argument-parser, MachOKit, ObjectArchiveKit, swift-binary-parse-support, swift-fileio, swift-fileio-extra and lzfse | MIT; capstone, lzfse: BSD; Apple's Swift packages: Apache 2.0; the p-x9 packages: MIT |
| `bin/restore.exe` | idevicerestore and libirecovery as vphone-cli carries them, libimobiledevice 1.4.0, libtatsu 1.0.5, lzfse | LGPL 2.1 or later; lzfse: BSD |
| `bin/vssh.exe` | an SSH client on libssh2 | MIT (this project); libssh2: BSD |
| `bin/zbm.dll` | libzbitmap (Corellium) | MIT |
| `bin/swift*.dll`, `Foundation*.dll`, `_FoundationICU.dll`, `dispatch.dll`, `BlocksRuntime.dll` | the runtime of Swift for Windows, unmodified, from swift.org | Apache 2.0 with Runtime Library Exception; ICU: Unicode licence |
| `bin/msvcp140*.dll`, `bin/vcruntime140*.dll` | the Visual C++ runtime as Swift's own runtime carries it | Microsoft, redistributable |
| `maker/python/` | Python 3.13 from python.org: the interpreter, some of its modules, its library compiled | PSF licence |
| `maker/*.py` | this project | MIT |
| `maker/tools/`, `maker/setup/` | from vphone-linux in this repository | MIT |

The other DLLs in `bin/` are MSYS2 packages, listed in `licenses/BUNDLED.txt`.

No Apple software is packed. The maker downloads the firmware from Apple on the user's PC.
