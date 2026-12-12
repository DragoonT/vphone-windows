# Checks what the app does with an emulator crash: the reason it shows comes from the crash record,
# and Help > Save logs for a report... puts the crashed run's log and the newest dump into its ZIP.
# No phone, no QEMU: a scratch folder with made-up files.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = [IO.File]::ReadAllText((Join-Path $root 'vphone-ctl.ps1'))
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw "vphone-ctl.ps1 does not parse: $($errors[0].Message)" }
$failures = New-Object Collections.Generic.List[string]

$def = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-EmulatorFailure' }, $true)
if (-not $def) { throw 'Get-EmulatorFailure was not found.' }
. ([scriptblock]::Create($def.Extent.Text))
$assign = $ast.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$writeLogs' }, $true)
if (-not $assign) { throw 'The $writeLogs block was not found.' }
$writeLogs = [scriptblock]::Create($assign.Right.Extent.Text.Trim().TrimStart('{').TrimEnd('}'))

Add-Type -AssemblyName System.Windows.Forms
$dir = Join-Path ([IO.Path]::GetTempPath()) ('vphone-crash-test-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $dir)
try {
    $record = @(
        'metal2vulkan: something before',
        'vphone: crash: exception 0xc0000005 at amdvlk64.dll+0x2295cb4, thread 1234 "worker"',
        'vphone: crash: access violation: read of address 0x0',
        'vphone: crash: #0 amdvlk64.dll+0x2295cb4',
        'vphone: crash: #1 qemu-system-aarch64.exe+0x1000',
        'vphone: crash: dump saved: crash-20261211-190350.dmp')
    [IO.File]::WriteAllLines((Join-Path $dir 'qemu.err.log'), $record)
    $why = Get-EmulatorFailure $dir
    if ($why -notmatch 'exception 0xc0000005 at amdvlk64\.dll') { $failures.Add("the reason does not name the exception: $why") }
    if ($why -notmatch 'dump saved') { $failures.Add("the reason does not say that a dump was saved: $why") }
    if ($why -match '#0') { $failures.Add('the reason lists stack frames') }

    [IO.File]::WriteAllLines((Join-Path $dir 'qemu.err.crash.log'), $record)
    [IO.File]::WriteAllBytes((Join-Path $dir 'crash-20261211-180000.dmp'), [byte[]](1..10))
    [IO.File]::WriteAllBytes((Join-Path $dir 'crash-20261211-190350.dmp'), [byte[]](1..20))
    (Get-Item (Join-Path $dir 'crash-20261211-180000.dmp')).LastWriteTime = (Get-Date).AddHours(-1)
    $zipPath = Join-Path $dir 'logs.zip'
    & $writeLogs $zipPath $dir 'test' 'status'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try { $entries = @($zip.Entries | ForEach-Object { $_.FullName + ':' + $_.Length }) } finally { $zip.Dispose() }
    if ($entries -notcontains 'qemu.err.crash.log:' + (Get-Item (Join-Path $dir 'qemu.err.crash.log')).Length) { $failures.Add("the ZIP lacks the crashed run's log: $($entries -join ', ')") }
    if ($entries -notcontains 'crash-20261211-190350.dmp:20') { $failures.Add("the ZIP lacks the newest dump: $($entries -join ', ')") }
    if ($entries -match 'crash-20261211-180000') { $failures.Add('the ZIP has the older dump too') }
} finally { Remove-Item -LiteralPath $dir -Recurse -Force }

if ($failures.Count) { $failures | ForEach-Object { "FAIL: $_" }; exit 1 }
'OK: the crash record gives the reason; the logs ZIP has the crashed run''s log and the newest dump only'
