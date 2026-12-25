# Get-PcCheck on made-up PCs, and Update-MakeState / Get-MakeProgress on the lines a maker's log has
# (the forms are those of a real log of 2026-12-10). No WSL, no phone. Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'vphone-devices.ps1')
function Assert([bool]$Ok, [string]$What) { if (-not $Ok) { throw "FAILED: $What" } }
function Pc($cores, $memory, $cards, $free, $wsl) { [pscustomobject]@{ Cores = $cores; MemoryGB = $memory; Cards = @($cards); Drive = 'D:\'; FreeGB = $free; SystemDrive = 'C:'; SystemFreeGB = 30; Wsl = $wsl } }
function Levels($check) { (@($check) | ForEach-Object { $_.Level }) -join ' ' }

# The test machine: nothing to say.
$c = Get-PcCheck (Pc 8 32 'NVIDIA GeForce RTX 4080 SUPER' 300 $true) 150 $true
Assert ((Levels $c) -eq 'ok ok ok ok ok ok') "test machine: $(Levels $c)"
# Six performance cores, 16 GB, AMD only, too little space, no WSL.
$c = Get-PcCheck (Pc 6 16 @('AMD Radeon RX 9060 XT', 'AMD Radeon(TM) Graphics') 90 $false) 150 $true
Assert ((Levels $c) -eq 'note note note problem ok problem') "small PC: $(Levels $c)"
Assert ($c[0].Text -match 'gets 6 processors') 'six cores named'
Assert ($c[2].Text -match 'noise') 'AMD noise named'
Assert ($c[3].Text -match '90 GiB.*150') 'space named'
# Without WSL nothing is said about it.
$c = Get-PcCheck (Pc 6 16 'NVIDIA GeForce RTX 4070' 90 $false) 74
Assert ((Levels $c) -eq 'note note ok ok ok') "small PC, no WSL needed: $(Levels $c)"
Assert ((Format-PcCheck $c) -notmatch 'WSL') 'WSL not named'
# AMD beside NVIDIA counts as NVIDIA; Intel alone is untried; nothing read is a note, never a stop.
Assert ((Get-PcCheck (Pc 8 32 @('AMD Radeon(TM) Graphics', 'NVIDIA GeForce RTX 4070') 0 $true))[2].Level -eq 'ok') 'AMD + NVIDIA'
Assert ((Get-PcCheck (Pc 8 32 'Intel(R) Arc(TM) Graphics' 0 $true))[2].Text -match 'not tried') 'Intel'
$c = Get-PcCheck (Pc 0 0 @() -1 $true)
Assert ((Levels $c) -eq 'note note note') "nothing read: $(Levels $c)"
Assert ((Get-PcCheck (Pc 2 8 'NVIDIA' 0 $true))[0].Level -eq 'problem' -and (Get-PcCheck (Pc 2 8 'NVIDIA' 0 $true))[1].Level -eq 'problem') 'two cores, 8 GB'
# System drive is independent of the destination and advisory at the 20 GiB boundary.
foreach ($free in 0, 19, 20, 21, -1) {
    $pc = Pc 8 32 'NVIDIA' 300 $true
    $pc.SystemFreeGB = $free
    $c = Get-PcCheck $pc 150 $true
    $expected = if ($free -ge 20) { 'ok' } else { 'note' }
    Assert ($c[4].Level -eq $expected) "system drive level at $free"
    if ($free -ge 0) { Assert ($c[4].Text -match 'C:.*20 GiB') "system drive guidance at $free" }
    else { Assert ($c[4].Text -match 'could not be read') 'unknown system drive space' }
    Assert ($c[3].Level -eq 'ok') 'destination space independent'
}
# The facts of this PC can be read, and formatted.
$facts = Get-PcFacts $env:TEMP
Assert ($facts.MemoryGB -gt 0 -and $facts.FreeGB -ge 0) 'facts of this PC'
Assert ((Format-PcCheck (Get-PcCheck $facts 150)) -match '(?m)^(OK|Note|Problem) +Processor') 'format'

$e = [char]27; $go = [char]0x25B6; $dot = [char]0x2022
$t0 = [datetime]'2026-12-10 10:00:00'
$s = @{}
Assert ((Get-MakeProgress $s 'iPhone17,3' $t0) -eq '') 'nothing before the first step'
Update-MakeState $s @('STEP 1/6 Check prerequisites', 'PROGRESS PC: Memory: 32 GB.') $t0
$text = Get-MakeProgress $s 'iPhone17,3' $t0
Assert ($text -eq 'Step 1 of 6: Check prerequisites. The phone itself takes about 25 min after this on a PC like the test PC, plus the firmware download.') "step 1: $text"
Update-MakeState $s @('STEP 5/6 Download firmware and make phone', "$e[1;34m==>$e[0m $go sanity", "$e[1;34m==>$e[0m   sanity took 0 min 0 s", "$e[1;34m==>$e[0m $go firmware") $t0
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(7)
Assert ($text -eq 'Step 5 of 6, part 3 of 9: Download the firmware (as fast as the connection). 7 min so far. About 25 min after the download.') "download: $text"
Update-MakeState $s @("$e[1;34m==>$e[0m   firmware took 9 min 0 s", "$e[1;34m==>$e[0m $go restore") $t0.AddMinutes(10)
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(15)
Assert ($text -eq 'Step 5 of 6, part 7 of 9: Install iOS. 5 min so far. About 20 min left on a PC like the test PC.') "restore: $text"
# A long restore does not stretch what is left.
Update-MakeState $s @("$e[1;34m==>$e[0m   restore took 37 min 40 s", "$e[1;34m==>$e[0m $go cfw") $t0.AddMinutes(48)
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(50)
Assert ($text -match 'part 8 of 9: Set iOS up\. 2 min so far\. About 10 min left on a PC like the test PC\.$') "cfw: $text"
# Far past its time: says so and still gives a time.
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(48 + 200)
Assert ($text -match 'taking longer than on the test PC\. About 5 min left on a PC like the test PC\.$') "overrun: $text"
Update-MakeState $s @("$e[1;34m==>$e[0m   cfw took 80 min 0 s", 'PROGRESS Step 5 finished in 2:08:00.', 'STEP 6/6 Copy phone to Windows and verify') $t0.AddMinutes(128)
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(129)
Assert ($text -eq 'Step 6 of 6, part 9 of 9: Copy the phone to Windows. 1 min so far. About 5 min left on a PC like the test PC.') "copy: $text"
# A resumed creation: finished parts are skipped, and an iPhone Duo has times of its own.
$s = @{}
Update-MakeState $s @('STEP 5/6 Download firmware and make phone', "$e[1;34m==>$e[0m   $dot restore  (already done)", "$e[1;34m==>$e[0m $go cfw") $t0
$text = Get-MakeProgress $s 'iPhone19,4' $t0
Assert ($text -match 'part 8 of 9: .* 0 min so far\. About 15 min left on a PC like the test PC\.$') "resumed Duo: $text"
# The same creation as a list of steps.
$s = @{}
$list = Get-MakeSteps $s 'iPhone17,3' $t0
Assert ($list.Lines[0] -eq "Now`tPrepare WSL and the tools" -and $list.Lines.Count -eq 10 -and $list.Fraction -eq 0) "steps before the log: $($list.Lines[0])"
Update-MakeState $s @('STEP 3/6 Get the tools') $t0
Assert ((Get-MakeSteps $s 'iPhone17,3' $t0).Lines[0] -eq "Now`tPrepare WSL and the tools (step 3 of 6: Get the tools)") 'steps in step 3'
Update-MakeState $s @('STEP 5/6 Download firmware and make phone', "$e[1;34m==>$e[0m   $dot sanity  (already done)", "$e[1;34m==>$e[0m   firmware took 9 min 0 s", "$e[1;34m==>$e[0m   restore took 19 min 14 s", "$e[1;34m==>$e[0m $go cfw") $t0
$list = Get-MakeSteps $s 'iPhone17,3' $t0.AddMinutes(12)
Assert ($list.Lines[0] -eq "Done`tPrepare WSL and the tools") "steps: $($list.Lines[0])"
Assert ($list.Lines[1] -eq "Done`tCheck the tools: already done") "steps: $($list.Lines[1])"
Assert ($list.Lines[3] -eq "Done`tDownload the firmware: 9 min") "steps: $($list.Lines[3])"
Assert ($list.Lines[7] -eq "Done`tInstall iOS: 19 min") "steps: $($list.Lines[7])"
Assert ($list.Lines[8] -match "^Now`tSet iOS up: 12 min so far; about \d+ min on the test PC$") "steps: $($list.Lines[8])"
Assert ($list.Lines[9] -match "^`tCopy the phone to Windows: about 4 min on the test PC$") "steps: $($list.Lines[9])"
Assert ($list.Fraction -gt 0.7 -and $list.Fraction -lt 0.9) "steps fraction: $($list.Fraction)"
Update-MakeState $s @("$e[1;34m==>$e[0m   cfw took 30 min 0 s", 'STEP 6/6 Copy phone to Windows and verify') $t0.AddMinutes(40)
$list = Get-MakeSteps $s 'iPhone17,3' $t0.AddMinutes(41)
Assert ($list.Lines[9] -match "^Now`tCopy the phone to Windows: 1 min so far" -and $list.Fraction -gt 0.8) "steps at the copy: $($list.Lines[9]) $($list.Fraction)"
# A creation without WSL has its own parts.
$s = @{ Of = 2 }
$list = Get-MakeSteps $s 'iPhone17,3' $t0
Assert ($list.Lines[0] -eq "Now`tCheck this PC" -and $list.Lines.Count -eq 9 -and $list.Fraction -eq 0) "Windows, before the log: $($list.Lines[0])"
Update-MakeState $s @('STEP 1/2 Check this PC') $t0
Assert ((Get-MakeProgress $s 'iPhone17,3' $t0) -match '^Step 1 of 2: Check this PC\. The phone itself takes about \d+ min after this') 'Windows, step 1'
Update-MakeState $s @('STEP 2/2 Make the phone', "==> $go firmware", '==>   firmware took 9 min 0 s', "==>   $dot prepare  (already done)", "==> $go restore") $t0
$text = Get-MakeProgress $s 'iPhone17,3' $t0.AddMinutes(4)
Assert ($text -match '^Part 6 of 8: Install iOS\. 4 min so far\. About \d+ min left on a PC like the test PC\.$') "Windows, restore: $text"
$list = Get-MakeSteps $s 'iPhone17,3' $t0.AddMinutes(4)
Assert ($list.Lines[0] -eq "Done`tCheck this PC" -and $list.Lines[1] -eq "Done`tDownload the firmware: 9 min" -and $list.Lines[4] -eq "Done`tUnpack the firmware: already done") "Windows, steps: $($list.Lines -join '; ')"
# Its own list of parts names every part that vphone_make.py writes, in the same order.
$program = [IO.File]::ReadAllText((Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'maker\vphone_make.py'))
$keys = @([regex]::Matches([regex]::Match($program, 'PIPE = \[(.+)\]').Groups[1].Value, "\('([a-z-]+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne 'move' })
Assert (($keys -join ' ') -eq (@($MakePartsWindows | ForEach-Object { $_.Key }) -join ' ')) "parts: $($keys -join ' ')"
'pc-check-progress: passed'
