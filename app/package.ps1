# Build a portable Windows x64 runtime. Requires MSYS2 clang64 and pacman locally.
# Example: powershell -NoProfile -ExecutionPolicy Bypass -File app\package.ps1
param(
    [string]$Qemu = (Join-Path $PSScriptRoot '..\_work\out\qemu-release\qemu-system-aarch64.exe'),
    [string]$Out = (Join-Path $PSScriptRoot '..\dist\vphone-windows'),
    # What maker/build.sh laid out: the programs that make a phone.
    [string]$Maker = (Join-Path $PSScriptRoot '..\_work\out\maker')
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$repo = Split-Path $PSScriptRoot -Parent
# Resolve development defaults only; explicit paths retain their existing meaning.
if (-not $PSBoundParameters.ContainsKey('Qemu') -and -not (Test-Path -LiteralPath $Qemu -PathType Leaf)) {
    foreach ($relative in '..\_work\qemu-vphone\build-opt\qemu-system-aarch64.exe', '..\_work\qemu-vphone\build\qemu-system-aarch64.exe') {
        $candidate = Join-Path $PSScriptRoot $relative
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $Qemu = $candidate; break }
    }
}
$Qemu = (Resolve-Path -LiteralPath $Qemu).Path
foreach ($part in 'vphone_make.py', 'python\python.exe', 'bin\vphone-cli.exe', 'bin\restore.exe', 'bin\vssh.exe', 'bin\zbm.dll') {
    if (-not (Test-Path -LiteralPath (Join-Path $Maker $part) -PathType Leaf)) { throw "No $part in $Maker. Run maker/build.sh first (maker/README.md)." }
}
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
# Never clear arbitrary user directories, or leave stale DLLs from an older build.
if (Test-Path -LiteralPath $Out) {
    if (-not (Test-Path -LiteralPath $Out -PathType Container)) { throw "Not a directory: $Out" }
    if (@(Get-ChildItem -LiteralPath $Out -Force).Count) { throw "Output must be empty: $Out. Choose a new -Out directory." }
}

# MSYS2_ROOT permits other installations; the current development default stays usable.
$msys = $env:MSYS2_ROOT
if (-not $msys) { $msys = 'D:\msys64' }
$dllDir = Join-Path $msys 'clang64\bin'
$objdump = Join-Path $dllDir 'objdump.exe'
$pacman = Join-Path $msys 'usr\bin\pacman.exe'
foreach ($tool in $objdump, $pacman) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { throw "Required packaging tool missing: $tool. Set MSYS2_ROOT to your MSYS2 installation." }
}
$bios = Join-Path $repo 'external\qemu-vphone\pc-bios'
$oldPath = $env:Path
$oldLang = $env:LANG
try {
    $env:Path = "$dllDir;$(Join-Path $msys 'usr\bin');$oldPath"
    $env:LANG = 'C'
    # Walk the copied executable, never the possibly concurrently rebuilt source.
    foreach ($dir in 'bin', 'share', 'licenses', 'docs', 'maker') {
        [void](New-Item -ItemType Directory -Force -Path (Join-Path $Out $dir))
    }
    $exe = Join-Path $Out 'bin\qemu-system-aarch64.exe'
    Copy-Item -LiteralPath $Qemu -Destination $exe
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    $queue.Enqueue($exe)
    # The maker's programs share this folder, and its DLLs, with the emulator.
    foreach ($program in Get-ChildItem -LiteralPath (Join-Path $Maker 'bin') -File) {
        $dest = Join-Path $Out "bin\$($program.Name)"
        Copy-Item -LiteralPath $program.FullName -Destination $dest
        $queue.Enqueue($dest)
    }
    foreach ($part in 'python', 'tools', 'setup') { Copy-Item -LiteralPath (Join-Path $Maker $part) -Destination (Join-Path $Out "maker\$part") -Recurse }
    foreach ($file in Get-ChildItem -LiteralPath $Maker -Filter *.py -File) { Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $Out 'maker') }
    Copy-Item -LiteralPath (Join-Path $Maker 'licenses') -Destination (Join-Path $Out 'licenses\maker') -Recurse
    $seen = @{}
    $owners = @{}
    $bundled = @{}
    $system = @{}
    while ($queue.Count -gt 0) {
        $file = $queue.Dequeue()
        $imports = @(& $objdump -p $file 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "objdump failed for ${file}: $imports" }
        # MSYS2's sdl2-compat implements SDL2 with SDL3 loaded by LoadLibrary
        # during DLL initialization. It is mandatory even for --version, but
        # invisible in PE import tables. Traverse its imports like every DLL.
        if ([IO.Path]::GetFileName($file) -eq 'SDL2.dll' -and
            $bundled['SDL2.dll'] -match '\tmingw-w64-clang-x86_64-sdl2-compat\t') {
            $imports += '    DLL Name: SDL3.dll'
        }
        foreach ($line in $imports) {
            # LLVM prints the export library's own name as "DLL name:".
            # Match case exactly so it cannot masquerade as an import.
            if ([string]$line -cnotmatch '^\s*DLL Name:\s*(\S+)\s*$') { continue }
            $name = $Matches[1]
            if ($seen.ContainsKey($name)) { continue }
            $seen[$name] = $true
            # One of the maker's own, Swift's or Visual C++'s runtime: here already.
            if (Test-Path -LiteralPath (Join-Path $Out "bin\$name") -PathType Leaf) { continue }
            # API sets are provided by Windows even without a corresponding file.
            if ($name -match '^(api-ms-|ext-ms-)' -or
                (Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name) -PathType Leaf)) {
                $system[$name] = $true
                continue
            }
            $source = Join-Path (Split-Path $Qemu -Parent) $name
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { $source = Join-Path $dllDir $name }
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Unresolved import $name required by $file" }
            $owner = @(& $pacman -Qo $source.Replace('\', '/') 2>&1)
            if ($LASTEXITCODE -ne 0 -or ($owner -join ' ') -notmatch ' is owned by (\S+) (\S+)') {
                throw "Cannot identify MSYS2 package for ${source}: $owner"
            }
            $package = $Matches[1]; $version = $Matches[2]
            $owners[$package] = $true
            $bundled[$name] = "$name`t$package`t$version"
            $dest = Join-Path (Join-Path $Out 'bin') $name
            Copy-Item -LiteralPath $source -Destination $dest
            $queue.Enqueue($dest)
        }
    }

    # Source audit: hw/virtio/virtio-net-pci.c sets efi-virtio.rom.
    # vresearch101.c uses VM-supplied -bios and sep-rom. Its Apple virtio-blk,
    # qemu-xhci, USB HID/hub, gfx-mmio and vsock devices request no other ROMs.
    # This is deliberately scoped to the launcher, not arbitrary -Extra devices.
    Copy-Item -LiteralPath (Join-Path $bios 'efi-virtio.rom') -Destination (Join-Path $Out 'share')
    foreach ($name in 'vphone.cmd', 'vphone.ps1', 'vphone-make.ps1', 'vphone-devices.ps1', 'vphone-glfix.ps1', 'wsl-tools.txt', 'vphone-transfer.ps1', 'vphone-transfer-ui.ps1', 'vphone-ctl.ps1', 'vphone-window-control.cs', 'vphoned.py', 'vphone.ico', 'VERSION') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $Out
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'controls') -Destination $Out -Recurse
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'frames') -Destination $Out -Recurse
    Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination $Out
    # Preserve docs/ paths referenced by LICENSE and README, with a licence copy too.
    $notices = @(Get-ChildItem -LiteralPath (Join-Path $repo 'docs') -Recurse -File |
        Where-Object { $_.Name -match '(?i)licen[cs]|copying|notice' })
    foreach ($notice in $notices) {
        $relative = $notice.FullName.Substring((Join-Path $repo 'docs').Length).TrimStart('\', '/')
        foreach ($base in 'docs', 'licenses\docs') {
            $dest = Join-Path (Join-Path $Out $base) $relative
            [void](New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent))
            Copy-Item -LiteralPath $notice.FullName -Destination $dest
        }
    }
    $licenseDir = Join-Path $Out 'licenses'
    foreach ($name in 'COPYING', 'COPYING.LIB', 'COPYING_GPL-3.0', 'COPYING_AGPL-3.0') {
        Copy-Item -LiteralPath (Join-Path $repo "external\qemu-vphone\$name") -Destination (Join-Path $licenseDir "QEMU-$name")
    }
    Copy-Item -LiteralPath (Join-Path $bios 'README') -Destination (Join-Path $licenseDir 'QEMU-firmware-README.txt')
    $metadata = @()
    foreach ($package in ($owners.Keys | Sort-Object)) {
        $info = @(& $pacman -Qi $package 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "pacman -Qi failed for $package" }
        $metadata += $info
        $metadata += ''
        # Copy package-installed notices using the package file list, including
        # exceptional directory names instead of guessing from the package name.
        $files = @(& $pacman -Ql $package 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "pacman -Ql failed for $package" }
        foreach ($entry in $files) {
            if ([string]$entry -match '^\S+ (/\S*/share/licenses/.+[^/])$') {
                $relative = $Matches[1].TrimStart('/')
                $source = Join-Path $msys $relative
                if (Test-Path -LiteralPath $source -PathType Leaf) {
                    $dest = Join-Path $licenseDir $relative
                    [void](New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent))
                    Copy-Item -LiteralPath $source -Destination $dest
                }
            }
        }
    }
    $metadata | Set-Content -LiteralPath (Join-Path $licenseDir 'MSYS2-PACKAGES.txt') -Encoding UTF8
    @(
        'Bundled DLLs from MSYS2 (recursive PE imports plus SDL2-compat runtime SDL3; unmodified, not stripped).'
        'The programs that make a phone, Python, and the Swift and Visual C++ runtimes: maker\README.md here.'
        'DLL<TAB>MSYS2 package<TAB>installed version'
        ($bundled.Keys | Sort-Object | ForEach-Object { $bundled[$_] })
        ''
        'Windows-provided imports (not bundled):'
        ($system.Keys | Sort-Object)
        ''
        'See MSYS2-PACKAGES.txt for package licence metadata and upstream URLs.'
        'Installed licence notices are copied under clang64/share/licenses/.'
        'Metadata and licence texts alone do not fulfill source distribution obligations.'
        'Before redistribution, arrange corresponding source and satisfy each component licence.'
        'No Apple firmware or VM image is included.'
    ) | Set-Content -LiteralPath (Join-Path $licenseDir 'BUNDLED.txt') -Encoding UTF8
    @'
vphone-windows - a virtual iPhone in a window on x86-64 Windows

This is an early version. It works, and it is slow: opening an app for the
first time takes about 4 to 5 seconds.

1. YOU NEED A VM FOLDER FIRST. iOS IS NOT INCLUDED.
   Click "Make an iPhone 16", "Make an iPhone Duo" or "Make an iPad mini" on first start.
   Nothing else has to be installed: it downloads about 14 GB of firmware from Apple,
   makes the phone from it in about 20 minutes on the test PC (longer on a slower
   one) and starts it. It needs about 75 GiB free meanwhile, shows the steps, and
   goes on where it stopped when it is started again.
   The phone can also be made in WSL2, the way before version 0.6.0: tick "Make it
   in WSL instead", or by hand in Ubuntu 25.04 or later with the vphone-linux folder
   of this project's sources:
     git clone --depth 1 https://github.com/atomsprout/vphone-windows.git
     cd vphone-windows/vphone-linux
     ./setup/setup.sh
     ./setup/create-vm.sh --device iPhone17,3 --ios 27.0.1 --scale 2 --name ios27
   Step-by-step guide: https://atomsprout.com/vphone-windows/docs/guide/install
   Copy the
   resulting folder to a writable place on Windows. It must contain Disk.img,
   nvram.bin, ecid, config.plist and the Apple boot ROMs config.plist names.

2. START
   Start menu > vphone-windows. The first time it asks for the VM folder and
   remembers it. With several phones it shows a list ("Phones" in the Start menu
   always does). The iPhone window appears in about a minute. Home, Lock, Volume, Screenshot and Shut down are in its
   Phone menu.
   From a terminal instead:
     .\vphone.cmd -VM "C:\path\to\your VM folder"
     .\vphone.cmd -Stop

3. NEEDS
   Windows 10/11 x64, a Vulkan graphics card and driver with
   VK_EXT_external_memory_host (tested on NVIDIA only), 16 GB RAM or more.
   Windows PowerShell 5.1 (part of Windows). No WSL, MSYS2 or Python is needed.

Site: https://atomsprout.com/vphone-windows/
Problems: https://github.com/atomsprout/vphone-windows/issues

Licences: the launcher/scripts are MIT (LICENSE); the QEMU fork combines
GPL/AGPL code, including reims-vgpu and metal2vulkan, as described in
docs/LICENSING.md (also copied into licenses/docs/). Bundled MSYS2 DLLs have
their own licences; licenses/BUNDLED.txt maps DLLs to packages and
licenses/MSYS2-PACKAGES.txt records licence metadata and upstream URLs.
Available package notices and QEMU licence texts are in licenses/.
The corresponding source of the emulator is published with each release at
https://github.com/atomsprout/vphone-windows/releases as
<component>-<version>-source.tar.gz. efi-virtio.rom
is the QEMU/iPXE option ROM; see licenses/QEMU-firmware-README.txt.

share/ contains the ROM needed by the default vresearch101 devices.
Additional devices selected with -Extra may require additional ROMs.
'@ | Set-Content -LiteralPath (Join-Path $Out 'README.txt') -Encoding UTF8
    $all = @(Get-ChildItem -LiteralPath $Out -Recurse -File)
    $bytes = ($all | Measure-Object -Property Length -Sum).Sum
    "Packaged $($bundled.Count) DLLs; $($all.Count) files; $bytes bytes into $Out"
} finally {
    $env:Path = $oldPath
    $env:LANG = $oldLang
}
