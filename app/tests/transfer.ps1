# Runs the real vphone-transfer.ps1 on small fake phones. No QEMU, no phone, no network.
# Needs Windows PowerShell 5.1. The UNC check is skipped when \\localhost\<drive>$ is closed.
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'vphone-transfer.ps1'
$work = Join-Path $env:TEMP ('vphone-transfer-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$failures = New-Object Collections.Generic.List[string]
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { "ok   $Name" } else { "FAIL $Name $Detail"; $failures.Add($Name) }
}
function New-Phone([string]$Dir) {
    [void][IO.Directory]::CreateDirectory($Dir)
    $bytes = New-Object byte[] 300000; (New-Object Random 7).NextBytes($bytes)
    [IO.File]::WriteAllBytes((Join-Path $Dir 'Disk.img'), $bytes)
    foreach ($n in 'nvram.bin', 'ecid', 'AVPBooter.vresearch1.bin', 'AVPSEPBooter.vresearch1.bin') {
        [IO.File]::WriteAllText((Join-Path $Dir $n), "data of $n")
    }
    [IO.File]::WriteAllText((Join-Path $Dir 'config.plist'), '<?xml version="1.0"?><plist version="1.0"><dict></dict></plist>')
    [void][IO.Directory]::CreateDirectory((Join-Path $Dir 'SEPStorage'))
    [IO.File]::WriteAllText((Join-Path $Dir 'SEPStorage\a'), 'sep')
}
function Run-Transfer([string[]]$ArgList, [string]$Log) {
    $ErrorActionPreference = 'Continue'   # the script writes its failure to stderr
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script @ArgList -Log $Log 2>&1 | Out-String
    $tail = ''
    if (Test-Path -LiteralPath $Log) { $tail = (Get-Content -LiteralPath $Log | Select-Object -Last 1) }
    [pscustomobject]@{ Code = $LASTEXITCODE; Last = $tail; Out = $out }
}
try {
    "PowerShell $($PSVersionTable.PSVersion)"
    $phone = Join-Path $work 'phone'; New-Phone $phone
    [void][IO.Directory]::CreateDirectory((Join-Path $phone 'controls'))
    [IO.File]::WriteAllText((Join-Path $phone 'controls\My controls.txt'), 'bind key')

    # 1. The per-phone controls folder survives export + import.
    $zip = Join-Path $work 'a.zip'
    $r = Run-Transfer @('-Export', '-VM', $phone, '-File', $zip) (Join-Path $work 'l1.log')
    Check 'export succeeds' ($r.Code -eq 0) $r.Last
    $back = Join-Path $work 'back'
    $r = Run-Transfer @('-Import', '-VM', $back, '-File', $zip) (Join-Path $work 'l2.log')
    Check 'import succeeds' ($r.Code -eq 0) $r.Last
    $got = Join-Path $back 'controls\My controls.txt'
    Check 'controls profile kept' ((Test-Path -LiteralPath $got) -and ([IO.File]::ReadAllText($got) -eq 'bind key'))

    # 2. A leftover .part from a killed export does not block the next export.
    $zip2 = Join-Path $work 'b.zip'
    [IO.File]::WriteAllText("$zip2.part", 'left over')
    $r = Run-Transfer @('-Export', '-VM', $phone, '-File', $zip2) (Join-Path $work 'l3.log')
    Check 'export over stale .part' (($r.Code -eq 0) -and (Test-Path -LiteralPath $zip2) -and -not (Test-Path -LiteralPath "$zip2.part")) $r.Last

    # 3. Import into a UNC folder (\\localhost\C$\...).
    $drive = $work.Substring(0, 1)
    $unc = '\\localhost\' + $drive + '$' + $work.Substring(2) + '\unc-target'
    if (Test-Path -LiteralPath ('\\localhost\' + $drive + '$')) {
        $r = Run-Transfer @('-Import', '-VM', $unc, '-File', $zip) (Join-Path $work 'l4.log')
        Check 'import to a UNC folder' (($r.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $work 'unc-target\Disk.img'))) $r.Last
    } else { 'skip import to a UNC folder (admin share closed)' }

    # 4. A ZIP from Compress-Archive on 5.1 marks folders with a backslash.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $foreign = Join-Path $work 'foreign.zip'
    $fs = [IO.File]::Create($foreign); $za = New-Object IO.Compression.ZipArchive($fs, 'Create')
    foreach ($n in 'Disk.img', 'nvram.bin', 'ecid', 'config.plist', 'AVPBooter.vresearch1.bin', 'AVPSEPBooter.vresearch1.bin') {
        $e = $za.CreateEntry($n); $s = $e.Open(); $b = [IO.File]::ReadAllBytes((Join-Path $phone $n)); $s.Write($b, 0, $b.Length); $s.Dispose()
    }
    [void]$za.CreateEntry('SEPStorage2\empty\'); $za.Dispose(); $fs.Dispose()
    $fo = Join-Path $work 'foreign-out'
    $r = Run-Transfer @('-Import', '-VM', $fo, '-File', $foreign) (Join-Path $work 'l5.log')
    Check 'foreign zip imports' ($r.Code -eq 0) $r.Last
    Check 'backslash entry becomes a folder' (Test-Path -LiteralPath (Join-Path $fo 'SEPStorage2\empty') -PathType Container)

    # 5. A copy is a phone of its own: same files, another ECID in both places, a sparse disk; the source is untouched.
    $src = Join-Path $work 'src'; New-Phone $src
    [IO.File]::WriteAllText((Join-Path $src 'ecid'), "0x21c3da2a821152b4`n")
    [IO.File]::WriteAllText((Join-Path $src 'config.plist'), "<?xml version=""1.0""?><plist version=""1.0""><dict><key>machineIdentifier</key>`n<data>`nYnBsaXN0MDDRAQJURUNJRBMhw9oqghFStAgLEAAAAAAAAAEBAAAAAAAAAAMAAAAAAAAA`nAAAAAAAAAAAZ`n</data></dict></plist>")
    [IO.File]::WriteAllText((Join-Path $src 'serial.log'), 'log')
    [void][IO.Directory]::CreateDirectory((Join-Path $src 'iPhone17,3_27.0.1_24A446_Restore'))
    $big = [IO.File]::Open((Join-Path $src 'Disk.img'), 'Create', 'ReadWrite')
    & fsutil.exe sparse setflag (Join-Path $src 'Disk.img') 2>$null | Out-Null
    $big.Dispose(); & fsutil.exe sparse setflag (Join-Path $src 'Disk.img') | Out-Null
    $big = [IO.File]::Open((Join-Path $src 'Disk.img'), 'Open', 'ReadWrite'); $big.SetLength(1GB)
    $mark = New-Object byte[] 70000; (New-Object Random 9).NextBytes($mark)
    foreach ($at in 0, 300MB, (1GB - 70000)) { $big.Position = $at; $big.Write($mark, 0, $mark.Length) }
    $big.Dispose()
    $before = (Get-FileHash -LiteralPath (Join-Path $src 'Disk.img')).Hash
    # An export of a disk that was written a moment ago has its data too (on a busy drive it could be missing).
    $r = Run-Transfer @('-Export', '-VM', $src, '-File', (Join-Path $work 'fresh.zip')) (Join-Path $work 'l5b.log')
    $z = [IO.Compression.ZipFile]::OpenRead((Join-Path $work 'fresh.zip')); $es = $z.GetEntry('Disk.img').Open(); $sha = [Security.Cryptography.SHA256]::Create()
    $exported = [BitConverter]::ToString($sha.ComputeHash($es)).Replace('-', ''); $es.Dispose(); $z.Dispose()
    Check 'exported disk is the same' ($exported -eq $before) $exported
    $copy = Join-Path $work 'new\copy, two'
    $r = Run-Transfer @('-Copy', '-VM', $src, '-File', $copy) (Join-Path $work 'l6.log')
    Check 'copy succeeds' ($r.Code -eq 0) $r.Last
    $after = (Get-FileHash -LiteralPath (Join-Path $copy 'Disk.img')).Hash
    Check 'copied disk is the same' ($after -eq $before) "$after, not $before; source now $((Get-FileHash -LiteralPath (Join-Path $src 'Disk.img')).Hash) $(& fsutil.exe sparse queryrange (Join-Path $src 'Disk.img'))"
    $ranges = & fsutil.exe sparse queryrange (Join-Path $copy 'Disk.img') | Out-String
    Check 'copied disk is sparse' (([regex]::Matches($ranges, '0x')).Count -eq 6) $ranges
    Check 'nvram and SEPStorage are the same' (([IO.File]::ReadAllText((Join-Path $copy 'nvram.bin')) -eq 'data of nvram.bin') -and ([IO.File]::ReadAllText((Join-Path $copy 'SEPStorage\a')) -eq 'sep'))
    $new = [IO.File]::ReadAllText((Join-Path $copy 'ecid')).Trim()
    [xml]$x = [IO.File]::ReadAllText((Join-Path $copy 'config.plist'))
    $id = [Convert]::FromBase64String($x.plist.dict.data)
    Check 'another ECID' (($new -match '^0x[1-7][0-9a-f]{15}$') -and ($new -ne '0x21c3da2a821152b4')) $new
    Check 'the same ECID in config.plist' (('0x' + [BitConverter]::ToString($id, 17, 8).Replace('-', '').ToLower() -eq $new) -and $id.Length -eq 60) "$($id.Length)"
    Check 'the source keeps its ECID' ([IO.File]::ReadAllText((Join-Path $src 'ecid')).Trim() -eq '0x21c3da2a821152b4')
    Check 'no logs, but the iOS version' (-not (Test-Path -LiteralPath (Join-Path $copy 'serial.log')) -and (Test-Path -LiteralPath (Join-Path $copy 'iPhone17,3_27.0.1_24A446_Restore')))
    $r = Run-Transfer @('-Copy', '-VM', $src, '-File', $copy) (Join-Path $work 'l7.log')
    Check 'a folder in use is refused' (($r.Code -eq 1) -and ($r.Last -match 'new or empty folder') -and (Test-Path -LiteralPath (Join-Path $copy 'Disk.img'))) $r.Last
    $r = Run-Transfer @('-Copy', '-VM', $src, '-File', (Join-Path $src 'inside')) (Join-Path $work 'l8.log')
    Check 'a folder inside the phone is refused' (($r.Code -eq 1) -and ($r.Last -match 'outside the phone folder')) $r.Last
    $held = [IO.File]::Open((Join-Path $src 'Disk.img'), 'Open', 'ReadWrite', 'ReadWrite')
    $r = Run-Transfer @('-Copy', '-VM', $src, '-File', (Join-Path $work 'c3')) (Join-Path $work 'l9.log')
    $held.Dispose()
    Check 'a running phone is refused' (($r.Code -eq 1) -and ($r.Last -match 'Shut it down first') -and -not (Test-Path -LiteralPath (Join-Path $work 'c3'))) $r.Last
    [IO.File]::WriteAllText((Join-Path $work 'l10.log.cancel'), 'cancel')
    $r = Run-Transfer @('-Copy', '-VM', $src, '-File', (Join-Path $work 'c4')) (Join-Path $work 'l10.log')
    Check 'a cancelled copy leaves nothing' (($r.Code -eq 1) -and -not (Test-Path -LiteralPath (Join-Path $work 'c4'))) $r.Last
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { "FAILED: $($failures -join ', ')"; exit 1 }
'All transfer checks passed'
