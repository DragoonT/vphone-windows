---
title: Build from source
---


## What gets built

The Windows sources are pinned Git submodules under `external/`; no patches need
to be applied. metal2vulkan (Metal to Vulkan translation, Rust) is compiled into
reims-vgpu (the paravirtual GPU's host side, Rust) as one static library. The
script fetches and builds lzfse, then configures QEMU (C) with that library and
builds `qemu-system-aarch64.exe`. `app/` holds the PowerShell launcher and window,
which need no build. `installer/build.ps1` collects the executable, its DLLs,
firmware files and scripts and makes the installer.

Building the emulator does not give you a phone. The installed app makes one
([phone-folder guide](guide/phone-folder.md)); the programs it uses for that are built on their own, see
[Step 5](#step-5-make-the-installer).

## Requirements

- Windows 10/11 x64. The clean build described here was verified on Windows 11.
- About **7 GB for source plus build**, excluding tools, packaging output and the
  phone image. The measured `_work/out` was about 4 GB; submodule checkouts were
  metal2vulkan 1.7 GB, reims-vgpu 263 MB and qemu-vphone 88 MB. vphone-linux, 4.5 MB then, is now a folder of this repository.
- Allow **some tens of minutes the first time; later builds only redo what
  changed**. The whole first build was not timed exactly. On the development
  machine (i9-14900F, 32 threads, Windows 11), QEMU's 1,986 compile steps took
  roughly 10 minutes.
- Network access for sources, Rust crates and QEMU's Meson dependencies on the
  first build.
- To run the phone, the Vulkan driver and phone folder described in the
  [phone-folder guide](guide/phone-folder.md).

The prerequisites below have only been used on a machine that already had
everything installed. They have **not** been verified as a complete fresh-machine
setup. If a step fails because a package is missing, please open an
[issue](https://github.com/atomsprout/vphone-windows/issues) with the missing
package name and the error.

## Step 1: Install tools

Install [MSYS2](https://www.msys2.org/), then open **MSYS2 CLANG64** from the
Windows Start menu. Use that shell for all Bash commands below, not Git Bash or
PowerShell. MSYS2 paths such as `/d/github` mean `D:\github` on Windows.

Update MSYS2:

```bash
pacman -Syu
```

If it asks you to close the shell, close it, reopen **MSYS2 CLANG64**, and run
the command again. Then install the tools and QEMU dependencies:

```bash
pacman -S --needed git make diffutils tar \
  mingw-w64-clang-x86_64-toolchain \
  mingw-w64-clang-x86_64-cmake mingw-w64-clang-x86_64-meson \
  mingw-w64-clang-x86_64-ninja mingw-w64-clang-x86_64-pkgconf \
  mingw-w64-clang-x86_64-python mingw-w64-clang-x86_64-glib2 \
  mingw-w64-clang-x86_64-pixman mingw-w64-clang-x86_64-libslirp \
  mingw-w64-clang-x86_64-zstd mingw-w64-clang-x86_64-nettle \
  mingw-w64-clang-x86_64-gnutls mingw-w64-clang-x86_64-sdl2-compat
```

The build uses clang and clang++ from `/clang64/bin`, with Ninja for CMake.
SDL2-compat supplies QEMU's SDL2 interface; its package dependencies include SDL3.

Install Rust using the Windows rustup installer from [rustup.rs](https://rustup.rs/).
Reopen CLANG64 after installation. rustup installs under the Windows profile;
make it available in this shell before running the toolchain commands:

```bash
export PATH="$(cygpath -u "$USERPROFILE")/.cargo/bin:$PATH"
rustup toolchain install nightly-2026-11-03 --profile minimal
rustup target add --toolchain nightly-2026-11-03 x86_64-pc-windows-gnullvm
```

The graphics workspace pins that nightly. Its toolchain file may also install
its listed components and targets. `build.sh` adds both `$HOME/.cargo/bin` and
`%USERPROFILE%\.cargo\bin` to PATH itself.

For step 5, install [NSIS](https://nsis.sourceforge.io/) on Windows. Packaging
runs in **Windows PowerShell 5.1** and needs NSIS's `makensis`, plus MSYS2's
`objdump` and `pacman`. The default NSIS path is
`C:\Program Files (x86)\NSIS\makensis.exe`.

## Step 2: Get the source

In CLANG64, change to the directory where you want to keep the repository, then:

```bash
git clone https://github.com/atomsprout/vphone-windows.git
cd vphone-windows
git submodule update --init --depth 1
```

If you already have this repository, change to its root and run just the last
command. This initializes the three top-level submodules at the pinned commits.
`git clone --recursive` also works, but downloads QEMU's firmware sources and
further nested dependencies, making it much larger. The Windows build uses the
three top-level submodules only.

## Step 3: Build

From the repository root in **MSYS2 CLANG64**:

```bash
bash build/build.sh
```

The default output is `_work/out/qemu-release/qemu-system-aarch64.exe`.
The script prints its Windows path when it finishes. The default is optimized
QEMU with `-O3 -DNDEBUG -DG_DISABLE_ASSERT` and QOM cast debugging disabled,
plus the release graphics library. QEMU is also compiled with the profile in
`build/qemu.profdata.xz` (clang's profile-guided optimization); `--no-pgo` leaves it out.

The profile holds counts per QEMU function and nothing from the phone. It was taken on
2026-12-07 from one start and about 15 minutes of opening apps. Functions changed since then are
compiled without it, so it need not be renewed for every change. To take a new one:

```bash
bash build/build.sh --pgo-generate
```

Start a phone with the resulting `_work/out/qemu-pgo-gen/qemu-system-aarch64.exe` (it is
several times slower), open some apps, and shut iOS down. The counts are then in
`_work/out/pgo-raw`. Merge and store them:

```bash
llvm-profdata merge -o _work/out/new.profdata _work/out/pgo-raw/*.profraw
```

```bash
xz -9 -c _work/out/new.profdata > build/qemu.profdata.xz
```

For a build with assertions enabled:

```bash
bash build/build.sh --debug
```

This uses Cargo's dev profile and keeps QEMU's normal assertions; it is not a
full debug-symbol configuration for every library. The executable is then
`_work/out/qemu-debug/qemu-system-aarch64.exe`.

To choose another output directory (the options can be combined):

```bash
bash build/build.sh --out /d/builds/vphone
bash build/build.sh --debug --out /d/builds/vphone
```

**The output path must not contain spaces and must be outside `external/`.**
This also applies to the default `<repo>/_work/out`: if the repository path has
spaces, use `--out` with a path without spaces. Relative output paths are relative
to the calling shell; source paths derive from the script location.

The output contains `prefix/release` or `prefix/debug` (headers, static libraries
and pkg-config data), `target` (Cargo), `qemu-release` or `qemu-debug` (QEMU),
`sources` (dependency sources), and `lzfse-release` or `lzfse-debug`.
lzfse is fetched at `e634ca58b4821d9f3d560cdc6df5dec02ffc93fd`, the revision
used by the original build.

QEMU downloads Meson subprojects into its source directory, so the script makes
a local checkout of the selected QEMU submodule commit under `sources/` and
initializes its pinned `util/mlib` dependency there. **Uncommitted QEMU edits
are not copied.** Cargo builds directly from the reims-vgpu and metal2vulkan
submodules using their existing Cargo path overrides.

## Step 4: Run it

Open **Windows PowerShell** and change to the same repository root. Replace the
example phone folder with yours (the folder containing `Disk.img`):

```powershell
.\app\vphone.cmd -VM "C:\vphone\ios27"
```

This uses the freshly built release executable without installing. For a debug
build or custom output, select the executable explicitly, for example:

```powershell
.\app\vphone.cmd -VM "C:\vphone\ios27" -Qemu ".\_work\out\qemu-debug\qemu-system-aarch64.exe"
```

If you do not have a phone folder yet, make one with the installed app
([phone-folder guide](guide/phone-folder.md)).

## Step 5: Make the installer

The installer holds the programs that make a phone, so build those first, in MSYS2 CLANG64. They need more tools (Swift for
Windows among them) and the sources of a release's `vphone-maker-<version>-source.tar.gz`;
[maker/README.md](https://github.com/atomsprout/vphone-windows/blob/main/maker/README.md) says which and where.

```bash
bash maker/build.sh
```

In **Windows PowerShell** at the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File installer\build.ps1
```

If MSYS2 is installed somewhere other than the development default `D:\msys64`,
set `MSYS2_ROOT` in that PowerShell session before running the command. For
example, for an installation at `C:\msys64`:

```powershell
$env:MSYS2_ROOT = 'C:\msys64'
```

If NSIS is elsewhere, pass `-Makensis "C:\path\to\makensis.exe"`. For custom
output or a debug build, pass `-Qemu "D:\builds\vphone\qemu-debug\qemu-system-aarch64.exe"`.

The script creates these under `dist/`, using `app/VERSION` unless you pass
`-Version`:

- `vphone-windows-<version>/`: the portable folder.
- `vphone-windows-<version>-setup.exe`: the NSIS installer.
- Three `<component>-<version>-source.tar.gz` archives: QEMU, reims-vgpu and
  metal2vulkan, taken from each selected source repository's `HEAD` commit.

Source archives exclude uncommitted edits and build output. Package the executable
built from those same commits. By default the script selects
`_work/out/qemu-release/qemu-system-aarch64.exe`; if missing, it tries the older
`_work/qemu-vphone/build-opt` and then `build` locations. Use `-Qemu` to select
the intended executable explicitly when needed. `app/package.ps1` can make just
the portable folder. The installer also accepts `-Fork` (QEMU source) and
`-Graphics` (parent of the two graphics sources); defaults are
`external/qemu-vphone` and `external`. Firmware notices and licence files come
from `external/qemu-vphone`.

If packaging reports `Already exists`, the version's portable folder is already
in `dist/`. Move it aside or choose another `-Version` before retrying.

## Updating

From the repository root in CLANG64:

```bash
git pull
git submodule update --init --depth 1
bash build/build.sh
```

Use the same `--debug` and `--out` options as before if applicable. The submodule
command selects the commits pinned by the parent repository.

## Changing a fork

Each `external/<name>` is a normal Git checkout of `atomsprout/<name>`. The
`vphone-windows` branch holds the Windows work; submodule initialization checks
out the pinned commit, usually with a detached HEAD. Create a branch before
editing, commit there, and push to your own fork. For example, for QEMU, after
creating your fork on GitHub (replace `YOUR-USER` with your GitHub account):

```bash
git -C external/qemu-vphone switch -c my-windows-change
git -C external/qemu-vphone remote add my-fork https://github.com/YOUR-USER/qemu-vphone.git
```

Edit the files in that checkout, then commit and push them (replace
`<changed-files>` with the paths you edited):

```bash
git -C external/qemu-vphone add <changed-files>
git -C external/qemu-vphone commit -m "Describe the change"
git -C external/qemu-vphone push -u my-fork my-windows-change
```

Point the parent repository's submodule URL at your fork so others can fetch the
commit, then record the new commit pin:

```bash
git submodule set-url external/qemu-vphone https://github.com/YOUR-USER/qemu-vphone.git
git add .gitmodules external/qemu-vphone
git diff --cached --submodule
git commit -m "Use the updated QEMU fork"
```

Build and review your change before sharing it. Commit QEMU edits before building
because the script uses the checkout's `HEAD`. Keep compatible graphics revisions
together. Changing a branch name in `.gitmodules` alone does not advance its pin.
Upstreams and licence details are in [LICENSING.md](LICENSING.md);
the notes under `experiments/` record the original port.

## If it fails

- **`Run this script in MSYS2 CLANG64`**: open Start menu **MSYS2 CLANG64**,
  change to the repository root, and rerun. Git Bash and PowerShell cannot run
  this build.
- **`Initialize sources`**: run `git submodule update --init --depth 1` at the
  repository root, then rerun the build.
- **`Required tool missing: X`**: install the package providing `X` using step 1.
  For `cargo`, install Rust through rustup. If the list is incomplete, open an
  issue with the missing package name and error.
- **Cargo is installed but not found**: rustup uses
  `%USERPROFILE%\.cargo\bin`, which is different from MSYS2's home. This was
  found during verification; the script now adds that path itself. Check that
  Rust is installed there and reopen CLANG64. Use the PATH command in step 1
  for the manual rustup commands.
- **`--out must not contain spaces`**: use, for example,
  `bash build/build.sh --out /d/builds/vphone`. This was also found and fixed
  during verification; the script now checks the output path.
- **A first Cargo or Meson download fails**: check the network connection and
  the download error, then rerun the same build command once access is restored.
  The first build needs network downloads.

## What is not verified

On 2026-12-06 a clean build from the submodules produced
`_work\out\qemu-release\qemu-system-aarch64.exe` (395 MB).
`installer\build.ps1` then produced `dist\vphone-windows-0.3.1-setup.exe`
(82 MB) and the three source archives from the submodule commits. That installer
was installed and the phone booted.

That verifies the release build and installer on the development Windows 11
machine. It does not verify a fresh installation of the prerequisites, a Windows
10 build, or the debug build. The first full build time was not measured exactly;
the time and disk figures above describe that machine rather than guarantees.

## Make the WSL tools archive

In a clean checkout of this repository, on Ubuntu 26.04 x86-64, run
`vphone-linux/setup/setup.sh` to build the Linux tools. It fetches the three
submodules and links them into `vphone-linux/`, so the tools are built from the
same commits as the Windows emulator. Run the commands below from
`vphone-linux/`. This is separate from the
Windows emulator build. Never include a phone, firmware cache or extracted
Apple files in the archive.

Build extra modules with `tools/build-apfs-modules.sh RELEASE...`, using exact
kernel releases including `-microsoft-standard-WSL2`. For example:

```bash
tools/build-apfs-modules.sh 6.18.54.1-microsoft-standard-WSL2 6.18.33.2-microsoft-standard-WSL2 6.6.114.1-microsoft-standard-WSL2 6.6.87.2-microsoft-standard-WSL2
```

The helper uses the pinned APFS revision and iOS 27 patch, builds against each
Microsoft kernel tree, checks vermagic and writes `.build/modules/apfs-RELEASE.ko`.
Building a module does not verify that it loads. The four non-current modules
were built but not loaded.

The packer's interface is `setup/prebuilt.sh pack OUTDIR [--module FILE.ko ...]`.
It includes the current build's module automatically. Repeat `--module` for
each additional file produced by the helper:

```bash
setup/prebuilt.sh pack OUTDIR --module .build/modules/apfs-6.18.54.1-microsoft-standard-WSL2.ko --module .build/modules/apfs-6.18.33.2-microsoft-standard-WSL2.ko --module .build/modules/apfs-6.6.114.1-microsoft-standard-WSL2.ko --module .build/modules/apfs-6.6.87.2-microsoft-standard-WSL2.ko
```

The packer requires clean tracked source and tools including `patchelf`,
`zstd`, `strip` and `modinfo`. It copies built tools and runtime libraries,
excludes guest material, and records source revisions in `PREBUILT`.
Inspect the archive and preserve its source and licence information.

Record the release asset URL as `url`, the complete archive SHA256 as `sha256`,
and the source commit recorded in `PREBUILT` as `commit` (a commit of this
repository since 2026-12-09; earlier archives name a vphone-linux commit) in
`app/wsl-tools.txt`, before packaging the Windows app. Do not use placeholders
in a release. Check the hash independently:

```powershell
Get-FileHash -Algorithm SHA256 ARCHIVE.tar.zst
```

When only scripts under `vphone-linux/` changed, the archive of the release before can be used with the
changed files put in: take them with `git -c core.autocrlf=false archive` (on Windows a plain `git
archive` writes CRLF line ends, which bash cannot run), set `commit=` in `PREBUILT` to the new commit and
add `binaries_from=` with the commit the programs were built from. 0.5.64's archive was made so. 0.5.65's also has a new `vphone-cli`, built with
`linux-create/build.sh` in WSL from the commit in `PREBUILT`; the other programs are those of 0.5.52.
0.5.66's changed scripts only. 0.5.67's has a new `vphone-cli` and
a new QEMU, both built from its commit, 0.5.70's a new QEMU.

The maker checks downloaded archives against both SHA256 and commit. A local
`-Tools` override logs its hash but does not enforce the published hash or
commit. `-Build` selects compilation instead of the archive.
