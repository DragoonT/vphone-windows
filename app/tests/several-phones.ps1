# Checks what lets several phones run at once, in vphone-devices.ps1: which cores and how many guest
# CPUs each phone gets, its ports, how a running phone is read back, and that a disk in use is seen.
# No window, no phone, no QEMU. Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('vphone-several-test-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $tmp)
$oldAppData = $env:APPDATA
$script:bad = 0; $script:done = 0
function Check([string]$What, $Got, $Want) {
    $script:done++
    if ("$Got" -ne "$Want") { "FAIL: ${What}: got '$Got', expected '$Want'"; $script:bad++ }
}
try {
    $env:APPDATA = Join-Path $tmp 'appdata'
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'vphone-devices.ps1')

    # 1. The cores as Windows describes them: made-up buffers in the layout of
    # SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX (one processor group).
    Initialize-VPhoneCores
    function Read-Cores($Cores) {
        $size = 48; $len = $size * @($Cores).Count
        $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal($len)
        try {
            for ($i = 0; $i -lt $len; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($buf, $i, 0) }
            $off = 0
            foreach ($c in $Cores) {
                [Runtime.InteropServices.Marshal]::WriteInt32($buf, $off + 4, $size)
                [Runtime.InteropServices.Marshal]::WriteByte($buf, $off + 9, [byte]$c[0])
                [Runtime.InteropServices.Marshal]::WriteInt16($buf, $off + 30, [int16]1)
                [Runtime.InteropServices.Marshal]::WriteInt64($buf, $off + 32, [long]$c[1])
                $off += $size
            }
            (@([VPhoneCores2]::ReadKinds($buf, $len) | ForEach-Object { "$($_[0]):$($_[1]):$($_[2])" }) -join ' ')
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($buf) }
    }
    $p = @(for ($i = 0; $i -lt 8; $i++) { , @(1, ([long]3 -shl (2 * $i))) })
    $e = @(for ($i = 16; $i -lt 24; $i++) { , @(0, ([long]1 -shl $i)) })
    Check '8 fast cores with two threads, 8 slow ones' (Read-Cores ($p + $e)) '65535:8:16 16711680:8:8'
    Check 'the slow cores named first' (Read-Cores ($e + $p)) '65535:8:16 16711680:8:8'
    Check 'one kind of core' (Read-Cores $p) '65535:8:16'

    # 2. Shares. A kind is mask, cores, threads; a phone that runs is kind, guest CPUs.
    function Kind($m, $c, $t) { [pscustomobject]@{ Mask = [long]$m; Cores = $c; Threads = $t } }
    function Running($k, $s) { [pscustomobject]@{ Kind = $k; Smp = $s } }
    function Share($Kinds, $Others, $Smp = 0, $Phones = 1) { $r = Get-PhoneCores $Kinds $Others $Smp $Phones; "$($r.Smp) on $($r.Kind)$(if ($r.Shared) { ' shared' })" }
    $big = @((Kind 65535 8 16), (Kind 16711680 8 8))
    Check 'second phone beside a default one' (Share $big @(Running 0 8)) '6 on 1'
    Check 'third phone finds no cores' (Share $big @((Running 0 8), (Running 1 6))) '4 on -1 shared'
    Check 'first of two' (Share $big @() 0 2) '4 on 0'
    Check 'second of two' (Share $big @(Running 0 4) 0 2) '4 on 0'
    Check 'third of two goes to the slow cores' (Share $big @((Running 0 4), (Running 0 4)) 0 2) '4 on 1'
    Check 'fourth' (Share $big @((Running 0 4), (Running 0 4), (Running 1 4)) 0 2) '4 on 1'
    Check 'asked for 4, 4 are free' (Share $big @(Running 0 4) 4) '4 on 0'
    Check 'asked for 6, too many for the fast ones' (Share $big @(Running 0 4) 6) '6 on 1'
    Check 'asked for more than there is' (Share $big @(Running 0 8) 12) '12 on -1 shared'
    Check 'a shared phone counts too' (Share @(Kind 65535 8 16) @((Running 0 4), (Running -1 4))) '4 on -1 shared'
    Check 'an unknown number of guest CPUs counts as eight' (Share $big @(Running 0 0)) '6 on 1'
    Check 'six fast cores, first of two' (Share @((Kind 4095 6 12), (Kind 1044480 8 8)) @() 0 2) '4 on 0'
    Check 'six fast cores, second of two' (Share @((Kind 4095 6 12), (Kind 1044480 8 8)) @(Running 0 4) 0 2) '4 on 1'
    Check 'one kind, second beside a default one' (Share @(Kind 65535 8 16) @(Running 0 8)) '4 on -1 shared'
    Check 'cores unknown' (Share @() @(Running 0 8)) '4 on -1 shared'

    # 3. Ports.
    $hold = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $hold.Start()
    try {
        $held = $hold.LocalEndpoint.Port
        Check 'a held port is not free' (Test-PortFree $held) $false
        $r = Get-PhonePorts $held ($held + 1) $false $false @()
        Check 'the next pair is ten higher' ($r.Qmp -ge $held + 10 -and ($r.Qmp - $held) % 10 -eq 0 -and $r.Vsock -eq $r.Qmp + 1) $true
        $r = Get-PhonePorts $held 0 $true $false @()
        Check 'a given port stays, and no control port stays none' "$($r.Qmp) $($r.Vsock)" "$held 0"
        $r = Get-PhonePorts 24455 24456 $false $false @([pscustomobject]@{ Qmp = 24455; Vsock = 24456 })
        Check 'ports of a phone that has not opened them yet' ($r.Qmp -ne 24455 -and $r.Vsock -ne 24456) $true
    } finally { $hold.Stop() }

    # 4. A phone read from the emulator's command line, with a comma in the folder.
    $line = '"C:\q\qemu-system-aarch64.exe" "-smp" "6,maxcpus=7" "-bios" "D:/my, phones/one/AVPBooter.vresearch1.bin" "-drive" "file=D:/my,, phones/one/nvram.bin,if=pflash,format=raw" "-drive" "file=D:/my,, phones/one/Disk.img,if=pflash" "-qmp" "tcp:127.0.0.1:4465,server=on,wait=off" "-device" "virtio-vsock-user-pci,guest-cid=3,host-port=4466"'
    $r = Read-EmulatorArguments $line
    Check 'command line' "$($r.VM)|$($r.Qmp)|$($r.Vsock)|$($r.Smp)" 'D:/my, phones/one|4465|4466|6'
    Check 'no command line' (Read-EmulatorArguments $null).VM ''
    Check 'spellings of one folder' (Get-FolderKey ($tmp + '/A/../Phone/')) (Get-FolderKey (Join-Path $tmp 'phone'))

    # Memory that phones just started have not taken yet; this process stands in for one of them.
    $mine = (Get-Process -Id $PID).WorkingSet64 / 1GB
    Check 'memory to come' ([Math]::Abs((Get-MemoryToCome @([pscustomobject]@{ Pid = $PID }) 10) - (10 - $mine)) -lt 0.1) $true
    Check 'no memory to come from a phone that is gone or full' (Get-MemoryToCome @([pscustomobject]@{ Pid = 0x7ffffff0 }, [pscustomobject]@{ Pid = $PID }) 0.001) 0

    # 5. A disk that another program has open.
    [IO.File]::WriteAllText((Join-Path $tmp 'Disk.img'), 'x')
    Check 'disk not in use' (Test-PhoneDiskOpen $tmp) $false
    $f = [IO.File]::Open((Join-Path $tmp 'Disk.img'), 'Open', 'ReadWrite', 'ReadWrite')
    try { if ($env:OS -eq 'Windows_NT') { Check 'disk in use, opened as QEMU opens it' (Test-PhoneDiskOpen $tmp) $true } } finally { $f.Dispose() }

    # 6. What is remembered about a phone; this process stands in for the emulator.
    $me = Get-Process -Id $PID
    [void](New-Item -ItemType Directory -Force -Path $RunningFolder)
    [IO.File]::WriteAllText((Join-Path $RunningFolder '999999.json'), '{}')
    Save-RunningPhone $me @{ Pid = $PID; VM = 'D:/a, b'; Qmp = 1; Vsock = 2; Smp = 4; Kind = 1; Control = 3; DropFile = 'x'; NoBar = $false }
    Check 'one file per running phone, old ones go' (@([IO.Directory]::GetFiles($RunningFolder)).Count) 1
    function Get-Process { param($Name, $Id, $ErrorAction) Microsoft.PowerShell.Management\Get-Process -Id $PID }
    $r = @(Get-RunningPhones)
    Check 'read back' "$($r.Count)|$($r[0].VM)|$($r[0].Qmp)|$($r[0].Vsock)|$($r[0].Smp)|$($r[0].Kind)|$($r[0].Control)" '1|D:/a, b|1|2|4|1|3'
} finally {
    $env:APPDATA = $oldAppData
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:bad) { exit 1 }
"OK: $($script:done) checks of cores, ports, disk and running phones"
