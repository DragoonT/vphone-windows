# vphone-cli's firmware tooling, built for Windows

A trial of 2026-12-24. It answers a question of [the no-WSL notes](../../docs/research-no-wsl.md): can the Swift program that
prepares and patches the firmware be built on Windows? It can, and it writes the same files. The results are in those notes.

vphone-cli's sources are not kept here. `port.py` turns a copy of the Linux package into one for Windows:

- `swift.orig/`: `Sources`, `Shims` and `Vendor` of `vphone-linux/linux-create` after its `sync-sources.sh`, with links followed.
- `swift/`: what `port.py` writes, with `Shims/WinPosix` and `Shims/VLDarwin` of this folder copied in. These give the file calls
  of macOS their meaning on Windows.
- `win/`: files that replace one of the same name. `edits.py`: small changes to others. `Package.win.swift`: the package.
- `pkgs/MachOKit`: MachOKit 0.55.0 with `MachOKit.diff` applied.
- `src/lzfse-lzfse-1.0`: the sources of lzfse 1.0.

It needs Swift 6.4.4 from swift.org, Visual Studio with a Windows SDK, and libarchive, openssl, xz and zlib from MSYS2
(CLANG64). Then `python port.py`, and in `swift/`: `swift build -c release`. The program needs Swift's runtime and the MSYS2 DLLs
in its `PATH`, and vphone-cli's `guest-resources` in the folder that `-p` names.
