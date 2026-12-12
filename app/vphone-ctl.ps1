# vphone-ctl: talk to vphoned (the control daemon inside iOS) from Windows.
#
#   vphone-ctl.ps1 -Button home|power|wake|volume-up|volume-down|mute
#   vphone-ctl.ps1 -Unlock
#   vphone-ctl.ps1 -Clock            set the guest clock from this PC
#   vphone-ctl.ps1 -Stop             shut iOS down cleanly; QEMU exits by itself
#   vphone-ctl.ps1 -Install App.ipa [-Launch bundle.id]
#   vphone-ctl.ps1 -Screenshot out.jpg
#   vphone-ctl.ps1 -Rpc method -Params '{"k":"v"}'
#   vphone-ctl.ps1 -Attend           the phone's window: menu bar, picture, status bar; waits for
#                                    boot, then syncs the clock and unlocks
#   vphone-ctl.ps1 -Bar              the same window for a phone that is already running
#
# QEMU's virtio-vsock-user-pci listens on 127.0.0.1:<Port>; a connection starts
# with "CONNECT 1339`n" and then carries plain HTTP to vphoned.
param(
    [int]$Port = 4456,
    [string]$Button, [switch]$Unlock, [switch]$Clock, [switch]$Stop,
    [string]$Install, [string]$Launch, [string]$Screenshot, [string]$Rpc, [string]$Params = '{}',
    [switch]$Attend, [switch]$Bar, [int]$QemuPid = 0, [string]$DropFile, [string]$VM, [int]$Qmp = 4455, [int]$Control = 0
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'vphone-transfer-ui.ps1')
. (Join-Path $PSScriptRoot 'vphone-devices.ps1')

function Format-VphonedError([string]$Message) {
    if ($Message -match 'force_required') {
        return "$Message`nThis action requires confirmation. Confirm the action before repeating the RPC with force: true; it has not been retried automatically."
    }
    return $Message
}

function Get-InstallFailure([string]$Text) {
    $Text = ($Text -replace '(?m)^Uploaded \d+ / \d+ bytes\s*', '').Trim()
    $plain = $Text
    $first = $Text.IndexOf('{'); $last = $Text.LastIndexOf('}')
    if ($first -ge 0 -and $last -gt $first) {
        try {
            $errorObject = $Text.Substring($first, $last - $first + 1) | ConvertFrom-Json
            if ($errorObject.error) { $errorObject = $errorObject.error }
            if ($errorObject.code -or $errorObject.message) {
                $plain = "$($errorObject.code): $($errorObject.message)".Trim(':', ' ')
            }
        } catch {}
    }
    if ($plain -match 'encrypt|FairPlay|DRM') { return 'This app is encrypted and cannot be installed.' }
    if ($plain -match 'not.*\.ipa|expected.*\.ipa|invalid.ipa|invalid.*archive') { return 'Choose a valid .ipa app file.' }
    if ($plain -match 'timed? ?out|timeout') { return 'The phone took too long to respond; try again.' }
    if ($plain -match 'refused|not.ready|not up yet|did not accept|unreachable|not connected|no connection') { return 'The phone is not ready; wait for iOS to start and try again.' }
    if (-not $plain) { return 'The installer exited without a result.' }
    $line = ($plain -split '\r?\n')[0].Trim()
    if ($line.Length -gt 160) { $line = $line.Substring(0, 157) + '...' }
    return $line
}

function Invoke-VphonedHttp([string]$Method, [string]$Path, [string]$Body, [int]$TimeoutMs = 40000, [string]$Upload) {
    $c = New-Object Net.Sockets.TcpClient
    $file = $null; $ms = $null
    try {
        $c.NoDelay = $true
        $pending = $c.BeginConnect('127.0.0.1', $Port, $null, $null)
        try {
            if (-not $pending.AsyncWaitHandle.WaitOne($TimeoutMs)) { throw 'connection timed out' }
            $c.EndConnect($pending)
        } finally { $pending.AsyncWaitHandle.Close() }
        $s = $c.GetStream(); $s.ReadTimeout = $TimeoutMs; $s.WriteTimeout = $TimeoutMs
        $hello = [Text.Encoding]::ASCII.GetBytes("CONNECT 1339`n")
        $s.Write($hello, 0, $hello.Length)
        $line = New-Object Text.StringBuilder
        while ($true) {
            $b = $s.ReadByte()
            if ($b -lt 0) { throw 'the guest did not accept the connection (vphoned not up yet?)' }
            if ($b -eq 10) { break }
            [void]$line.Append([char]$b)
            if ($line.Length -gt 65536) { throw 'bridge reply too large' }
        }
        if (-not $line.ToString().StartsWith('OK')) { throw "bridge said: $line" }
        $head = "$Method $Path HTTP/1.1`r`nHost: localhost`r`nConnection: close`r`n"
        $data = [byte[]]@()
        if ($Upload) {
            $file = [IO.File]::OpenRead($Upload)
            $head += "Content-Type: application/octet-stream`r`nContent-Length: $($file.Length)`r`n"
        } elseif ($Body) {
            $data = [Text.Encoding]::UTF8.GetBytes($Body)
            $head += "Content-Type: application/json`r`nContent-Length: $($data.Length)`r`n"
        }
        $req = [Text.Encoding]::ASCII.GetBytes($head + "`r`n")
        $s.Write($req, 0, $req.Length)
        # Never half-close: vphoned drops a connection whose write side is shut.
        if ($file) {
            $buf = New-Object byte[] (1024 * 1024)
            $sent = [long]0; $last = [Diagnostics.Stopwatch]::StartNew()
            while ($sent -lt $file.Length) {
                $n = $file.Read($buf, 0, [int][math]::Min($buf.Length, $file.Length - $sent))
                if ($n -le 0) { throw 'upload file changed while reading' }
                $s.Write($buf, 0, $n); $sent += $n
                if ($last.ElapsedMilliseconds -ge 1000) {
                    [Console]::Error.WriteLine("Uploaded $sent / $($file.Length) bytes"); $last.Restart()
                }
            }
            [Console]::Error.WriteLine("Uploaded $sent / $($file.Length) bytes")
        } elseif ($data.Length) { $s.Write($data, 0, $data.Length) }
        $head = New-Object Text.StringBuilder
        while (-not $head.ToString().EndsWith("`r`n`r`n")) {
            $b = $s.ReadByte()
            if ($b -lt 0) { throw 'incomplete HTTP headers' }
            [void]$head.Append([char]$b)
            if ($head.Length -gt 65536) { throw 'HTTP headers too large' }
        }
        $headers = $head.ToString()
        if ($headers -notmatch '^HTTP/1\.[01] (\d{3})') { throw 'invalid HTTP reply' }
        $status = [int]$Matches[1]
        $lengths = [regex]::Matches($headers, '(?im)^Content-Length:\s*(\d+)\s*\r$')
        if ($lengths.Count -ne 1) { throw 'missing or invalid Content-Length' }
        $left = [long]$lengths[0].Groups[1].Value
        $ms = New-Object IO.MemoryStream
        $buf = New-Object byte[] 65536
        while ($left -gt 0) {
            $n = $s.Read($buf, 0, [int][math]::Min($buf.Length, $left))
            if ($n -le 0) { throw 'incomplete HTTP body' }
            $ms.Write($buf, 0, $n); $left -= $n
        }
        $text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
        if ($status -lt 200 -or $status -ge 300) { throw (Format-VphonedError "HTTP ${status}: $text") }
        return $text
    } finally {
        if ($file) { $file.Dispose() }
        if ($ms) { $ms.Dispose() }
        $c.Close()
    }
}
function Invoke-Vphoned([string]$Name, $Arguments = @{}, [int]$TimeoutMs = 40000) {
    $body = @{ method = $Name; params = $Arguments; id = 1 } | ConvertTo-Json -Depth 8 -Compress
    $r = Invoke-VphonedHttp 'POST' '/v1/rpc' $body $TimeoutMs | ConvertFrom-Json
    if ($r.PSObject.Properties['error']) { throw (Format-VphonedError "${Name}: $($r.error | ConvertTo-Json -Depth 20 -Compress)") }
    if ($r.PSObject.Properties['result']) { return $r.result }
    return $r
}
# The phone's ring/silent switch (an iPhone 16's Action button set to Silent Mode): HID telephony
# page 11, usage 45. Each press switches Silent Mode, as on the phone. iOS refuses vphoned's own
# "mute" button, which mutes the media volume instead.
function Switch-SilentMode {
    [void](Invoke-Vphoned 'input.hid' @{ page = 11; usage = 45; down = $true })
    Start-Sleep -Milliseconds 100
    [void](Invoke-Vphoned 'input.hid' @{ page = 11; usage = 45; down = $false })
}

function Install-VphoneApp([string]$Path, [string]$Launch) {
    $full = (Get-Item -LiteralPath $Path).FullName
    if ([IO.Path]::GetExtension($full) -ine '.ipa') { throw 'expected an .ipa file' }
    $guest = '/var/root/Library/Caches/' + [IO.Path]::GetFileName($full)
    $url = '/v1/files/content?path=' + [Uri]::EscapeDataString($guest)
    [void](Invoke-VphonedHttp 'PUT' $url $null 120000 $full)
    Invoke-Vphoned 'apps.install' @{ path = $guest } 600000
    if ($Launch) {
        # iOS refuses to open an app while the phone is locked, and it locks itself when idle.
        try { [void](Invoke-Vphoned 'screen.unlock' @{} 8000); Start-Sleep -Seconds 2 } catch {}
        try { Invoke-Vphoned 'apps.launch' @{ bundle_id = $Launch } }
        catch { "Installed, but could not open it: $($_.Exception.Message)" }
    }
}
function Test-VphonedReady {
    try { return ((Invoke-VphonedHttp 'GET' '/v1/health' $null 8000 | ConvertFrom-Json).status -eq 'ok') } catch { return $false }
}

function Save-VphoneScreenshot([string]$Path) {
    $r = Invoke-Vphoned 'screen.screenshot'
    [IO.File]::WriteAllBytes($Path, [Convert]::FromBase64String($r.data))
}

# Stop or continue the whole virtual phone through QEMU's own control port ('stop' or 'cont').
function Invoke-Qmp([string]$Command) {
    $c = New-Object Net.Sockets.TcpClient
    try {
        $c.Connect('127.0.0.1', $Qmp)
        $s = $c.GetStream(); $s.ReadTimeout = 5000
        $in = New-Object IO.StreamReader($s); $out = New-Object IO.StreamWriter($s); $out.AutoFlush = $true
        [void]$in.ReadLine()
        foreach ($x in 'qmp_capabilities', $Command) {
            $out.WriteLine('{"execute":"' + $x + '"}')
            do {
                $line = $in.ReadLine()
                if ($null -eq $line) { throw 'the emulator closed the connection' }
                $r = $line | ConvertFrom-Json
            } until ($r.PSObject.Properties['return'] -or $r.PSObject.Properties['error'])
            if ($r.PSObject.Properties['error']) { throw $r.error.desc }
        }
    } finally { $c.Close() }
}

function Sync-VphoneClock {
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0
    Invoke-Vphoned 'time.clock' @{ time = $now }
}

# The fold's angle in degrees, or nothing while iOS has not set the hinge yet.
function Get-VphoneFold {
    $o = Invoke-Vphoned 'display.orientation' @{} 10000
    if ($o.PSObject.Properties['fold_angle'] -and $null -ne $o.fold_angle) { return [double]$o.fold_angle }
}
# Open a closed foldable phone, or close an open one. Closing goes through half open: straight from
# open, iOS takes the closed hinge but stays on the inner display. Returns whether it is open now.
function Switch-VphoneFold {
    $angle = Get-VphoneFold
    if ($null -ne $angle -and $angle -ge 90) {
        [void](Invoke-Vphoned 'display.posture' @{ position = 'book' })
        Start-Sleep -Milliseconds 1500
        [void](Invoke-Vphoned 'display.posture' @{ position = 'closed' })
        return $false
    }
    [void](Invoke-Vphoned 'display.posture' @{ position = 'open' })
    return $true
}

# Why the emulator ended by itself, from the end of its log; nothing after a normal shutdown.
function Get-EmulatorFailure([string]$Folder) {
    $path = Join-Path $Folder 'qemu.err.log'
    if (-not (Test-Path -LiteralPath $path)) { return }
    $lines = @(Get-Content -LiteralPath $path -Tail 120 -Encoding UTF8 |
        Where-Object { $_ -match 'fatal:|panicked at|Insufficient system resources|device creation: (stage|device)=|vphone: crash: (exception|access violation|dump saved)' } | Select-Object -Last 3 |
        ForEach-Object { if ($_.Length -gt 300) { $_.Substring(0, 300) + '...' } else { $_ } })
    if ($lines.Count) { $lines -join "`n" }
}
# Whether the phone's boot loader gave up: its log ends at iBoot's recovery prompt.
function Test-RecoveryMode([string]$Folder) {
    $path = Join-Path $Folder 'serial.log'
    if (-not [IO.File]::Exists($path)) { return $false }
    $s = New-Object IO.FileStream($path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        [void]$s.Seek(-[math]::Min($s.Length, 4096), 'End')
        return (New-Object IO.StreamReader($s)).ReadToEnd().Contains('Entering recovery mode')
    } finally { $s.Dispose() }
}

function Get-VphoneApps {
    $rows = New-Object Collections.ArrayList
    $arguments = @{}; $seen = @{}; $pagingNote = ''
    for ($page = 0; $page -lt 10; $page++) {
        $r = Invoke-Vphoned 'apps.list' $arguments 5000
        $batch = $r
        if ($null -ne $r) {
            foreach ($key in @('apps', 'applications', 'items')) {
                if ($r.PSObject.Properties[$key]) { $batch = $r.$key; break }
            }
        }
        foreach ($app in @($batch)) {
            if ($null -eq $app -or -not $app.bundle_id -or $seen.ContainsKey($app.bundle_id)) { continue }
            $seen[$app.bundle_id] = $true
            $path = [string]$app.bundle_path
            if (-not $path) { $path = [string]$app.path }
            $system = $path -cnotmatch '^/(private/)?var/containers/Bundle/Application/'
            $app | Add-Member -NotePropertyName vphone_system -NotePropertyValue $system -Force
            [void]$rows.Add($app)
        }
        $cursor = $r.next_cursor
        if (-not $cursor) {
            if ($r.truncated) { $pagingNote = 'The app list is incomplete: the daemon returned no next_cursor.' }
            break
        }
        $arguments = @{ cursor = $cursor }
        if ($page -eq 9) { $pagingNote = 'The app list is incomplete: stopped after 10 pages.' }
    }
    return @{ apps = @($rows | Sort-Object vphone_system, name, bundle_id); note = $pagingNote }
}

# $Later runs a script in the background and then a second one here (see Show-VphoneShell).
function Show-VphoneApps($Owner, $Found, $Later) {
    $rows = New-Object Collections.ArrayList
    $rows.AddRange(@($Found.apps)); $pagingNote = $Found.note
    $d = New-Object Windows.Forms.Form
    $d.Text = 'Apps'; $d.Size = New-Object Drawing.Size(520, 440); $d.StartPosition = 'CenterParent'
    $list = New-Object Windows.Forms.ListBox
    $list.Dock = 'Fill'; $list.DisplayMember = 'bundle_id'
    $detail = New-Object Windows.Forms.TextBox
    $detail.Dock = 'Bottom'; $detail.Height = 140; $detail.Multiline = $true; $detail.ReadOnly = $true; $detail.ScrollBars = 'Both'
    $buttons = New-Object Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Bottom'; $buttons.Height = 40
    $open = New-Object Windows.Forms.Button; $open.Text = 'Open'
    $remove = New-Object Windows.Forms.Button; $remove.Text = 'Remove'
    $showSystem = New-Object Windows.Forms.CheckBox
    $showSystem.Text = 'Show system apps'; $showSystem.AutoSize = $true
    $refresh = {
        $list.Items.Clear()
        foreach ($app in $rows) {
            if ($showSystem.Checked -or -not $app.vphone_system) { [void]$list.Items.Add($app) }
        }
    }.GetNewClosure()
    $showSystem.Add_CheckedChanged($refresh)
    & $refresh
    $detail.Text = if ($pagingNote) { $pagingNote } else { 'User-installed apps. Select an app for details.' }
    if ($pagingNote) { $d.Text += ' (incomplete list)' }
    $list.Add_SelectedIndexChanged({
        $detail.Text = $list.SelectedItem | ConvertTo-Json -Depth 20
    }.GetNewClosure())
    $open.Add_Click({
        if (-not $list.SelectedItem) { return }
        $detail.Text = 'Opening...'; $box = $detail
        & $Later {
            param($id)
            try { [void](Invoke-Vphoned 'screen.unlock' @{} 8000) } catch {}
            Invoke-Vphoned 'apps.launch' @{ bundle_id = $id } | ConvertTo-Json -Depth 20
        } @([string]$list.SelectedItem.bundle_id) {
            param($r, $failed)
            if (-not $box.IsDisposed) { $box.Text = if ($failed) { $failed } else { [string]$r } }
        }.GetNewClosure()
    }.GetNewClosure())
    $remove.Add_Click({
        $app = $list.SelectedItem
        if (-not $app) { return }
        if ([Windows.Forms.MessageBox]::Show($d, "Remove $($app.bundle_id)?", 'Remove app', 'YesNo', 'Question') -ne 'Yes') { return }
        $detail.Text = 'Removing...'; $box = $detail; $all = $rows; $shown = $list
        & $Later {
            param($id)
            Invoke-Vphoned 'apps.uninstall' @{ bundle_id = $id; force = $true } | ConvertTo-Json -Depth 20
        } @([string]$app.bundle_id) {
            param($r, $failed)
            if ($box.IsDisposed) { return }
            if ($failed) { $box.Text = $failed; return }
            $all.Remove($app); $shown.Items.Remove($app)
            $box.Text = [string]$r
        }.GetNewClosure()
    }.GetNewClosure())
    [void]$buttons.Controls.Add($open); [void]$buttons.Controls.Add($remove)
    [void]$buttons.Controls.Add($showSystem)
    $d.Controls.Add($list); $d.Controls.Add($detail); $d.Controls.Add($buttons)
    try { [void]$d.ShowDialog($Owner) } finally { $d.Dispose() }
}
function Show-VphoneShell([switch]$Wait) {
    # One window for the phone: a menu bar on top, the iPhone picture in the middle, a status bar
    # below. The picture is QEMU's own window, with its frame taken off, owned by this one and
    # kept exactly over the middle area; the graphics library scales the picture to whatever
    # size that window has. It stays a window of its own (not a child) so that neither process
    # ever waits on the other.
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Add-Type -Namespace VPhone -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
[DllImport("user32.dll", EntryPoint = "SendMessageW")] public static extern IntPtr SendMessage(IntPtr h, int m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool repaint);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
[DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
[DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int i, IntPtr v);
public struct RECT { public int L, T, R, B; }
'@
    [void][VPhone.Win]::SetProcessDPIAware()
    Add-Type -Path (Join-Path $PSScriptRoot 'vphone-window-control.cs')
    # Its own taskbar button and icon, not PowerShell's.
    [void][VPhone.Win]::SetCurrentProcessExplicitAppUserModelID('AtomSprout.vphone-windows')
    [Windows.Forms.Application]::EnableVisualStyles()

    # ready: iOS answers. unlock: unlock attempts left after boot. native: the picture's own size.
    $st = @{ phone = [IntPtr]::Zero; ready = (-not $Wait); unlock = 0; native = @(860, 1864); closing = $false; pid = $QemuPid }
    # Which phone this is, from its folder, and the size of its picture.
    $info = if ($VM) { Get-PhoneInfo $VM } else { $null }
    if ($VM -and (Test-Path -LiteralPath (Join-Path $VM 'gfx-res')) -and (Get-Content -LiteralPath (Join-Path $VM 'gfx-res') -Raw) -match '^\s*(\d+)x(\d+)') {
        $st.native = @([int]$Matches[1], [int]$Matches[2])
    }
    $st.foldable = [bool]($info -and $info.Foldable); $st.open = $false; $st.recovery = $false; $st.switch = $false

    $f = New-Object Windows.Forms.Form
    $f.Text = 'vphone-windows' + $(if ($info) { ': ' + $info.Title }); $f.AutoScaleMode = 'None'; $f.StartPosition = 'Manual'
    $f.BackColor = [Drawing.Color]::Black
    $icoPath = Join-Path $PSScriptRoot 'vphone.ico'
    $icons = @()
    if (Test-Path -LiteralPath $icoPath) {
        $icons = @((New-Object Drawing.Icon($icoPath, 256, 256)), (New-Object Drawing.Icon($icoPath, 32, 32)))
        $f.Icon = $icons[1]
    }
    # The bars do not follow the display's scaling by themselves, so their fonts are set in pixels.
    $g = $f.CreateGraphics(); $k = $g.DpiX / 96.0; $g.Dispose()
    $font = New-Object Drawing.Font('Segoe UI', [single](12 * $k), [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)

    $menu = New-Object Windows.Forms.MenuStrip
    $bar = New-Object Windows.Forms.StatusStrip
    $bar.SizingGrip = $false; $bar.Font = $font; $menu.Font = $font
    $bar.BackColor = [Drawing.SystemColors]::Control; $bar.ForeColor = [Drawing.SystemColors]::ControlText
    $state = New-Object Windows.Forms.ToolStripStatusLabel
    $state.Spring = $true; $state.TextAlign = 'MiddleLeft'
    $zoom = New-Object Windows.Forms.ToolStripStatusLabel
    $news = New-Object Windows.Forms.ToolStripStatusLabel
    $news.IsLink = $true; $news.Visible = $false
    $news.Add_Click({ Start-Process 'https://github.com/atomsprout/vphone-windows/releases/latest' })
    [void]$bar.Items.Add($state); [void]$bar.Items.Add($news); [void]$bar.Items.Add($zoom)

    # New-version check: one request to GitHub's public release list when the window opens (and
    # when asked from the Help menu). It sends nothing but the request itself. The answer is
    # picked up by the timer below, so a slow network never holds up the window.
    $verFile = Join-Path $PSScriptRoot 'VERSION'
    $version = if (Test-Path -LiteralPath $verFile) { (Get-Content -LiteralPath $verFile -Raw).Trim() } else { '' }
    $st.check = $null; $st.asked = $false
    $checkNow = {
        param([bool]$asked)
        # A check is already on its way (the one made when the window opened): a click on
        # Help > Check for updates joins it, so that its answer is shown, not dropped.
        if ($st.check) { if ($asked) { $st.asked = $true }; return }
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $wc = New-Object Net.WebClient
            $wc.Headers['User-Agent'] = 'vphone-windows'
            $st.asked = $asked
            $st.check = $wc.DownloadStringTaskAsync('https://api.github.com/repos/atomsprout/vphone-windows/releases/latest')
        } catch { $st.check = $null }
    }.GetNewClosure()
    $checkDone = {
        $task = $st.check; $st.check = $null
        $latest = ''
        if ($task.Status -eq 'RanToCompletion') {
            try { $latest = ([string]($task.Result | ConvertFrom-Json).tag_name).TrimStart('v') } catch {}
        }
        $newer = $false
        try { $newer = $latest -and $version -and ([version]$latest -gt [version]$version) } catch {}
        if ($newer) { $news.Text = "Version $latest is available"; $news.Visible = $true }
        if ($st.asked) {
            $text = if ($newer) { "Version $latest is available. You have $version.`n`nOpen the download page?" }
                    elseif ($latest) { "You have the latest version ($version)." }
                    else { 'Could not reach GitHub to check.' }
            if ($newer) {
                if ([Windows.Forms.MessageBox]::Show($f, $text, 'vphone-windows', 'YesNo', 'Information') -eq 'Yes') {
                    Start-Process 'https://github.com/atomsprout/vphone-windows/releases/latest'
                }
            } else { [void][Windows.Forms.MessageBox]::Show($f, $text, 'vphone-windows', 'OK', 'Information') }
        }
    }.GetNewClosure()
    if ($version) { & $checkNow $false }
    $view = New-Object Windows.Forms.Panel
    $view.Dock = 'Fill'; $view.BackColor = [Drawing.Color]::Black
    $f.Controls.Add($view); $f.Controls.Add($bar); $f.Controls.Add($menu)
    $f.MainMenuStrip = $menu
    $state.Text = if ($Wait) { 'iOS is starting (about a minute)' } else { 'Ready' }

    # Anything that waits for iOS runs in the background, never on this window's thread: a phone
    # that is busy or still starting can take many seconds to answer, and the menu would be dead
    # meanwhile. $later runs $what there (its own text, so it sees only its arguments and the
    # functions below), then calls $then here with the result and, if it failed, the reason.
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($name in 'Format-VphonedError', 'Invoke-VphonedHttp', 'Invoke-Vphoned', 'Save-VphoneScreenshot', 'Sync-VphoneClock', 'Get-VphoneApps', 'Invoke-Qmp', 'Get-VphoneFold', 'Switch-VphoneFold', 'Switch-SilentMode', 'Test-RecoveryMode') {
        $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry($name, (Get-Item "function:$name").Definition)))
    }
    foreach ($v in @(@('Port', $Port), @('Qmp', $Qmp), @('ErrorActionPreference', 'Stop'))) {
        $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry($v[0], $v[1], '')))
    }
    $pool = [Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool($iss)
    [void]$pool.SetMaxRunspaces(4); $pool.Open()
    $jobs = New-Object Collections.ArrayList
    $work = New-Object Windows.Forms.Timer
    $work.Interval = 30
    $work.Add_Tick({
        foreach ($job in @($jobs)) {
            if (-not $job.wait.IsCompleted -or -not $jobs.Contains($job)) { continue }
            $jobs.Remove($job)
            $r = $null; $failed = $null
            try { $r = @($job.ps.EndInvoke($job.wait)); if ($r.Count -le 1) { $r = $r | Select-Object -First 1 } }
            catch {
                $x = $_.Exception
                while ($x.InnerException) { $x = $x.InnerException }
                $failed = $x.Message
            }
            $job.ps.Dispose()
            & $job.then $r $failed
        }
        if (-not $jobs.Count) { $work.Stop() }
    }.GetNewClosure())
    $later = {
        param([scriptblock]$what, $with, [scriptblock]$then)
        $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($what.ToString())
        foreach ($a in @($with)) { if ($null -ne $a) { [void]$ps.AddArgument($a) } }
        [void]$jobs.Add(@{ ps = $ps; wait = $ps.BeginInvoke(); then = $then })
        $work.Start()
    }.GetNewClosure()

    # Run one action against iOS and say what happened in the status bar.
    $st.paused = $false
    $run = {
        param($what, $done, $with)
        if (-not $st.ready) { $state.Text = 'iOS is still starting'; return }
        if ($st.paused) { $state.Text = 'Paused: press Ctrl+P to continue'; return }
        $state.Text = 'Working...'; $label = $state
        & $later $what $with {
            param($r, $failed)
            if ($failed) { $label.Text = "Did not work: $failed" }
            elseif ($r -is [string]) { $label.Text = $r } elseif ($done) { $label.Text = $done }
        }.GetNewClosure()
    }.GetNewClosure()
    # Replies are ordered by the server. Keep request metadata on this thread only.
    $st.control = if ($Control -gt 0) { New-Object VPhone.WindowControl($Control) } else { $null }
    $st.requests = New-Object 'Collections.Generic.Queue[object]'
    $st.rotation = 0; $st.profile = $null; $st.editProfile = $null; $st.profiles = @(); $st.scanning = $false
    $sendControl = {
        param([string]$line, $request)
        if ($st.phone -eq [IntPtr]::Zero) { $state.Text = 'Phone picture is still starting'; return $false }
        if ($st.windowConnected -and $st.control -and $st.control.Send($line, [int]$st.connection)) { $st.requests.Enqueue($request); return $true }
        $state.Text = 'Window controls are not connected'; return $false
    }.GetNewClosure()
    $sendMap = {
        param([string]$path)
        $name = if ($path) { [IO.Path]::GetFileNameWithoutExtension($path) } else { 'Off' }
        $command = if ($path) { 'keymap ' + $path } else { 'keymap off' }
        [void](& $sendControl $command @{ kind = 'keymap'; path = $path; name = $name })
    }.GetNewClosure()
    $st.install = $null
    $installScript = $PSCommandPath; $installPort = $Port
    $startInstall = {
        param([string]$path)
        if ($st.install) { $state.Text = 'Only one install at a time'; return }
        if (-not $st.ready) { $state.Text = 'iOS is still starting'; return }
        $out = $null; $err = $null
        try {
            $full = (Get-Item -LiteralPath $path).FullName
            if ([IO.Path]::GetExtension($full) -ine '.ipa') { throw 'expected an .ipa file' }
            $out = [IO.Path]::GetTempFileName(); $err = [IO.Path]::GetTempFileName()
            $installArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$installScript`"", '-Port', "$installPort", '-Install', "`"$full`"")
            $process = Start-Process powershell -WindowStyle Hidden -ArgumentList $installArgs -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
            # Windows PowerShell only reports ExitCode later if the handle was taken while the process was alive.
            [void]$process.Handle
            $st.install = @{ process = $process; output = $out; error = $err; name = [IO.Path]::GetFileNameWithoutExtension($full) }
            $state.Text = "Installing $([IO.Path]::GetFileName($full))..."
        } catch {
            $state.Text = 'Install failed: ' + (Get-InstallFailure $_.Exception.Message)
            foreach ($temp in @($out, $err)) { if ($temp) { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue } }
        }
    }.GetNewClosure()
    $chooseInstall = {
        if ($st.install) { $state.Text = 'Only one install at a time'; return }
        $dialog = New-Object Windows.Forms.OpenFileDialog
        $dialog.Filter = 'iOS apps (*.ipa)|*.ipa'; $dialog.Title = 'Install app'
        $go = $startInstall
        try { if ($dialog.ShowDialog($f) -eq 'OK') { & $go $dialog.FileName } }
        finally { $dialog.Dispose() }
    }.GetNewClosure()
    $f.AllowDrop = $true; $view.AllowDrop = $true
    $dragEnter = {
        param($sender, $e)
        $e.Effect = 'None'
        if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
            $paths = @($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
            if ($paths.Count -eq 1 -and [IO.Path]::GetExtension($paths[0]) -ieq '.ipa') { $e.Effect = 'Copy' }
        }
    }
    $dragDrop = {
        param($sender, $e)
        if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
            $paths = @($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
            if ($paths.Count -eq 1 -and [IO.Path]::GetExtension($paths[0]) -ieq '.ipa') { & $startInstall $paths[0] }
        }
    }.GetNewClosure()
    $f.Add_DragEnter($dragEnter); $f.Add_DragDrop($dragDrop)
    $view.Add_DragEnter($dragEnter); $view.Add_DragDrop($dragDrop)
    $dropTimer = New-Object Windows.Forms.Timer
    $dropTimer.Interval = 500
    $dropTimer.Add_Tick({
        if (-not $DropFile -or -not [IO.File]::Exists($DropFile)) { return }
        try {
            $path = [IO.File]::ReadAllText($DropFile, [Text.Encoding]::UTF8)
            [IO.File]::Delete($DropFile)
        } catch { return }
        if ($path) { & $startInstall $path }
    }.GetNewClosure())
    if ($DropFile) { $dropTimer.Start() }
    $f.Add_FormClosed({ $dropTimer.Stop(); $dropTimer.Dispose() }.GetNewClosure())
    $phoneItems = @()
    $item = {
        param($parent, $text, $keys, $action, $done, $with)
        $i = New-Object Windows.Forms.ToolStripMenuItem
        $i.Text = $text; $i.Tag = @($action, $done, $with)
        if ($keys) { $i.ShortcutKeys = $keys }
        # A closure keeps only the variables of the scope it is made in, so bring $run into this one.
        $go = $run
        $i.Add_Click({ & $go $this.Tag[0] $this.Tag[1] $this.Tag[2] }.GetNewClosure())
        [void]$parent.DropDownItems.Add($i)
        return $i
    }.GetNewClosure()
    $K = [Windows.Forms.Keys]
    $mPhone = New-Object Windows.Forms.ToolStripMenuItem; $mPhone.Text = '&Phone'
    $game = New-Object Windows.Forms.ToolStripMenuItem('Game controls')
    $game.Enabled = ($Control -gt 0)
    $off = New-Object Windows.Forms.ToolStripMenuItem('Off'); $off.Checked = $true
    $off.Add_Click({ & $sendMap $null }.GetNewClosure())
    [void]$game.DropDownItems.Add($off)
    [void]$game.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    $edit = New-Object Windows.Forms.ToolStripMenuItem('Edit...'); $edit.Enabled = [bool]$VM
    $appControls = Join-Path $PSScriptRoot 'controls'
    $edit.Add_Click({
        $s = $st; $label = $state
        & $later {
            param($folder, $path, $examples)
            $dir = Join-Path $folder 'controls'; [void][IO.Directory]::CreateDirectory($dir)
            # Copy shipped examples to the phone before editing; never modify installed examples.
            if ($path -and [IO.Path]::GetDirectoryName($path) -eq $examples) {
                $target = Join-Path $dir ([IO.Path]::GetFileName($path))
                if (-not [IO.File]::Exists($target)) { [IO.File]::Copy($path, $target, $false) }
                $path = $target
            }
            if (-not $path) { $path = Join-Path $dir 'My controls.txt' }
            if (-not [IO.File]::Exists($path)) {
                [IO.File]::WriteAllText($path, "# Percent of the shown picture; x right, y down. Save, then Reload (Ctrl+G).`r`n# tap space 85 80`r`n# stick w a s d 18 75 10`r`n# stick pad:left 18 75 10`r`n# drag pad:right 60 50 25`r`n", (New-Object Text.UTF8Encoding($false)))
            }
            Start-Process notepad.exe -ArgumentList ('"' + $path + '"')
            return $path
        } @($VM, [string]$(if ($st.profile) { $st.profile } else { $st.editProfile }), $appControls) {
            param($r, $failed)
            if ($failed) { $label.Text = "Edit controls: $failed" } else { $s.editProfile = [string]$r }
        }.GetNewClosure()
    }.GetNewClosure())
    [void]$game.DropDownItems.Add($edit)
    $reload = New-Object Windows.Forms.ToolStripMenuItem('Reload'); $reload.ShortcutKeys = $K::Control -bor $K::G
    $reload.Add_Click({ & $sendMap $(if ($st.editProfile) { $st.editProfile } else { $st.profile }) }.GetNewClosure())
    [void]$game.DropDownItems.Add($reload)
    $position = New-Object Windows.Forms.ToolStripMenuItem('Show mouse position'); $position.CheckOnClick = $true
    [void]$game.DropDownItems.Add($position)
    $refreshChecks = {
        $off.Checked = -not $st.profile
        foreach ($entry in $st.profiles) { $entry.Checked = ($entry.Tag -eq $st.profile) }
    }.GetNewClosure()
    $game.Add_DropDownOpening({
        & $refreshChecks
        if ($st.scanning) { return }
        $st.scanning = $true
        $s = $st; $parent = $game; $fontForItems = $font; $go = $sendMap; $checks = $refreshChecks; $label = $state
        & $later {
            param($folder, $examples)
            $dirs = @($examples); if ($folder) { $dirs = @((Join-Path $folder 'controls')) + $dirs }
            foreach ($dir in $dirs) {
                if ([IO.Directory]::Exists($dir)) {
                    foreach ($path in [IO.Directory]::GetFiles($dir, '*.txt')) { $path }
                }
            }
        } @([string]$VM, $appControls) {
            param($r, $failed)
            $s.scanning = $false
            if ($failed) { $label.Text = "Read controls: $failed"; return }
            foreach ($entry in $s.profiles) { $parent.DropDownItems.Remove($entry); $entry.Dispose() }
            $s.profiles = @(); $index = 1
            foreach ($path in @($r)) {
                if (-not $path) { continue }
                $entry = New-Object Windows.Forms.ToolStripMenuItem([IO.Path]::GetFileNameWithoutExtension($path))
                $entry.Tag = [string]$path; $entry.Font = $fontForItems; $entry.ToolTipText = [string]$path
                # The completion callback has its own closure scope; explicitly carry the action in.
                $choose = $go
                $entry.Add_Click({ & $choose ([string]$this.Tag) }.GetNewClosure())
                $parent.DropDownItems.Insert($index, $entry); $index++; $s.profiles += $entry
            }
            & $checks
        }.GetNewClosure()
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($game)
    $i = New-Object Windows.Forms.ToolStripMenuItem; $i.Text = '&Install app...'; $i.ShortcutKeys = $K::Control -bor $K::I
    $i.Add_Click({ & $chooseInstall }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($i)
    $i = New-Object Windows.Forms.ToolStripMenuItem; $i.Text = '&Apps...'
    $i.Add_Click({
        if (-not $st.ready) { $state.Text = 'iOS is still starting'; return }
        if ($st.paused) { $state.Text = 'Paused: press Ctrl+P to continue'; return }
        if ($st.apps) { return }
        $st.apps = $true; $state.Text = 'Reading the app list...'
        $s = $st; $form = $f; $label = $state; $bg = $later
        & $later { Get-VphoneApps } $null {
            param($r, $failed)
            if ($failed) { $s.apps = $false; $label.Text = "Did not work: $failed"; return }
            $label.Text = 'Ready'
            try { Show-VphoneApps $form $r $bg } finally { $s.apps = $false }
        }.GetNewClosure()
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($i)
    [void]$mPhone.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    [void](& $item $mPhone '&Home' ($K::Control -bor $K::H) {
        $locked = (Invoke-Vphoned 'notify.state' @{ name = 'com.apple.springboard.lockstate' }).state
        if ($locked) { [void](Invoke-Vphoned 'screen.unlock') } else { [void](Invoke-Vphoned 'input.button' @{ name = 'home' }) }
    } 'Home')
    [void](& $item $mPhone '&Lock / Wake' ($K::Control -bor $K::L) {
        $off = (Invoke-Vphoned 'notify.state' @{ name = 'com.apple.springboard.hasBlankedScreen' }).state
        [void](Invoke-Vphoned 'input.button' @{ name = $(if ($off) { 'wake' } else { 'power' }) })
    } 'Lock / Wake')
    # An open foldable phone draws its wide inner display sideways on the one panel, so the window
    # turns a quarter with it. Only a change turns it: what the user turns by hand stays.
    # resize: closed, the window keeps its height and is about half as wide, like the phone itself.
    $followFold = {
        param([bool]$open)
        if ($open -eq $st.open) { return }
        $angle = if ($open) { 90 } else { 0 }
        $long = [math]::Max($st.native[0], $st.native[1]) / [double][math]::Min($st.native[0], $st.native[1])
        $resize = if ($open) { $long } else { 1 / $long }
        if (& $sendControl "rotate $angle" @{ kind = 'rotate'; angle = $angle; resize = $resize }) { $st.open = $open; $st.rotation = $angle }
    }.GetNewClosure()
    if ($st.foldable) {
        $fold = New-Object Windows.Forms.ToolStripMenuItem('F&old / Unfold'); $fold.ShortcutKeys = $K::Control -bor $K::F
        $fold.Add_Click({
            if (-not $st.ready) { $state.Text = 'iOS is still starting'; return }
            if ($st.paused) { $state.Text = 'Paused: press Ctrl+P to continue'; return }
            if ($st.folding) { return }
            $st.folding = $true; $state.Text = 'Working...'
            $s = $st; $label = $state; $follow = $followFold
            & $later { Switch-VphoneFold } $null {
                param($r, $failed)
                $s.folding = $false
                if ($failed) { $label.Text = "Did not work: $failed"; return }
                & $follow ([bool]$r); $label.Text = if ($r) { 'Unfolded' } else { 'Folded' }
            }.GetNewClosure()
        }.GetNewClosure())
        [void]$mPhone.DropDownItems.Add($fold)
    }
    # The daemon's own auto-lock call does not take here. Writing the setting and restarting profiled does.
    $autoLock = {
        param([int]$seconds)
        [void](Invoke-Vphoned 'files.plist_set' @{ path = '/var/mobile/Library/UserConfigurationProfiles/UserSettings.plist'; key = 'restrictedValue'
            value = @{ maxInactivity = @{ rangeMinimum = $seconds; value = $seconds } } })
        # iOS keeps the old value until profiled starts again, so restart it. Only on a phone that has
        # settled: done right after the setup assistant was skipped, the phone stopped answering.
        try { [void](Invoke-Vphoned 'services.kickstart' @{ label = 'com.apple.managedconfiguration.profiled'; kill = $true; force = $true } 20000) }
        catch { throw 'Auto-lock was saved and takes effect from the next start' }
    }
    $mAutoLock = New-Object Windows.Forms.ToolStripMenuItem('&Auto-lock')
    [void](& $item $mAutoLock '&Never' $null $autoLock 'Auto-lock: never' @(2147483647))
    [void](& $item $mAutoLock 'After &2 minutes' $null $autoLock 'Auto-lock: 2 minutes' @(120))
    [void](& $item $mAutoLock 'After &5 minutes' $null $autoLock 'Auto-lock: 5 minutes' @(300))
    [void]$mPhone.DropDownItems.Add($mAutoLock)
    # vphoned's service profile: "trimmed" turns off about 137 background daemons a virtual phone
    # has no use for. Weather stays, and so does the one daemon whose absence makes iOS 27 spin.
    $services = {
        param([string]$profile)
        $r = Invoke-Vphoned 'services.profile.apply' @{ profile = $profile; allow = @('com.apple.generativeexperiencesd', 'com.apple.weatherd'); force = $true } 180000
        if (@($r.failed | Where-Object { $_ }).Count) { throw "$(@($r.failed).Count) services could not be changed" }
    }
    $mServices = New-Object Windows.Forms.ToolStripMenuItem('&Background services')
    [void](& $item $mServices '&Fewer (no Siri, Wallet, Find My, App Store...)' $null $services 'Background services: fewer, from the next start' @('trimmed'))
    [void](& $item $mServices '&All' $null $services 'Background services: all, from the next start' @('none'))
    [void]$mPhone.DropDownItems.Add($mServices)
    # vphoned can put the Irisin package manager and its root folder ("roothide" layout) on the
    # phone and take them away again. Nothing is installed unless the user asks here. The removal
    # is asked for without vphoned's own restart, which the removal did not need when it was tried.
    $jailbreakInstall = {
        try { $r = Invoke-Vphoned 'bootstrap.install' @{ layout = 'roothide' } 900000 }
        catch { if ("$_" -match 'bootstrap_already_installed') { return 'Jailbreak: Irisin is already installed' }; throw }
        # Open it, so the user sees it is there without looking for its icon.
        try { [void](Invoke-Vphoned 'apps.launch' @{ bundle_id = 'wiki.qaq.irisin' } 60000) } catch { return "Jailbreak: Irisin $($r.version) installed" }
        "Jailbreak: Irisin $($r.version) installed and opened"
    }
    $jailbreakRemove = {
        $found = Invoke-Vphoned 'bootstrap.inspect' @{} 60000
        if (-not $found.installed) { return 'Jailbreak: nothing to remove' }
        [void](Invoke-Vphoned 'bootstrap.uninstall' @{ force = $true; jbroot = [string]$found.jbroot; reboot = $false } 300000)
        'Jailbreak removed'
    }
    $mJailbreak = New-Object Windows.Forms.ToolStripMenuItem('&Jailbreak')
    $jailbreakGo = $run
    $i = New-Object Windows.Forms.ToolStripMenuItem; $i.Text = '&Install Irisin...'
    $i.Add_Click({
        $answer = [Windows.Forms.MessageBox]::Show($f, "This installs the Irisin package manager and a root folder for packages on this phone (vphone-cli's bootstrap, ""roothide"" layout). Irisin opens when it is done.`n`nPackages from Irisin's sources are other people's software and can break the phone. Export the phone first if you want a way back.`n`nInstall it?", 'Jailbreak', 'YesNo', 'Warning', 'Button2')
        if ($answer -eq 'Yes') { & $jailbreakGo $jailbreakInstall 'Jailbreak installed' @() }
    }.GetNewClosure())
    [void]$mJailbreak.DropDownItems.Add($i)
    $i = New-Object Windows.Forms.ToolStripMenuItem; $i.Text = '&Remove...'
    $i.Add_Click({
        $answer = [Windows.Forms.MessageBox]::Show($f, "This removes Irisin and its root folder with every package in it.`n`nRemove them?", 'Jailbreak', 'YesNo', 'Warning', 'Button2')
        if ($answer -eq 'Yes') { & $jailbreakGo $jailbreakRemove 'Jailbreak removed' @() }
    }.GetNewClosure())
    [void]$mJailbreak.DropDownItems.Add($i)
    [void]$mPhone.DropDownItems.Add($mJailbreak)
    # A new phone has Location Services off and no position (it has no GPS). This turns them on and
    # sets the position the user types, as Settings and a simulated location would; nothing is
    # changed without asking. Weather still asks for its permission once, as on a phone.
    $setLocation = {
        param([double]$lat, [double]$lon)
        [void](Invoke-Vphoned 'location.services' @{ enabled = $true } 60000)
        # Just after Location Services are turned on, iOS can still answer that they are off.
        for ($try = 1; ; $try++) {
            try { [void](Invoke-Vphoned 'location.set' @{ latitude = $lat; longitude = $lon } 60000); break }
            catch { if ($try -ge 5) { throw }; Start-Sleep -Seconds 2 }
        }
        'Location: {0}, {1}' -f $lat.ToString([Globalization.CultureInfo]::InvariantCulture), $lon.ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    $locationItem = New-Object Windows.Forms.ToolStripMenuItem; $locationItem.Text = 'Set &location...'
    $locationGo = $run
    $locationItem.Add_Click({
        Add-Type -AssemblyName Microsoft.VisualBasic
        $text = [Microsoft.VisualBasic.Interaction]::InputBox('Latitude and longitude in degrees, for example 37.3349, -122.0090. Location Services are turned on.', 'Phone location', '37.3349, -122.0090')
        if (-not $text) { return }
        $parts = @($text -split '[,;\s]+' | Where-Object { $_ })
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $lat = 0.0; $lon = 0.0
        if ($parts.Count -ne 2 -or -not [double]::TryParse($parts[0], [Globalization.NumberStyles]::Float, $inv, [ref]$lat) -or
            -not [double]::TryParse($parts[1], [Globalization.NumberStyles]::Float, $inv, [ref]$lon) -or
            [double]::IsNaN($lat) -or [double]::IsNaN($lon) -or [math]::Abs($lat) -gt 90 -or [math]::Abs($lon) -gt 180) { $state.Text = 'Location not set: type two numbers, latitude then longitude'; return }
        & $locationGo $setLocation 'Location set' @($lat, $lon)
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($locationItem)
    [void]$mPhone.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    $vol = { param($name) $r = Invoke-Vphoned 'input.button' @{ name = $name }; 'Volume {0:P0}' -f [double]$r.active_volume }
    [void](& $item $mPhone 'Volume &up' ($K::Control -bor $K::Up) $vol 'Volume up' @('volume-up'))
    [void](& $item $mPhone 'Volume &down' ($K::Control -bor $K::Down) $vol 'Volume down' @('volume-down'))
    [void](& $item $mPhone '&Mute' ($K::Control -bor $K::M) { Switch-SilentMode } 'Mute switched')
    [void]$mPhone.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    [void](& $item $mPhone '&Screenshot' ($K::Control -bor $K::S) {
        $dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'vphone'
        [void](New-Item -ItemType Directory -Force $dir)
        $file = Join-Path $dir ("vphone-{0:yyyyMMdd-HHmmss}.jpg" -f (Get-Date))
        Save-VphoneScreenshot $file
        "Saved $(Split-Path $file -Leaf) (Phone > Open screenshot folder)"
    } 'Saved')
    $shots = New-Object Windows.Forms.ToolStripMenuItem; $shots.Text = 'Open screenshot &folder'
    $shots.Add_Click({
        $dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'vphone'
        [void](New-Item -ItemType Directory -Force $dir); Start-Process explorer.exe $dir
    })
    [void]$mPhone.DropDownItems.Add($shots)
    [void]$mPhone.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    # Pausing stops the virtual phone's processors: it uses no processor time, keeps its memory, and
    # goes on from the same picture. The clock stood still meanwhile, so it is set again.
    $pause = New-Object Windows.Forms.ToolStripMenuItem; $pause.Text = '&Pause'; $pause.ShortcutKeys = $K::Control -bor $K::P
    $pause.Add_Click({
        if (-not $st.ready) { $state.Text = 'iOS is still starting'; return }
        if ($st.closing -or $st.pausing) { return }
        if ($st.install) { $state.Text = 'Wait until the app is installed before pausing'; return }
        $st.pausing = $true
        $to = -not $st.paused; $s = $st; $label = $state; $me = $pause; $bg = $later
        & $later { param($c) Invoke-Qmp $c } @($(if ($to) { 'stop' } else { 'cont' })) {
            param($r, $failed)
            $s.pausing = $false
            if ($failed) { $label.Text = "Did not work: $failed"; return }
            $s.paused = $to; $me.Checked = $to
            if ($to) { $label.Text = 'Paused: press Ctrl+P to continue' }
            else { $label.Text = 'Ready'; & $bg { [void](Sync-VphoneClock) } $null {} }
        }.GetNewClosure()
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($pause)
    $quit = New-Object Windows.Forms.ToolStripMenuItem; $quit.Text = 'Shut &down'
    $quit.Add_Click({ $f.Close() }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($quit)
    # Ask iOS to shut down. A paused phone has to run for that.
    $shutdown = {
        $s = $st; $label = $state
        & $later {
            param([bool]$paused)
            if ($paused) { Invoke-Qmp 'cont' }
            [void](Invoke-Vphoned 'system.shutdown' @{ force = $true })
        } @([bool]$st.paused) {
            param($r, $failed)
            if ($failed) { $label.Text = "Shut down did not work: $failed"; $s.closing = $false; $s.export = $null; $s.switch = $false }
        }.GetNewClosure()
        $st.paused = $false
    }.GetNewClosure()
    $exportPhone = New-Object Windows.Forms.ToolStripMenuItem; $exportPhone.Text = 'Export phone...'
    $exportPhone.Enabled = [bool]$VM
    $exportPhone.Add_Click({
        if ($st.closing) { return }
        if (-not $st.ready) { $state.Text = 'Wait until iOS has started before exporting.'; return }
        if ([Windows.Forms.MessageBox]::Show($f, 'The phone will be shut down first, then exported to a ZIP file.', 'Export phone', 'OKCancel', 'Information') -ne 'OK') { return }
        $save = New-Object Windows.Forms.SaveFileDialog; $save.Filter = 'Exported phone (*.zip)|*.zip'; $save.OverwritePrompt = $false
        try {
            if ($save.ShowDialog($f) -ne 'OK') { return }
            if (Test-Path -LiteralPath $save.FileName) { throw 'Choose a new ZIP file; an existing archive will not be overwritten.' }
            $st.export = $save.FileName; $st.closing = $true; $state.Text = 'Shutting down before export...'
            & $shutdown
        } catch { $state.Text = $_.Exception.Message } finally { $save.Dispose() }
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($exportPhone)
    # Shut this phone down, then show the list of phones. A development copy has no list.
    $switch = New-Object Windows.Forms.ToolStripMenuItem; $switch.Text = 'S&witch phone...'
    $switch.Enabled = Test-Path -LiteralPath (Join-Path $PSScriptRoot 'bin\qemu-system-aarch64.exe')
    $switch.Add_Click({
        if ($st.closing) { return }
        if ($st.install) { $state.Text = 'Wait until the app is installed'; return }
        $st.switch = $true; $f.Close()
        # Still here and not closing: the question was answered with Cancel.
        if (-not $st.closing) { $st.switch = $false }
    }.GetNewClosure())
    [void]$mPhone.DropDownItems.Add($switch)

    # Size: the window's client area is the picture plus the two bars, at the picture's shape.
    $chrome = { $menu.Height + $bar.Height }.GetNewClosure()
    $setScale = {
        param([double]$s)
        $area = [Windows.Forms.Screen]::FromControl($f).WorkingArea
        $f.WindowState = 'Normal'
        $frame = $f.Height - $f.ClientSize.Height
        $most = [math]::Min(($area.Height - $frame - (& $chrome)) / [double]$st.native[1],
            ($area.Width - ($f.Width - $f.ClientSize.Width)) / [double]$st.native[0])
        if ($s -le 0 -or $s -gt $most) { $s = $most }
        $f.ClientSize = New-Object Drawing.Size([int][math]::Round($st.native[0] * $s), ([int][math]::Round($st.native[1] * $s) + (& $chrome)))
        if ($f.Bottom -gt $area.Bottom) { $f.Top = [math]::Max($area.Top, $area.Bottom - $f.Height) }
        if ($f.Right -gt $area.Right) { $f.Left = [math]::Max($area.Left, $area.Right - $f.Width) }
        $f.Left = [math]::Max($area.Left, $f.Left); $f.Top = [math]::Max($area.Top, $f.Top)
    }.GetNewClosure()
    $mView = New-Object Windows.Forms.ToolStripMenuItem; $mView.Text = '&View'
    foreach ($z in @(@('&Actual size', 1.0, ($K::Control -bor $K::D1)), @('&75%', 0.75, ($K::Control -bor $K::D2)),
                     @('&50%', 0.5, ($K::Control -bor $K::D3)), @('&Fit to screen', 0.0, ($K::Control -bor $K::D0)))) {
        $i = New-Object Windows.Forms.ToolStripMenuItem
        $i.Text = $z[0]; $i.Tag = $z[1]; $i.ShortcutKeys = $z[2]
        $i.Add_Click({ & $setScale ([double]$this.Tag) }.GetNewClosure())
        [void]$mView.DropDownItems.Add($i)
    }

    foreach ($turn in @(@('Rotate left', -90, $K::Left), @('Rotate right', 90, $K::Right))) {
        $i = New-Object Windows.Forms.ToolStripMenuItem($turn[0]); $i.Tag = $turn[1]
        $i.ShortcutKeys = $K::Control -bor $turn[2]; $i.Enabled = ($Control -gt 0)
        $i.Add_Click({
            $angle = ($st.rotation + [int]$this.Tag + 360) % 360
            if (& $sendControl "rotate $angle" @{ kind = 'rotate'; angle = $angle }) {
                $st.rotation = $angle
                # Tell iOS that the device was turned, so that it lays its screen out for the new
                # side, as when a real one is turned. A foldable phone is left alone: its open inner
                # display is already drawn sideways. An app that keeps one orientation stays as it is.
                if ($st.ready -and -not $st.paused -and -not $st.foldable) {
                    $name = @('portrait', 'landscape-left', 'upside-down', 'landscape-right')[[int]($angle / 90)]
                    & $later { param($n) try { [void](Invoke-Vphoned 'display.rotation' @{ orientation = $n } 20000) } catch {} } @($name) { param($r, $failed) }
                }
            }
        }.GetNewClosure())
        [void]$mView.DropDownItems.Add($i)
    }
    $mHelp = New-Object Windows.Forms.ToolStripMenuItem; $mHelp.Text = '&Help'
    $troubles = 'https://atomsprout.com/vphone-windows/docs/guide/troubleshooting#recovery-mode'
    foreach ($h in @(@('&Website', 'https://atomsprout.com/vphone-windows/'), @('&Discord', 'https://discord.gg/eGzEaP6TzR'),
                     @('&Telegram', 'https://t.me/atomsprout'), @('Follow on &X', 'https://x.com/everettjf'), @('The phone does not &start', $troubles), @('&Report a problem', 'https://github.com/atomsprout/vphone-windows/issues'))) {
        $i = New-Object Windows.Forms.ToolStripMenuItem
        $i.Text = $h[0]; $i.Tag = $h[1]
        $i.Add_Click({ Start-Process $this.Tag })
        [void]$mHelp.DropDownItems.Add($i)
    }
    # One ZIP with what a report needs: the phone folder's logs, the version and the PC's parts.
    # Nothing is sent; the user attaches the file. The logs are open in QEMU, so they are read shared.
    $writeLogs = {
        param([string]$zipPath, [string]$folder, [string]$ver, [string]$status)
        Add-Type -AssemblyName System.IO.Compression; Add-Type -AssemblyName System.IO.Compression.FileSystem
        $lines = New-Object Collections.Generic.List[string]
        $lines.Add('vphone-windows ' + $(if ($ver) { $ver } else { 'development copy' }))
        $lines.Add('saved ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'))
        $lines.Add('status: ' + $status)
        try {
            $os = Get-CimInstance Win32_OperatingSystem
            $lines.Add('Windows: ' + $os.Caption + ' ' + $os.Version)
            $lines.Add(('memory: {0:N1} GB, free {1:N1} GB' -f ($os.TotalVisibleMemorySize / 1MB), ($os.FreePhysicalMemory / 1MB)))
            foreach ($c in Get-CimInstance Win32_Processor) { $lines.Add('processor: ' + $c.Name.Trim() + ', ' + $c.NumberOfCores + ' cores, ' + $c.NumberOfLogicalProcessors + ' threads') }
            foreach ($g in Get-CimInstance Win32_VideoController) { $lines.Add('graphics: ' + $g.Name + ', driver ' + $g.DriverVersion) }
        } catch { $lines.Add('PC details: ' + $_.Exception.Message) }
        foreach ($n in 'REIMS_VGPU_WINDOW', 'REIMS_VGPU_TRACE') { $e = [Environment]::GetEnvironmentVariable($n); if ($e) { $lines.Add("$n is set") } }
        foreach ($n in 'VPHONE_HOST_MEMORY', 'VPHONE_CPUS', 'VPHONE_DISK_CACHE') { $e = [Environment]::GetEnvironmentVariable($n); if ($e) { $lines.Add("$n=$e") } }
        # How the emulator runs: processor time over running time says how many cores it really gets.
        try {
            foreach ($q in Get-Process qemu-system-aarch64 -ErrorAction Stop) {
                $up = ((Get-Date) - $q.StartTime).TotalSeconds
                $lines.Add(('emulator: running {0:N0} s, processor time {1:N0} s ({2:N1} cores on average), {3} threads, {4:N1} GB, affinity 0x{5:X}' -f $up, $q.TotalProcessorTime.TotalSeconds, ($q.TotalProcessorTime.TotalSeconds / [Math]::Max(1, $up)), $q.Threads.Count, ($q.WorkingSet64 / 1GB), [long]$q.ProcessorAffinity))
                $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$($q.Id)").CommandLine
                if ($cl -match '"-smp" "([^"]+)"') { $lines.Add('guest processors: ' + $Matches[1]) }
            }
        } catch { $lines.Add('emulator: not running') }
        try { $lines.Add('power: ' + $(if ([Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Online') { 'mains' } else { 'battery' }) + ', plan ' + ((powercfg /getactivescheme) -replace '^.*\((.*)\)\s*$', '$1')) } catch {}
        try { $d = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot((Resolve-Path -LiteralPath $folder).Path)); $lines.Add(('phone drive: {0}, free {1:N0} GB' -f $d.DriveFormat, ($d.AvailableFreeSpace / 1GB))) } catch {}
        $files = New-Object Collections.Generic.List[object]
        foreach ($n in 'qemu.err.log', 'serial.log', 'qemu.out.log', 'restore-info.json', 'gfx-res') { $files.Add(@($n, (Join-Path $folder $n))) }
        # After a crash of the emulator: the log of that run, kept by the launcher, and the newest dump file.
        if (Test-Path -LiteralPath (Join-Path $folder 'qemu.err.crash.log')) { $files.Add(@('qemu.err.crash.log', (Join-Path $folder 'qemu.err.crash.log'))) }
        $dump = Get-ChildItem -LiteralPath $folder -Filter 'crash-*.dmp' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($dump) { if ($dump.Length -le 8MB) { $files.Add(@($dump.Name, $dump.FullName)) } else { $lines.Add("$($dump.Name): $($dump.Length) bytes, too large for this file; it is in the phone folder") } }
        # The graphics trace, when the user was asked to switch it on (docs/command-line.md).
        $trace = [Environment]::GetEnvironmentVariable('REIMS_VGPU_TRACE')
        if ($trace) { $files.Add(@('graphics-trace.txt', $trace)) }
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        $zip = [IO.Compression.ZipFile]::Open($zipPath, 'Create')
        try {
            $limit = 8MB
            foreach ($item in $files) {
                $n = $item[0]; $p = $item[1]
                if (-not (Test-Path -LiteralPath $p)) { $lines.Add("${n}: not there"); continue }
                try {
                    $in = New-Object IO.FileStream($p, 'Open', 'Read', 'ReadWrite')
                    try {
                        $lines.Add("${n}: $($in.Length) bytes" + $(if ($in.Length -gt $limit) { ', last 8 MB kept' } else { '' }))
                        if ($in.Length -gt $limit) { [void]$in.Seek(-$limit, 'End') }
                        $out = $zip.CreateEntry($n).Open()
                        try { $in.CopyTo($out) } finally { $out.Dispose() }
                    } finally { $in.Dispose() }
                } catch { $lines.Add("${n}: not read: " + $_.Exception.Message) }
            }
            $out = $zip.CreateEntry('info.txt').Open()
            try { $b = [Text.Encoding]::UTF8.GetBytes(($lines -join "`r`n") + "`r`n"); $out.Write($b, 0, $b.Length) } finally { $out.Dispose() }
        } finally { $zip.Dispose() }
    }
    $saveLogs = New-Object Windows.Forms.ToolStripMenuItem; $saveLogs.Text = 'Save &logs for a report...'
    $saveLogs.Enabled = [bool]$VM
    $saveLogs.Add_Click({
        $save = New-Object Windows.Forms.SaveFileDialog; $save.Filter = 'Logs (*.zip)|*.zip'
        $save.FileName = 'vphone-logs-' + (Get-Date -Format 'yyyyMMdd-HHmm') + '.zip'
        try {
            if ($save.ShowDialog($f) -ne 'OK') { return }
            & $writeLogs $save.FileName $VM $version $state.Text
            $state.Text = 'Logs saved: ' + $save.FileName
            [void][Windows.Forms.MessageBox]::Show($f, "The logs are in`n$($save.FileName)`n`nNothing was sent. Attach this file to your report. It can contain folder names from this PC and, after a crash, a file with a small part of the emulator's memory, so look through it first if that matters to you.", 'Save logs for a report', 'OK', 'Information')
        } catch { $state.Text = 'The logs could not be saved: ' + $_.Exception.Message } finally { $save.Dispose() }
    }.GetNewClosure())
    [void]$mHelp.DropDownItems.Add($saveLogs)
    [void]$mHelp.DropDownItems.Add((New-Object Windows.Forms.ToolStripSeparator))
    $upd = New-Object Windows.Forms.ToolStripMenuItem; $upd.Text = 'Check for &updates'
    $upd.Add_Click({ & $checkNow $true }.GetNewClosure())
    [void]$mHelp.DropDownItems.Add($upd)
    $about = New-Object Windows.Forms.ToolStripMenuItem; $about.Text = '&About'
    $about.Add_Click({
        $v = if ($version) { "Version $version" } else { 'Development copy' }
        [void][Windows.Forms.MessageBox]::Show($f, "vphone-windows`n$v`n`nA virtual iPhone in a window on Windows.`nAn AtomSprout project. It contains no Apple software.`n`nhttps://atomsprout.com/vphone-windows/", 'About vphone-windows', 'OK', 'Information')
    }.GetNewClosure())
    [void]$mHelp.DropDownItems.Add($about)
    foreach ($m in $mPhone, $mView, $mHelp) {
        [void]$menu.Items.Add($m); $m.DropDown.Font = $font
        foreach ($i in $m.DropDownItems) { $i.Font = $font }
    }

    # Start at a size that leaves some of the screen free.
    $area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $f.ClientSize = New-Object Drawing.Size(430, 1000)
    $start = [math]::Min(1.0, [math]::Min(($area.Height * 0.86 - ($f.Height - $f.ClientSize.Height) - (& $chrome)) / $st.native[1], $area.Width * 0.86 / $st.native[0]))
    # A foldable phone starts closed: as high as it will be when it is open.
    if ($st.foldable) { $start *= $st.native[0] / [double]$st.native[1] }
    $f.ClientSize = New-Object Drawing.Size([int]($st.native[0] * $start), ([int]($st.native[1] * $start) + (& $chrome)))
    $f.Location = New-Object Drawing.Point(($area.Left + [int](($area.Width - $f.Width) / 2)), ($area.Top + [int](($area.Height - $f.Height) / 2)))

    # 0x4014: no z-order change, no activation, and do not wait for the other process.
    $place = {
        if ($st.phone -ne [IntPtr]::Zero -and $f.WindowState -ne 'Minimized') {
            $r = $view.RectangleToScreen($view.ClientRectangle)
            [void][VPhone.Win]::SetWindowPos($st.phone, [IntPtr]::Zero, $r.X, $r.Y, $r.Width, $r.Height, 0x4014)
        }
        if ($view.ClientSize.Height -gt 0) { $zoom.Text = '{0:P0}' -f ($view.ClientSize.Height / [double]$st.native[1]) }
    }.GetNewClosure()
    $controlTimer = New-Object Windows.Forms.Timer; $controlTimer.Interval = 30
    $controlTimer.Add_Tick({
        if (-not $st.control) { return }
        $line = $null
        for ($n = 0; $n -lt 64 -and $st.control.Replies.TryDequeue([ref]$line); $n++) {
            if ($line -eq 'disconnected') { $st.requests.Clear(); $st.windowConnected = $false; $st.syncControl = $false; continue }
            if ($line -match '^connected (\d+)$') {
                $st.connection = [int]$Matches[1]; $st.windowConnected = $true; $st.syncControl = $true
                continue
            }
            if ($line -notmatch '^(shown |keymap |error )') { continue }
            $request = if ($st.requests.Count) { $st.requests.Dequeue() } else { $null }
            if ($line.StartsWith('error ')) { $state.Text = $line; continue }
            if ($line -match '^shown (\d+) (\d+)$') {
                $w = [int]$Matches[1]; $h = [int]$Matches[2]
                if ($w -gt 0 -and $h -gt 0) {
                    $scale = [math]::Min($view.ClientSize.Width / [double]$st.native[0], $view.ClientSize.Height / [double]$st.native[1])
                    if ($request -and $request.resize) { $scale *= $request.resize }
                    $st.native = @($w, $h); $st.shown = $true
                    & $setScale $scale; & $place
                }
            } elseif ($request -and $request.kind -eq 'keymap') {
                if ($line -eq 'keymap off') { $st.profile = $null; $st.editProfile = $null; $state.Text = 'Controls: Off' }
                elseif ($line -match '^keymap on (\d+)$') {
                    $st.profile = $request.path; $st.editProfile = $request.path
                    $state.Text = "Controls: $($request.name) ($($Matches[1]) bindings)"
                }
                & $refreshChecks
            }
        }
        if ($st.syncControl -and $st.phone -ne [IntPtr]::Zero) {
            $st.syncControl = $false
            [void](& $sendControl "rotate $($st.rotation)" @{ kind = 'rotate'; angle = $st.rotation })
            if ($st.profile) { & $sendMap $st.profile }
        }
    }.GetNewClosure())
    if ($st.control) { $controlTimer.Start() }
    $positionTimer = New-Object Windows.Forms.Timer; $positionTimer.Interval = 100
    $positionTimer.Add_Tick({
        if ($f.WindowState -eq 'Minimized') { return }
        $point = $view.PointToClient([Windows.Forms.Cursor]::Position)
        # The SDL picture fits within the view; exclude any letterbox bars during resizing.
        $scale = [math]::Min($view.ClientSize.Width / [double]$st.native[0], $view.ClientSize.Height / [double]$st.native[1])
        $w = $st.native[0] * $scale; $h = $st.native[1] * $scale
        if ($w -le 0 -or $h -le 0) { return }
        $x = $point.X - ($view.ClientSize.Width - $w) / 2; $y = $point.Y - ($view.ClientSize.Height - $h) / 2
        if ($x -ge 0 -and $x -lt $w -and $y -ge 0 -and $y -lt $h) {
            $state.Text = [string]::Format([Globalization.CultureInfo]::InvariantCulture, 'x {0:F1}  y {1:F1}', (100 * $x / $w), (100 * $y / $h))
        }
    }.GetNewClosure())
    $position.Add_CheckedChanged({
        if ($position.Checked) { $st.positionText = $state.Text; $positionTimer.Start() }
        else { $positionTimer.Stop(); if ($state.Text -match '^x \d') { $state.Text = $st.positionText } }
    }.GetNewClosure())
    $launcher = Join-Path $PSScriptRoot 'vphone.ps1'
    $f.Add_FormClosed({
        $controlTimer.Stop(); $controlTimer.Dispose(); $positionTimer.Stop(); $positionTimer.Dispose()
        if ($st.control) { $st.control.Dispose() }
        if ($st.switch) {
            # Not before the emulator is gone: the launcher refuses to start a second one.
            $old = if ($st.pid) { Get-Process -Id $st.pid -ErrorAction SilentlyContinue }
            if ($old) { [void]$old.WaitForExit(15000) }
            Start-Process powershell -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$launcher`"", '-Gui', '-ChooseVM')
        }
    }.GetNewClosure())
    $view.Add_Resize($place)
    $f.Add_Move($place)
    # After a drag, bring the width back to the picture's shape so there are no black bars.
    $f.Add_ResizeEnd({
        if ($f.WindowState -ne 'Normal' -or $view.ClientSize.Height -le 0) { return }
        & $setScale ($view.ClientSize.Height / [double]$st.native[1])
    }.GetNewClosure())

    # Closing the window turns the phone off properly, then the window goes when QEMU has gone.
    $f.Add_FormClosing({
        param($sender, $e)
        $q = if ($st.pid) { Get-Process -Id $st.pid -ErrorAction SilentlyContinue } else { $null }
        if (-not $q -or [string]$st.closing -eq 'now') { return }
        $e.Cancel = $true
        if ($st.closing) {
            # iOS may hang while shutting down; a second X offers to stop it instead of doing nothing.
            if ([Windows.Forms.MessageBox]::Show($f, 'iOS is still shutting down. Stop it now?', 'vphone-windows', 'OKCancel', 'Warning') -ne 'OK') { return }
            $st.closing = 'now'; Stop-Process -Id $st.pid -Force -ErrorAction SilentlyContinue; $f.Close(); return
        }
        if ($st.ready) {
            if ([Windows.Forms.MessageBox]::Show($f, 'Shut iOS down and close?', 'vphone-windows', 'OKCancel', 'Question') -ne 'OK') { return }
            $st.closing = $true; $state.Text = 'iOS is shutting down'
            & $shutdown
        } else {
            if ([Windows.Forms.MessageBox]::Show($f, 'iOS has not finished starting. Stop it now?', 'vphone-windows', 'OKCancel', 'Warning') -ne 'OK') { return }
            $st.closing = 'now'; Stop-Process -Id $st.pid -Force -ErrorAction SilentlyContinue; $f.Close()
        }
    }.GetNewClosure())

    # What the window asks iOS every few seconds. It runs in the background, one round at a time.
    $ask = {
        param($p)
        $a = @{ ready = $p.ready; first = $false; setup = $p.setup; unlock = $p.unlock; locked = $null; text = $null; recovery = $false; fold = $null }
        if (-not $p.ready) {
            try { $a.ready = (Invoke-VphonedHttp 'GET' '/v1/health' $null 5000 | ConvertFrom-Json).status -eq 'ok' } catch {}
            if ($a.ready) { $a.first = $true; $a.setup = 1; $a.unlock = 10 }
            elseif ($p.folder) { try { $a.recovery = Test-RecoveryMode $p.folder } catch {} }
            return $a
        }
        if ($p.first) {
            try { [void](Sync-VphoneClock) } catch {}
            # iOS kills an app that takes too long to draw its first screen. Emulated, heavy apps do, so
            # give them ten times as long. SpringBoard reads this when it next starts.
            try {
                $scale = Invoke-Vphoned 'settings.get' @{ domain = 'com.apple.springboard'; key = 'FBLaunchWatchdogScale' }
                if (-not $scale.exists) { [void](Invoke-Vphoned 'settings.set' @{ domain = 'com.apple.springboard'; key = 'FBLaunchWatchdogScale'; value = 10; type = 'float' }) }
            } catch {}
        }
        # A new phone folder has never been started (that is left to Windows), so it shows iOS's setup
        # assistant: wait for iOS to finish preparing its data, then skip the assistant once.
        if ($p.askSetup) {
            try {
                $su = Invoke-Vphoned 'setup.status' @{} 20000
                if ($su.setup_done -or -not $su.pending) { $a.setup = 0 }
                elseif ($su.data_migration_done) {
                    [void](Invoke-Vphoned 'setup.skip' @{ force = $true } 60000)
                    $a.setup = 0; $a.unlock = 20
                    $a.text = 'First start finished'
                } else {
                    $a.text = 'First start: iOS is preparing its data (20 minutes or more)'
                    # iOS's own log says when a write to its disk waited for seconds. The cause can be the
                    # PC's drive or the emulator itself running slowly (one report: a fast NVMe drive,
                    # idle, with waits up to 17 s), so the text names the symptom, not a cause.
                    try {
                        $in = New-Object IO.FileStream((Join-Path $p.folder 'serial.log'), 'Open', 'Read', 'ReadWrite')
                        try {
                            if ($in.Length -gt 262144) { [void]$in.Seek(-262144, 'End') }
                            $tail = (New-Object IO.StreamReader($in)).ReadToEnd()
                        } finally { $in.Dispose() }
                        $worst = 0
                        foreach ($m in [regex]::Matches($tail, 'tx_flush:\d+: \S+ tx xid \d+ took (\d+) us')) { $us = [long]$m.Groups[1].Value; if ($us -gt $worst) { $worst = $us } }
                        if ($worst -ge 3000000) { $a.text = ('First start: iOS is running very slowly on this PC (a disk write waited {0:N0} s). This can take hours' -f ($worst / 1000000)) }
                    } catch {}
                }
            } catch {}
        }
        if ($a.unlock -gt 0) {
            $a.unlock--
            try { if (-not (Invoke-Vphoned 'screen.unlock' @{} 20000).locked) { $a.unlock = 0 } } catch {}
        } elseif ($p.askLocked -and $a.setup -ne 1) {
            try { $a.locked = [bool](Invoke-Vphoned 'notify.state' @{ name = 'com.apple.springboard.lockstate' } 10000).state } catch {}
        }
        if ($p.askFold) { try { $a.fold = Get-VphoneFold } catch {} }
        if ($p.askClock) { try { [void](Sync-VphoneClock) } catch {} }
        return $a
    }
    $answered = {
        param($a, $failed)
        $st.asking = $false
        if ($failed -or -not $a) { return }
        if ($a.first) { $state.Text = 'Ready'; $st.setupTick = 0 }
        # iOS keeps the side the device was last turned to; the window starts upright. Bring iOS to
        # the window's side once it answers. A foldable phone is left alone, as in the Rotate items.
        if ($a.first -and -not $st.foldable) {
            $name = @('portrait', 'landscape-left', 'upside-down', 'landscape-right')[[int]($st.rotation / 90)]
            & $later { param($n) try { [void](Invoke-Vphoned 'display.rotation' @{ orientation = $n } 20000) } catch {} } @($name) { param($r, $failed) }
        }
        $st.first = $a.first; $st.ready = $a.ready; $st.setup = $a.setup; $st.unlock = $a.unlock
        # Say how long the first start has been going, against the 12 and 14 minutes the whole of it
        # took on the test machine (2026-12-10, two phones). Short: the bar is as wide as the phone.
        if ($a.text -and $a.text.StartsWith('First start: iOS is preparing its data')) {
            $since = $null
            try { $since = (Get-Process -Id $st.pid -ErrorAction Stop).StartTime } catch {}
            if ($since) { $a.text = 'First start: iOS is preparing its data ({0} of about 13 min)' -f [int][Math]::Floor(([datetime]::Now - $since).TotalMinutes) }
        }
        if ($a.text) { $state.Text = $a.text }
        if ($a.recovery -and -not $st.recovery) {
            $st.recovery = $true; $state.Text = 'Stopped in recovery mode: this phone cannot start iOS'
            if ([Windows.Forms.MessageBox]::Show($f, "This phone stopped in recovery mode: its boot loader did not find an iOS it can start. Waiting does not help.`n`nOpen the page that says what to do?", 'vphone-windows', 'YesNo', 'Warning') -eq 'Yes') { Start-Process $troubles }
        }
        if ($null -ne $a.fold -and -not $st.folding) { & $followFold ($a.fold -ge 90) }
        # iOS locks itself after a minute unless Auto-lock says otherwise, and a dark screen ignores
        # touches. Say how to get it back, so it is not taken for a crash.
        $hint = 'Locked: press Ctrl+H to unlock'
        if ($a.locked) { if (-not $st.locked -and -not $st.paused) { $st.locked = $true; $state.Text = $hint } }
        elseif ($null -ne $a.locked) { $st.locked = $false; if ($state.Text -eq $hint) { $state.Text = 'Ready' } }
    }.GetNewClosure()
    $t = New-Object Windows.Forms.Timer
    $t.Interval = 3000; $script:ticks = 0
    $t.Add_Tick({
        if ($st.pid -and -not (Get-Process -Id $st.pid -ErrorAction SilentlyContinue)) {
            $asked = $st.closing
            $st.closing = 'now'
            $why = $null
            if (-not $asked -and $VM) { try { $why = Get-EmulatorFailure $VM } catch {} }
            if ($why) {
                $t.Stop()
                $state.Text = 'The emulator stopped'
                if ([Windows.Forms.MessageBox]::Show($f, "The emulator stopped because of an error:`n`n$why`n`nThe whole log is qemu.err.log in $VM. Please send it with a report.$(if ($why -match 'dump saved') { ' A crash file (crash-....dmp) was saved beside it; Help > Save logs for a report... puts both into one ZIP, also after the next start.' })`n`nOpen the page that says what to do?", 'vphone-windows', 'YesNo', 'Error') -eq 'Yes') {
                    Start-Process 'https://atomsprout.com/vphone-windows/docs/guide/troubleshooting#the-emulator-stopped-because-of-an-error'
                }
            }
            if ($st.export) {
                $file = $st.export; $st.export = $null
                $t.Stop()
                [void](Show-PhoneTransfer $f 'Export' $VM $file)
            }
            $f.Close(); return
        }
        if ($st.install -and -not $st.install.process.HasExited) {
            try {
                $tail = Get-Content -LiteralPath $st.install.error -Tail 20
                $uploads = [regex]::Matches(($tail -join "`n"), 'Uploaded (\d+) / (\d+) bytes')
                if ($uploads.Count) {
                    $last = $uploads[$uploads.Count - 1]
                    $sent = [double]$last.Groups[1].Value; $total = [double]$last.Groups[2].Value
                    if ($sent -ge $total) { $state.Text = "Installing $($st.install.name): signing and installing..." }
                    elseif ($total -gt 0) { $state.Text = "Installing $($st.install.name): uploading $([int][math]::Floor(100 * $sent / $total))%" }
                }
            } catch {}
        }
        if ($st.install -and $st.install.process.HasExited) {
            $job = $st.install; $st.install = $null
            try {
                if ($job.process.ExitCode -eq 0) { $state.Text = "Installed $($job.name)" }
                else {
                    $reason = ([string](Get-Content -LiteralPath $job.output -Raw)).Trim()
                    if (-not $reason) { $reason = ([string](Get-Content -LiteralPath $job.error -Raw)).Trim() }
                    $state.Text = 'Install failed: ' + (Get-InstallFailure $reason)
                }
            } catch { $state.Text = "Install failed: $($_.Exception.Message)" }
            finally {
                $job.process.Dispose()
                Remove-Item -LiteralPath $job.output, $job.error -ErrorAction SilentlyContinue
            }
        }
        if ($st.check -and $st.check.IsCompleted) { & $checkDone }
        if ($st.asking -or $st.paused -or $st.pausing -or $st.closing) { return }
        $script:ticks++
        if ($st.ready -and $st.setup -eq 1) { $st.setupTick++ }
        $st.asking = $true
        & $later $ask @(@{
            ready = [bool]$st.ready; first = [bool]$st.first; setup = [int]$st.setup; unlock = [int]$st.unlock
            askSetup = ($st.ready -and $st.setup -eq 1 -and $st.setupTick % 10 -eq 1)
            askLocked = ($script:ticks % 2 -eq 0); askClock = ($st.ready -and $script:ticks % 200 -eq 0)
            folder = $(if (-not $st.recovery) { [string]$VM }); askFold = ($st.foldable -and -not $st.folding)
        }) $answered
    }.GetNewClosure())
    $t.Start()

    # Take QEMU's window in as soon as it exists.
    $adopt = New-Object Windows.Forms.Timer
    $adopt.Interval = 100
    $adopt.Add_Tick({
        if ($st.phone -ne [IntPtr]::Zero) {
            if (-not [VPhone.Win]::IsWindow($st.phone)) { $st.phone = [IntPtr]::Zero; $adopt.Interval = 100 }
            return
        }
        $q = if ($st.pid) { Get-Process -Id $st.pid -ErrorAction SilentlyContinue }
             else { Get-Process qemu-system-aarch64 -ErrorAction SilentlyContinue | Select-Object -First 1 }
        if (-not $q -or $q.MainWindowHandle -eq [IntPtr]::Zero) { return }
        $st.pid = $q.Id
        $h = $q.MainWindowHandle
        $r = New-Object VPhone.Win+RECT
        if (-not $st.shown -and [VPhone.Win]::GetClientRect($h, [ref]$r) -and $r.R -gt 100 -and $r.B -gt 100) { $st.native = @($r.R, $r.B) }
        # Hidden while it changes, so the taskbar drops its button: off come the caption, frame,
        # system menu and minimise / maximise boxes (0x00CF0000) and the taskbar style; on goes
        # WS_POPUP; and this window becomes its owner, which keeps it directly above this one and
        # minimises it with this one.
        [void][VPhone.Win]::ShowWindowAsync($h, 0)
        $style = [VPhone.Win]::GetWindowLongPtr($h, -16).ToInt64()
        [void][VPhone.Win]::SetWindowLongPtr($h, -16, [IntPtr](($style -band (-bnot 0x00CF0000L)) -bor 0x80000000L))
        $ex = [VPhone.Win]::GetWindowLongPtr($h, -20).ToInt64()
        [void][VPhone.Win]::SetWindowLongPtr($h, -20, [IntPtr]($ex -band (-bnot 0x00040000L)))
        [void][VPhone.Win]::SetWindowLongPtr($h, -8, $f.Handle)
        $st.phone = $h
        $r = $view.RectangleToScreen($view.ClientRectangle)
        # 0x4074: as above, plus "the frame changed" and "show".
        [void][VPhone.Win]::SetWindowPos($h, [IntPtr]::Zero, $r.X, $r.Y, $r.Width, $r.Height, 0x4074)
        & $place
        $adopt.Interval = 1000
    }.GetNewClosure())
    $adopt.Start()
    # A mistake in a menu action shows in the status bar instead of a crash dialog.
    [Windows.Forms.Application]::add_ThreadException({ param($sender, $e) $state.Text = "Error: $($e.Exception.Message)" }.GetNewClosure())
    # This process is started hidden, and Windows applies "hidden" to the first show of a normal
    # window. Let that first show be used up, then show the window for real.
    $f.Show()
    [void][VPhone.Win]::ShowWindowAsync($f.Handle, 5)
    if ($icons.Count) {
        [void][VPhone.Win]::SendMessage($f.Handle, 0x80, [IntPtr]1, $icons[0].Handle)
        [void][VPhone.Win]::SendMessage($f.Handle, 0x80, [IntPtr]0, $icons[1].Handle)
    }
    $f.Activate()
    [Windows.Forms.Application]::Run($f)
}

if ($Install) {
    try { Install-VphoneApp -Path $Install -Launch $Launch | ConvertTo-Json -Depth 20; exit 0 }
    catch { $_.Exception.Message; exit 1 }
}
elseif ($Attend -or $Bar) {
    # No console here, so anything that goes wrong is written where it can be found.
    $log = Join-Path $env:TEMP 'vphone-shell.log'
    try { Show-VphoneShell -Wait:$Attend }
    catch { "$(Get-Date -Format s) $_`n$($_.ScriptStackTrace)" | Add-Content -LiteralPath $log; exit 1 }
    finally { if ($DropFile) { Remove-Item -LiteralPath $DropFile -ErrorAction SilentlyContinue } }
}
elseif ($Button -eq 'mute') { Switch-SilentMode; '{"button":"mute","silent_mode":"switched"}' }
elseif ($Button) { Invoke-Vphoned 'input.button' @{ name = $Button } | ConvertTo-Json -Compress }
elseif ($Unlock) { Invoke-Vphoned 'screen.unlock' | ConvertTo-Json -Compress }
elseif ($Clock) { Sync-VphoneClock | ConvertTo-Json -Compress }
elseif ($Screenshot) { Save-VphoneScreenshot $Screenshot; "saved $Screenshot" }
elseif ($Rpc) {
    $p = @{}; ($Params | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $p[$_.Name] = $_.Value }
    Invoke-Vphoned $Rpc $p | ConvertTo-Json -Depth 8
}
elseif ($Stop) {
    $q = Get-Process qemu-system-aarch64 -ErrorAction SilentlyContinue
    if (-not $q) { 'vphone is not running.'; exit 0 }
    try { [void](Invoke-Vphoned 'system.shutdown' @{ force = $true }) }
    catch { "Could not reach iOS ($($_.Exception.Message)); it may still be booting. Nothing was stopped."; exit 1 }
    'iOS is shutting down...'
    if ($q.WaitForExit(90000)) { 'vphone stopped.' } else { 'Still running after 90 s; close it with: taskkill /IM qemu-system-aarch64.exe /F'; exit 1 }
}
else { Get-Content $PSCommandPath -TotalCount 12 | ForEach-Object { $_ -replace '^# ?', '' } }
