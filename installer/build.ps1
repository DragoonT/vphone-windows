# Build the release files for one version:
#   dist\vphone-windows-<version>\                  the package folder (app\package.ps1)
#   dist\vphone-windows-<version>-setup.exe         the installer (NSIS)
#   dist\<name>-<version>-source.tar.gz            source of QEMU, the two graphics libraries and the maker's programs
# Example: powershell -NoProfile -ExecutionPolicy Bypass -File installer\build.ps1 -Version 0.2.0
param(
    [string]$Version,   # default: the contents of app/VERSION
    [string]$Makensis = 'C:\Program Files (x86)\NSIS\makensis.exe',
    [string]$Fork, [string]$Graphics,
    [string]$Qemu       # default: the optimized build if it exists, else app\package.ps1's default
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path $here -Parent
if (-not $Fork) { $Fork = Join-Path $repo 'external/qemu-vphone' }
if (-not $Graphics) { $Graphics = Join-Path $repo 'external' }
if (-not $Version) { $Version = (Get-Content -LiteralPath (Join-Path $repo 'app/VERSION') -Raw).Trim() }
$dist = Join-Path $repo 'dist'
$pkg = Join-Path $dist "vphone-windows-$Version"
$setup = Join-Path $dist "vphone-windows-$Version-setup.exe"
if (-not (Test-Path -LiteralPath $Makensis)) { throw "NSIS not found: $Makensis" }
if (Test-Path -LiteralPath $pkg) { throw "Already exists: $pkg. Remove it or pick another version." }

if (-not $Qemu) {
    $candidates = @(
        (Join-Path $repo '_work/out/qemu-release/qemu-system-aarch64.exe'),
        (Join-Path $repo '_work/qemu-vphone/build-opt/qemu-system-aarch64.exe'),
        (Join-Path $repo '_work/qemu-vphone/build/qemu-system-aarch64.exe')
    )
    if ($PSBoundParameters.ContainsKey('Fork') -and $Fork) {
        $candidates = @(
            (Join-Path $Fork 'build-opt/qemu-system-aarch64.exe'),
            (Join-Path $Fork 'build/qemu-system-aarch64.exe')
        ) + $candidates
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $Qemu = $candidate; break }
    }
}
if ($Qemu) { "QEMU: $Qemu"; & (Join-Path $repo 'app\package.ps1') -Out $pkg -Qemu $Qemu }
else { & (Join-Path $repo 'app\package.ps1') -Out $pkg }
if (-not (Test-Path -LiteralPath (Join-Path $pkg 'bin\qemu-system-aarch64.exe'))) { throw 'Packaging failed.' }
# The packaged copy carries the version it was built as: the app's new-version check reads it.
Set-Content -LiteralPath (Join-Path $pkg 'VERSION') -Value $Version -Encoding ASCII

# The commit of the git repository that is exactly $Dir. In a submodule folder that was never
# initialised, `git rev-parse HEAD` answers with the commit of the repository around it, and
# `git archive` of that commit then makes a nearly empty archive without any error.
function Get-SourceCommit([string]$Dir, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { throw "Source folder of $Name not found: $Dir" }
    Push-Location -LiteralPath $Dir
    try {
        $top = [string](& git rev-parse --show-toplevel)
        if ($LASTEXITCODE -ne 0 -or -not $top) { throw "$Dir is not a git repository ($Name)." }
        $same = [IO.Path]::GetFullPath($top.Trim()).TrimEnd('\') -ieq (Resolve-Path -LiteralPath $Dir).ProviderPath.TrimEnd('\')
        if (-not $same) { throw "$Dir is not the git repository of $Name (git found $($top.Trim()) instead). Run: git submodule update --init" }
        $commit = [string](& git rev-parse --verify HEAD)
        if ($LASTEXITCODE -ne 0 -or -not $commit) { throw "Could not resolve the commit of $Name." }
        return $commit.Trim()
    } finally { Pop-Location }
}

# Archive committed source from each submodule (or the supplied -Fork/-Graphics).
# Uncommitted changes and generated build output are never included.
$sources = @()
foreach ($name in 'qemu-vphone', 'reims-vgpu', 'metal2vulkan') {
    $dir = if ($name -eq 'qemu-vphone') { $Fork } else { Join-Path $Graphics $name }
    $tar = Join-Path $dist "$name-$Version-source.tar.gz"
    $commit = Get-SourceCommit $dir $name
    Push-Location -LiteralPath $dir
    try {
        "Source ${name}: $commit"
        & git archive --format=tar.gz --prefix="$name-$Version/" -o $tar $commit
        if ($LASTEXITCODE -ne 0) { throw "git archive failed for $name." }
    } finally { Pop-Location }
    $sources += $tar
}

# The programs that make a phone: the libraries' sources they were built from (maker/README.md), the
# packages Swift fetched for them, and this repository's own part.
$makerSource = Join-Path $repo '_work\maker-src'
$tar = Join-Path $dist "vphone-maker-$Version-source.tar.gz"
$apple = @(Get-ChildItem -LiteralPath (Join-Path $makerSource 'src'), (Join-Path $makerSource 'swift.orig'), (Join-Path $makerSource 'pkgs') -Recurse -File |
    Where-Object { $_.Name -match '\.(ipsw|dmg|im4p|im4m|aea|img4|dylib)$|^(OpenAVB|OpenSEP)\.bin$|AppleParavirtGPU' })
if ($apple.Count) { throw "Not for a source archive: $($apple[0].FullName)" }
"Source vphone-maker: $makerSource"
& (Join-Path ([Environment]::SystemDirectory) 'tar.exe') -czf $tar --no-fflags --exclude .git --exclude .build -C $makerSource src swift.orig pkgs -C (Join-Path $makerSource 'swift\.build') checkouts -C $repo maker
if ($LASTEXITCODE -ne 0) { throw 'The archive of the maker''s sources failed.' }
$sources += $tar

& $Makensis /V2 "/DVERSION=$Version" "/DSRC=$pkg" "/DOUT=$setup" (Join-Path $here 'vphone-windows.nsi')
if ($LASTEXITCODE -ne 0) { throw 'makensis failed.' }
Get-Item (@($setup) + $sources) | ForEach-Object { '{0}  {1:N0} bytes' -f $_.Name, $_.Length }
