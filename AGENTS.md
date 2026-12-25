# AGENTS.md

Working rules for coding agents and contributors in this repository. Human-facing documentation
is in [README.md](README.md) and on the [site](https://atomsprout.com/vphone-windows/).

## What this is

vphone-windows runs iOS 27 in a window on x86-64 Windows: a QEMU fork (TCG) emulates Apple's
virtual research phone, and the guest's paravirtual GPU is served by reims-vgpu and
metal2vulkan on the host's Vulkan driver. A PowerShell shell app wraps the window. The phone
image is made on Windows by `maker/`, or in WSL2 with our copy of vphone-linux in `vphone-linux/`. Read
[docs/how-it-works.md](docs/how-it-works.md) before changing anything non-trivial.

Current release: see `app/VERSION` and [CHANGELOG.md](CHANGELOG.md).

## Layout

| Path | What it is |
|---|---|
| `app/` | Launcher (`vphone.cmd`, `vphone.ps1`), window shell and menus (`vphone-ctl.ps1`), phone-folder maker (`vphone-make.ps1`), control client (`vphoned.py`), `VERSION` |
| `build/build.sh` | The one build script for QEMU and the graphics library (MSYS2 CLANG64) |
| `maker/` | Makes a phone without WSL: `vphone_make.py`, the USB host, APFS code, `restore.exe` and the Windows port of vphone-cli. Shares scripts of `vphone-linux/tools` |
| `installer/` | NSIS script and `build.ps1`, which makes the installer and source archives |
| `external/` | Three git submodules pinned to the `vphone-windows` branch of our forks: qemu-vphone, reims-vgpu, metal2vulkan |
| `vphone-linux/` | Copy of vphone-linux (MIT): the WSL scripts that make the phone and the WSL tools archive. Its `qemu`, `reims-vgpu` and `metal2vulkan` are links to `external/`, made by its setup |
| `tools/` | `bench.py`, `live-ab.py`, `profile-cpu.py`, `register-traffic.py`, `translation-test/`, `try-app.py`, `smoke.py`, `phone-ssh.py`, `crash-summary.py`, `crash-report.py`, `thread-cpu.ps1` |
| `docs/` | All documentation pages (Markdown). Also the source of the site's docs |
| `website/` | Docusaurus project: home page, blog, config, images |
| `experiments/`, `docs/research-*.md`, `docs/experiment-log.md` | History. Do not rewrite; fix links only |
| `_work/` | Ignored scratch and build output. Never commit it |

## Commands

Build the emulator (MSYS2 CLANG64 shell; details and prerequisites in [docs/build.md](docs/build.md)):

```bash
git submodule update --init --depth 1
bash build/build.sh
```

Make the installer (Windows PowerShell):

```powershell
installer\build.ps1
```

Build and check the site (Node.js 20+; details in [docs/site.md](docs/site.md)):

```bash
cd website && npm ci && npm run build
```

`npm run build` fails on broken links. Run it after any change under `docs/` or `website/`.

There is no automated test suite. Verification means running the thing: boot the phone, use
`tools/bench.py` for speed, `tools/try-app.py` for an app. Say exactly what was run.

## Rules for code

- Changes to `vphone-linux/` are made here, like any other file. Upstream vphone-linux changes
  are copied in by hand.
- Changes to QEMU, reims-vgpu or metal2vulkan go into the fork's `vphone-windows`
  branch, then the submodule pin here is moved in a separate commit. There are no patch files.
  The procedure is in [docs/forks.md](docs/forks.md) and "Changing a fork" in docs/build.md.
- PowerShell must run on Windows PowerShell 5.1: no `&&`, `||`, `?:`, `??`.
- Menu names, status-bar messages and file names used in the app are quoted in the docs. If you
  change one, change the docs in the same commit.
- Do not add anything that leaves the machine except the existing once-per-start check of the
  public GitHub release list and the downloads of the maker.

## Rules for documentation

- Write only what the repository can back up. Every number needs its conditions (machine,
  build, what was measured). Sources of truth: `CHANGELOG.md` for releases,
  `docs/benchmarks.md` for measurements, `docs/compatibility.md` for apps, `docs/build.md` for
  the build, `docs/forks.md` for pins.
- Say what was not verified as plainly as what was. Do not remove an "unverified" statement
  unless you ran the thing; when you do run it, record the date and conditions.
- Plain, direct English. No marketing words, emoji or exclamation marks. One command per code
  block.
- The site is English only. The only Chinese document is `README.zh-CN.md`; keep it in step
  with `README.md` (same facts, numbers, steps and limits) whenever `README.md` changes.
- Do not rename or move existing pages under `docs/`: the released app and other sites link to
  them. A new page needs an entry in `website/sidebars.js` and in `docs/README.md`.
- The blog has five posts by decision (the story to 0.3.1, how it works, 0.3.2 to 0.5.2, 0.5.3 to 0.5.37, and the jailbreak). Update
  them or ask before adding more.
- User-visible changes go under "Unreleased" in `CHANGELOG.md`.

## Hard limits

- Never commit or publish Apple software: firmware, phone folders, disk images, ROMs, or files
  extracted from them. The project does not distribute a ready-made phone; see
  [docs/guide/why-no-phone-image.md](docs/guide/why-no-phone-image.md).
- Only unencrypted `.ipa` files are supported. Do not add, link or describe tools or sources
  for removing FairPlay protection.
- The repository is public. No personal names, email addresses, account names or local paths
  from anyone's machine in commits, docs, screenshots or logs.
- Do not commit `.ipa` files, game data, or anything under `_work/`.

## Releasing

1. Set `app/VERSION`; move "Unreleased" in `CHANGELOG.md` under the new version and date.
2. Update the status line and version mentions in both READMEs, `docs/ROADMAP.md` and
   `docs/guide/overview.md`.
3. If `maker/` changed, `maker/build.sh`; its library sources are in `_work/maker-src` (from the last release's
   `vphone-maker-*-source.tar.gz`). `installer/build.ps1` makes that archive again.
   If `vphone-linux/` changed, build the WSL tools archive with `vphone-linux/setup/prebuilt.sh`; include matching
   APFS modules, inspect for excluded Apple material, preserve `PREBUILT` source revisions,
   and fill the release URL, SHA256 and source commit in `app/wsl-tools.txt`.
4. Clean build with `build/build.sh`, then `installer\build.ps1`. Install the result and boot
   the phone before publishing.
5. Tag `vX.Y.Z`, publish the GitHub release with the installer, WSL tools archive, its SHA256
   and corresponding source, and the four Windows source archives.
6. Push to `main`; the site deploys from `.github/workflows/site.yml`.

## Git

Work lands on `main` (short-lived `dev/*` branches for larger changes, merged with a merge
commit). A push to `main` that touches `docs/` or `website/` republishes the site, so build the
site locally first.
