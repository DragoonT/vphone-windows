# vphone-windows launcher: boots a vphone VM folder with the native Windows QEMU and shows the
# iPhone screen in a window. Double-click vphone.cmd, or:
#   powershell -ExecutionPolicy Bypass -File app\vphone.ps1 [-VM <folder>] [-Qmp 4455]
# Hybrid processors use performance cores by default; -AllCores disables this pinning.
# -Smp defaults to 8, or to the number of host threads QEMU may use when that is lower.
# -Safe starts the phone in safe mode: its graphics leave out the features that drivers have
# mishandled, and the graphics card works on copies of the phone's memory. Slower; for a PC where
# the phone does not start or crashes.
# Several phones can run at once, each from its own folder: start the next one with its -VM. -Phones 2
# (or VPHONE_PHONES=2 in the environment) says from the first one on that the PC is shared by two, so
# that each gets half of the fast cores. -ListRunning shows the phones that run; -Stop -VM <folder>
# stops one of them, -StopAll all of them.
# -CopyTo <new folder> copies the phone of -VM, shut down, into a second phone with an identity of its own.
param(
    [string]$VM   = (Join-Path $PSScriptRoot '..\_work\vm-ios27'),
    [string]$Qemu = (Join-Path $PSScriptRoot '..\_work\out\qemu-release\qemu-system-aarch64.exe'),
    [string]$Dlls = 'D:\msys64\clang64\bin',
    [int]$Smp = 8, [string]$Mem = '8G', [int]$Qmp = 4455, [switch]$Console,
    [string]$BiosDir = (Join-Path $PSScriptRoot "../external/qemu-vphone/pc-bios"),
    [int]$Vsock = 4456, [switch]$Stop, [switch]$NoBar, [string[]]$Extra = @(),
    # -Gui: started from a shortcut, so report through dialogs instead of a console.
    # -ChooseVM: show the list of phones even when there is only one (installed copy only).
    [switch]$Gui, [switch]$ChooseVM, [switch]$AllCores, [string]$Export, [string]$CopyTo, [switch]$Safe,
    # Names of their own: PowerShell takes $List and $list for one variable, and a [switch] stays one.
    [int]$Phones = 0, [switch]$ListRunning, [switch]$StopAll
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'vphone-transfer-ui.ps1')
. (Join-Path $PSScriptRoot 'vphone-devices.ps1')
. (Join-Path $PSScriptRoot 'vphone-glfix.ps1')
# Resolve development defaults only; explicit paths retain their existing meaning.
if (-not $PSBoundParameters.ContainsKey('Qemu') -and -not (Test-Path -LiteralPath $Qemu -PathType Leaf)) {
    foreach ($relative in '..\_work\qemu-vphone\build-opt\qemu-system-aarch64.exe', '..\_work\qemu-vphone\build\qemu-system-aarch64.exe') {
        $candidate = Join-Path $PSScriptRoot $relative
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $Qemu = $candidate; break }
    }
}

function Show-Note([string]$Text, [string]$Icon = 'Information') {
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($Text, 'vphone-windows', 'OK', $Icon)
}
# A folder for a new phone: the first that is free, or that an unfinished run left.
function Get-NewPhoneFolder($Device) {
    $name = if ($Device.Name -eq 'ios27') { 'phone' } else { $Device.Name }
    for ($i = 1; $i -lt 100; $i++) {
        $path = Join-Path $env:LOCALAPPDATA ("vphone-windows\$name" + $(if ($i -gt 1) { "-$i" }))
        if (-not (Test-Path -LiteralPath $path)) { return $path }
        if (Test-Path -LiteralPath (Join-Path $path '.vphone-copy-done')) { continue }
        if ((Test-Path -LiteralPath (Join-Path $path '.vphone-copy-started')) -or -not (Get-ChildItem -LiteralPath $path -Force | Select-Object -First 1)) { return $path }
    }
}
# Ask for an existing phone folder; nothing when cancelled or when it is not one.
function Select-PhoneFolder($Owner) {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Choose the phone folder: the one with Disk.img directly inside.'
    $dlg.ShowNewFolderButton = $false
    try {
        if ($dlg.ShowDialog($Owner) -ne 'OK') { return }
        $missing = @($PhoneFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dlg.SelectedPath $_)) })
        if ($missing) {
            [void][Windows.Forms.MessageBox]::Show($Owner, "That folder is not a phone folder: it has no $($missing -join ', ').`n`nChoose the folder that contains Disk.img itself, not the one above it.", 'vphone-windows', 'OK', 'Warning')
            return
        }
        return $dlg.SelectedPath
    } finally { $dlg.Dispose() }
}
# Ask for an exported phone and unpack it into a new folder.
function Import-Phone($Owner) {
    $zip = New-Object Windows.Forms.OpenFileDialog; $zip.Filter = 'Exported phone (*.zip)|*.zip'
    $target = New-Object Windows.Forms.FolderBrowserDialog; $target.Description = 'Choose a new empty folder for the imported phone.'
    try {
        if ($zip.ShowDialog($Owner) -ne 'OK' -or $target.ShowDialog($Owner) -ne 'OK') { return }
        # The phone could not be started from such a folder (see the check before the emulator starts); refuse before the copy.
        if ($target.SelectedPath.IndexOfAny([char[]]'[]') -ge 0) {
            [void][Windows.Forms.MessageBox]::Show($Owner, "Choose a folder whose path has no [ ]: the phone could not be started from $($target.SelectedPath).", 'vphone-windows', 'OK', 'Warning')
            return
        }
        if (Show-PhoneTransfer $Owner 'Import' $target.SelectedPath $zip.FileName) { return $target.SelectedPath }
    } finally { $zip.Dispose(); $target.Dispose() }
}
# The phones this copy knows: one folder per line. The last one used is in vm-folder.txt, which
# versions before 0.5.3 had alone.
$phonesFile = Join-Path $env:APPDATA 'vphone-windows\phones.txt'
$savedFile = Join-Path $env:APPDATA 'vphone-windows\vm-folder.txt'
# Exists while "Two phones at once" in the list of phones is ticked.
$twoFile = Join-Path $env:APPDATA 'vphone-windows\two-phones.txt'
# Ask where a copy of this phone goes, and make it. Returns its folder, or nothing.
function Copy-Phone($Owner, [string]$Folder) {
    if (Test-PhoneDiskOpen $Folder) {
        [void][Windows.Forms.MessageBox]::Show($Owner, "This phone is running, or another program uses its disk. Shut it down first, then copy it.`n`n$Folder", 'vphone-windows', 'OK', 'Information')
        return
    }
    # Beside the phone, under the first free name.
    # A copy of "phone-2" becomes "phone-3", not "phone-2-2".
    $base = $Folder -replace '-\d{1,2}$', ''
    if (-not (Test-Path -LiteralPath $base)) { $base = $Folder }
    $target = ''
    for ($i = 2; $i -lt 100; $i++) { $target = "$base-$i"; if (-not (Test-Path -LiteralPath $target)) { break } }
    $f = New-Object Windows.Forms.Form
    $f.Text = 'Copy this phone'; $f.StartPosition = 'CenterParent'; $f.FormBorderStyle = 'FixedDialog'
    $f.MinimizeBox = $false; $f.MaximizeBox = $false; $f.ShowInTaskbar = $false
    $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.AutoScaleMode = 'Dpi'
    $f.ClientSize = New-Object Drawing.Size(600, 236)
    $text = New-Object Windows.Forms.Label; $text.SetBounds(14, 12, 572, 118)
    $text.Text = "Makes a second phone from $Folder. iOS is not installed again.`n`nThe copy has the same apps, data and signed-in accounts, and a device identity of its own (ECID). It takes the space this phone uses now, about 20 GB for a new one. This phone stays as it is and cannot run while it is copied."
    $label = New-Object Windows.Forms.Label; $label.SetBounds(14, 134, 572, 22); $label.Text = 'New folder for the copy'
    $path = New-Object Windows.Forms.TextBox; $path.SetBounds(14, 158, 466, 26); $path.Text = $target; $path.AccessibleName = $label.Text
    $browse = New-Object Windows.Forms.Button; $browse.SetBounds(486, 156, 100, 30); $browse.Text = 'Browse...'
    $go = New-Object Windows.Forms.Button; $go.SetBounds(380, 196, 100, 30); $go.Text = 'Copy'; $go.DialogResult = 'OK'
    $cancel = New-Object Windows.Forms.Button; $cancel.SetBounds(486, 196, 100, 30); $cancel.Text = 'Cancel'; $cancel.DialogResult = 'Cancel'
    $browse.Add_Click({
        $dlg = New-Object Windows.Forms.FolderBrowserDialog; $dlg.Description = 'Choose a new empty folder for the copy.'
        try { if ($dlg.ShowDialog($f) -eq 'OK') { $path.Text = $dlg.SelectedPath } } finally { $dlg.Dispose() }
    })
    $f.Controls.AddRange(@($text, $label, $path, $browse, $go, $cancel)); $f.AcceptButton = $go; $f.CancelButton = $cancel
    $font = $f.Font
    try {
        if ($f.ShowDialog($Owner) -ne 'OK') { return }
        $target = $path.Text.Trim().Trim('"')
    } finally { $f.Dispose(); $font.Dispose() }
    if ($target.Length -gt 3) { $target = $target.TrimEnd('\') }
    $full = $false; try { $full = [IO.Path]::IsPathRooted($target) -and [IO.Path]::GetFullPath($target) -eq $target } catch { }
    if (-not $full) {
        [void][Windows.Forms.MessageBox]::Show($Owner, 'Give the full path of a new folder, such as C:\vphone\second.', 'vphone-windows', 'OK', 'Warning')
        return
    }
    if (Show-PhoneTransfer $Owner 'Copy' $Folder $target) { return $target }
}
function Get-LastPhone {
    if (Test-Path -LiteralPath $savedFile) { return ([string](Get-Content -LiteralPath $savedFile -Raw -Encoding UTF8)).Trim() }
    return ''
}
# The ECID, the two boot ROM names and the screen size come from files in the phone folder, which an
# imported phone brings along, and go into QEMU's command line. A comma in one starts another QEMU
# option, and a ROM name with a path in it loads any file on the PC: refuse anything else than what
# these files are meant to hold. Returns Ecid, Rom, SepRom and Res.
function Get-PhoneConfig([string]$Folder) {
    $ecid = ([string](Get-Content -LiteralPath "$Folder/ecid" -Raw)).Trim()
    if ($ecid -notmatch '^(0[xX])?[0-9a-fA-F]{1,16}$') { throw "$Folder/ecid does not hold an ECID (up to 16 hexadecimal digits): $ecid" }
    [xml]$plist = Get-Content -LiteralPath "$Folder/config.plist" -Raw
    $rom = 'AVPBooter.vresearch1.bin'; $seprom = 'AVPSEPBooter.vresearch1.bin'
    $keys = $plist.plist.dict.ChildNodes
    for ($i = 0; $i -lt $keys.Count; $i++) {
        if ($keys[$i].Name -eq 'key' -and $keys[$i].InnerText -eq 'romImages') {
            $d = $keys[$i + 1].ChildNodes
            for ($j = 0; $j -lt $d.Count; $j++) {
                if ($d[$j].InnerText -eq 'avpBooter') { $rom = $d[$j + 1].InnerText }
                if ($d[$j].InnerText -eq 'avpSEPBooter') { $seprom = $d[$j + 1].InnerText }
            }
        }
    }
    foreach ($name in @($rom, $seprom)) {
        if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw "$Folder/config.plist names a boot ROM that is not a plain file name: $name" }
    }
    $res = '860x1864'
    if (Test-Path -LiteralPath "$Folder/gfx-res") { $res = ([string](Get-Content -LiteralPath "$Folder/gfx-res" -Raw)).Trim() }
    if ($res -notmatch '^[0-9]{3,5}x[0-9]{3,5}$') { throw "$Folder/gfx-res does not hold a screen size such as 860x1864: $res" }
    @{ Ecid = $ecid; Rom = $rom; SepRom = $seprom; Res = $res }
}
function Get-Phones {
    $seen = @{}
    $lines = @(); if (Test-Path -LiteralPath $phonesFile) { $lines = @(Get-Content -LiteralPath $phonesFile -Encoding UTF8) }
    else { $lines = @(Get-LastPhone) }
    foreach ($line in $lines) {
        $path = ([string]$line).Trim()
        if (-not $path -or $path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) { continue }
        # A drive root keeps its backslash.
        if ($path.Length -gt 3) { $path = $path.TrimEnd('\') }
        if (-not $seen.ContainsKey($path)) { $seen[$path] = $true; $path }
    }
}
function Save-Phones($Folders) {
    [void](New-Item -ItemType Directory -Force -Path (Split-Path $phonesFile -Parent))
    Set-Content -LiteralPath $phonesFile -Value (@($Folders) -join "`r`n") -Encoding UTF8
}
function Add-Phone([string]$Folder) {
    if ($Folder.Length -gt 3) { $Folder = $Folder.TrimEnd('\') }
    $all = @(Get-Phones)
    if ($all -notcontains $Folder) { Save-Phones ($all + $Folder) }
    elseif (-not (Test-Path -LiteralPath $phonesFile)) { Save-Phones $all }
}
# A creation that was started and has not finished: its folder and model, kept so that the next
# window can go on with it. Nothing when there is none, or when its folder became a phone.
$makingFile = Join-Path $env:APPDATA 'vphone-windows\making.txt'
function Get-Making {
    if (-not (Test-Path -LiteralPath $makingFile)) { return }
    $lines = @(Get-Content -LiteralPath $makingFile -Encoding UTF8)
    if ($lines.Count -lt 3 -or -not $lines[0] -or $lines[0].IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) { return }
    if (Test-PhoneFolder $lines[0]) { Clear-Making; return }
    [pscustomobject]@{ Folder = $lines[0]; Device = $lines[1]; Started = $lines[2] }
}
function Save-Making([string]$Folder, [string]$Device) {
    $old = Get-Making
    $started = if ($old -and $old.Folder -eq $Folder) { $old.Started } else { (Get-Date).ToString('yyyy-MM-dd HH:mm') }
    [void](New-Item -ItemType Directory -Force -Path (Split-Path $makingFile -Parent))
    Set-Content -LiteralPath $makingFile -Value @($Folder, $Device, $started) -Encoding UTF8
}
function Clear-Making { if (Test-Path -LiteralPath $makingFile) { Remove-Item -LiteralPath $makingFile -Force -Confirm:$false } }
# The list of phones. Returns the folder of the one to start, or nothing.
function Show-Phones {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object Windows.Forms.Form
    $f.Text = 'vphone-windows: phones'; $f.StartPosition = 'CenterScreen'; $f.MinimizeBox = $false; $f.MaximizeBox = $false
    $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.AutoScaleMode = 'Dpi'
    $f.ClientSize = New-Object Drawing.Size(840, 320); $f.MinimumSize = New-Object Drawing.Size(560, 260)
    $f.Padding = New-Object Windows.Forms.Padding(12)
    $ico = Join-Path $PSScriptRoot 'vphone.ico'
    if (Test-Path -LiteralPath $ico) { $f.Icon = New-Object Drawing.Icon($ico) }
    $list = New-Object Windows.Forms.ListView
    $list.Dock = 'Fill'; $list.View = 'Details'; $list.FullRowSelect = $true; $list.MultiSelect = $false; $list.HideSelection = $false
    $list.AccessibleName = 'Phones'
    $g = $f.CreateGraphics(); $k = $g.DpiX / 96.0; $g.Dispose()
    foreach ($c in @(@('Phone', 180), @('iOS', 80), @('Folder', 540))) { [void]$list.Columns.Add($c[0], [int]($c[1] * $k)) }
    $bar = New-Object Windows.Forms.FlowLayoutPanel
    $bar.Dock = 'Bottom'; $bar.AutoSize = $true; $bar.Padding = New-Object Windows.Forms.Padding(0, 8, 0, 0)
    $state = @{ folder = $null }
    $button = { param($text) $b = New-Object Windows.Forms.Button; $b.Text = $text; $b.AutoSize = $true; $b }
    $start = & $button 'Start'; $make = & $button 'Make a phone...'; $add = & $button 'Add a phone folder...'
    $open = & $button 'Open an exported phone...'; $copy = & $button 'Copy this phone...'; $forget = & $button 'Remove from list'
    $chosen = { if ($list.SelectedItems.Count) { $list.SelectedItems[0] } }
    $buttons = {
        $row = & $chosen
        $start.Enabled = $copy.Enabled = [bool]($row -and $row.Tag.ok); $forget.Enabled = [bool]$row
    }
    $fill = {
        param([string]$select)
        $list.BeginUpdate()
        try {
            $list.Items.Clear()
            $busy = @(Get-RunningPhones | ForEach-Object { $_.Key })
            foreach ($folder in @(Get-Phones)) {
                $ok = Test-PhoneFolder $folder
                $info = if ($ok) { Get-PhoneInfo $folder } else { [pscustomobject]@{ Title = '(not found)'; Ios = '' } }
                $row = New-Object Windows.Forms.ListViewItem($info.Title + $(if ($busy -contains (Get-FolderKey $folder)) { ' (running)' }))
                [void]$row.SubItems.Add([string]$info.Ios); [void]$row.SubItems.Add($folder)
                $row.Tag = @{ folder = $folder; ok = $ok }
                if (-not $ok) { $row.ForeColor = [Drawing.SystemColors]::GrayText }
                [void]$list.Items.Add($row)
                if ($folder -eq $select) { $row.Selected = $true; $row.Focused = $true }
            }
            if (-not $list.SelectedItems.Count -and $list.Items.Count) { $list.Items[0].Selected = $true; $list.Items[0].Focused = $true }
        } finally { $list.EndUpdate() }
        & $buttons
    }
    $added = { param($folder) if ($folder) { Add-Phone $folder; & $fill $folder; $list.Select(); $list.Refresh() } }
    $go = { $row = & $chosen; if ($row -and $row.Tag.ok) { $state.folder = $row.Tag.folder; $f.Close() } }
    $list.Add_SelectedIndexChanged({ & $buttons })
    $list.Add_ItemActivate({ & $go })
    $start.Add_Click({ & $go })
    $make.Add_Click({ & $added (Show-MakePhone $f) })
    $add.Add_Click({ & $added (Select-PhoneFolder $f) })
    $open.Add_Click({ & $added (Import-Phone $f) })
    $copy.Add_Click({ $row = & $chosen; if ($row -and $row.Tag.ok) { & $added (Copy-Phone $f $row.Tag.folder) } })
    $forget.Add_Click({
        $row = & $chosen
        if (-not $row) { return }
        if ([Windows.Forms.MessageBox]::Show($f, "Remove this phone from the list?`n`n$($row.Tag.folder)`n`nIts files stay where they are.", 'vphone-windows', 'OKCancel', 'Question') -ne 'OK') { return }
        Save-Phones @(@(Get-Phones) | Where-Object { $_ -ne $row.Tag.folder })
        & $fill ''
    })
    $bar.Controls.AddRange(@($start, $make, $copy, $add, $open, $forget))
    $two = New-Object Windows.Forms.CheckBox
    $two.Text = 'Two phones at once: each gets half of the fast processor cores from its next start'
    $two.Dock = 'Bottom'; $two.AutoSize = $true; $two.Padding = New-Object Windows.Forms.Padding(4, 8, 0, 0)
    $two.Checked = Test-Path -LiteralPath $twoFile
    $two.Add_CheckedChanged({
        try {
            if ($two.Checked) {
                [void](New-Item -ItemType Directory -Force -Path (Split-Path $twoFile -Parent))
                [IO.File]::WriteAllText($twoFile, '2')
            } else { [IO.File]::Delete($twoFile) }
        } catch { Show-Note "$_" 'Warning' }
    })
    $f.Controls.Add($list); $f.Controls.Add($two); $f.Controls.Add($bar); $f.AcceptButton = $start
    & $fill (Get-LastPhone)
    $f.Add_Shown({ $f.Activate(); $list.Select() })
    # Started hidden from a shortcut, the first show of a window is swallowed; spend it here.
    $font = $f.Font; $icon = $f.Icon
    try {
        $f.Show(); $f.Hide()
        [void]$f.ShowDialog()
        $state.folder
    } finally { $f.Dispose(); if ($font) { $font.Dispose() }; if ($icon) { $icon.Dispose() } }
}
# Preset (optional): Device, a model's Id to select; Start, to begin at once when the check of the
# PC names no problem.
function Show-MakePhone($Owner, $Preset = $null) {
    $f = New-Object Windows.Forms.Form
    $f.Text = 'Make a phone folder'; $f.StartPosition = 'CenterParent'
    $f.ClientSize = New-Object Drawing.Size(660, 598); $f.AutoScaleMode = 'Dpi'
    $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $deviceLabel = New-Object Windows.Forms.Label; $deviceLabel.Text = 'Phone:'; $deviceLabel.SetBounds(12, 15, 60, 24)
    $device = New-Object Windows.Forms.ComboBox; $device.DropDownStyle = 'DropDownList'; $device.SetBounds(76, 12, 250, 28)
    $device.AccessibleName = 'Phone'
    foreach ($d in $PhoneDevices) { [void]$device.Items.Add("$($d.Title), $(Get-PhoneSystem $d)") }
    $intro = New-Object Windows.Forms.Label
    $intro.SetBounds(12, 46, 636, 64)
    $destination = New-Object Windows.Forms.TextBox
    $destination.SetBounds(12, 116, 530, 28); $destination.AccessibleName = 'Phone folder'
    $browse = New-Object Windows.Forms.Button; $browse.Text = 'Browse...'; $browse.SetBounds(550, 114, 98, 30)
    $picked = @{ path = $false }
    $browse.Add_Click({
        $picker = New-Object Windows.Forms.FolderBrowserDialog
        try { if ($picker.ShowDialog($f) -eq 'OK') { $destination.Text = $picker.SelectedPath; $picked.path = $true } }
        finally { $picker.Dispose() }
    })
    $useWsl = New-Object Windows.Forms.CheckBox; $useWsl.SetBounds(12, 178, 636, 26)
    $useWsl.Text = 'Make it in WSL instead (the way before 0.6.0; slower, needs WSL2)'
    $describe = {
        $d = $PhoneDevices[$device.SelectedIndex]
        $intro.Text = "$($d.Note) " + $(if ($useWsl.Checked) { "Needs WSL2; no Ubuntu setup needed. The first phone needs 150 GiB free on one drive while it is made. About an hour on the test PC, longer on a slower PC or connection; downloads about $($d.Download) GB of firmware plus tools." }
            else { "Nothing else has to be installed. Downloads about $($d.Download) GB of firmware from Apple once, then takes about $MakeMinutes minutes on the test PC, longer on a slower one. Needs $($MakeRoomGB + [Math]::Ceiling([double]$d.Download)) GiB free while it is made; the phone keeps about 20." })
        if (-not $picked.path) { $destination.Text = Get-NewPhoneFolder $d }
    }
    $device.Add_SelectedIndexChanged($describe)
    $device.SelectedIndex = 0
    $left = Get-Making
    $wanted = if ($Preset -and $Preset.Device) { $Preset.Device } elseif ($left) { $left.Device } else { '' }
    for ($i = 0; $i -lt $PhoneDevices.Count; $i++) { if ($PhoneDevices[$i].Id -eq $wanted) { $device.SelectedIndex = $i } }
    if ($left -and $left.Device -eq $PhoneDevices[$device.SelectedIndex].Id) { $destination.Text = $left.Folder; $picked.path = $true } else { $left = $null }
    $remove = New-Object Windows.Forms.CheckBox; $remove.SetBounds(12, 150, 636, 26)
    $again = New-Object Windows.Forms.CheckBox; $again.SetBounds(12, 206, 636, 26)
    $again.Text = 'Install iOS again (if a phone made in WSL stops in recovery mode)'
    $progress = New-Object Windows.Forms.Label; $progress.SetBounds(12, 236, 636, 62)
    $progress.Text = 'Choose an empty Windows folder. Start again with the same folder to resume.'
    if ($left) { $progress.Text = "A creation in this folder was started on $($left.Started) and did not finish. Start goes on from where it stopped: what was downloaded and the steps that finished are kept." }
    $bar = New-Object Windows.Forms.ProgressBar; $bar.SetBounds(12, 300, 636, 10); $bar.Maximum = 1000; $bar.Visible = $false
    $tail = New-Object Windows.Forms.TextBox; $tail.SetBounds(12, 316, 636, 222)
    $tail.Multiline = $true; $tail.ReadOnly = $true; $tail.ScrollBars = 'Both'; $tail.WordWrap = $false
    $start = New-Object Windows.Forms.Button; $start.Text = 'Start'; $start.SetBounds(440, 552, 100, 32)
    $cancel = New-Object Windows.Forms.Button; $cancel.Text = 'Cancel'; $cancel.SetBounds(548, 552, 100, 32)
    $showLog = New-Object Windows.Forms.Button; $showLog.Text = 'Show log'; $showLog.SetBounds(12, 552, 110, 32)
    $showLog.Anchor = 'Bottom, Left'; $showLog.Visible = $false
    # The log grows with the window; the rest keeps its place.
    foreach ($c in $intro, $destination, $progress, $remove, $useWsl, $again, $bar) { $c.Anchor = 'Top, Left, Right' }
    $browse.Anchor = 'Top, Right'; $tail.Anchor = 'Top, Bottom, Left, Right'
    $start.Anchor = 'Bottom, Right'; $cancel.Anchor = 'Bottom, Right'
    $f.MinimumSize = $f.Size
    $job = @{ process = $null; folder = $null; log = $null; cancel = $false; killer = $null; read = [long]0; rest = ''; made = @{}; status = ''; view = 'steps'; problem = $false; shown = ''; shownLog = ''; auto = $false }
    # Before anything is started, the log's place says what this PC is and whether it will do.
    $check = {
        try {
            $need = $MakeRoomGB + [int][Math]::Ceiling([double]$PhoneDevices[$device.SelectedIndex].Download)
            if ($useWsl.Checked) {
                $there = @()
                try { $there = @(& wsl.exe -l -q 2>$null | ForEach-Object { ($_ -replace "`0", '').Trim() }) } catch {}
                $need = if ($there -contains 'vphone-make') { 130 } else { 150 }
            } else {
                # The firmware an earlier phone left beside this folder is not downloaded again.
                $kept = Get-Item -Path (Join-Path (Split-Path $destination.Text -Parent) "vphone-make-files\$($PhoneDevices[$device.SelectedIndex].Id)*_Restore.ipsw") -ErrorAction SilentlyContinue
                if ($kept) { $need = $MakeRoomGB }
            }
            $result = @(Get-PcCheck (Get-PcFacts $destination.Text) $need $useWsl.Checked)
            $job.problem = [bool]@($result | Where-Object { $_.Level -eq 'problem' }).Count
            $tail.Text = "This PC:`r`n" + (Format-PcCheck $result)
        } catch { }
    }
    $way = {
        $remove.Text = if ($useWsl.Checked) { 'Remove the build environment afterwards (frees about 60 GB)' } else { 'Delete the downloaded firmware afterwards (frees about 14 GB; a second phone would use it again)' }
        $again.Visible = $useWsl.Checked; if (-not $useWsl.Checked) { $again.Checked = $false }
        & $describe
    }
    & $way
    $useWsl.Add_CheckedChanged({ & $way; & $check })
    $maker = Join-Path $PSScriptRoot 'vphone-make.ps1'
    $showLog.Add_Click({
        $job.view = if ($job.view -eq 'log') { 'steps' } else { 'log' }
        $showLog.Text = if ($job.view -eq 'log') { 'Show steps' } else { 'Show log' }
        $job.shown = ''; $job.shownLog = ''; $tail.Text = ''
    })
    $begin = {
        try {
            $job.folder = [IO.Path]::GetFullPath($destination.Text)
            $job.log = Join-Path $env:TEMP ('vphone-make-' + [guid]::NewGuid().ToString('N') + '.log')
            $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$maker`"", '-Destination', ('"' + $job.folder.TrimEnd('\') + '"'), '-Log', "`"$($job.log)`"", '-Device', "`"$($PhoneDevices[$device.SelectedIndex].Id)`"")
            if ($useWsl.Checked) { $args += '-Wsl' }
            if ($remove.Checked) { $args += $(if ($useWsl.Checked) { '-RemoveDistro' } else { '-RemoveFiles' }) }
            if ($again.Checked) { $args += '-Reinstall' }
            $job.process = Start-Process powershell.exe -WindowStyle Hidden -ArgumentList $args -PassThru
            [void]$job.process.Handle
            foreach ($c in $start, $device, $browse, $destination, $remove, $useWsl, $again) { $c.Enabled = $false }
            $job.read = [long]0; $job.rest = ''; $job.made = @{ Of = $(if ($useWsl.Checked) { 6 } else { 2 }) }; $job.status = ''; $tail.Text = ''; $job.shown = ''; $job.shownLog = ''
            $bar.Value = 0; $bar.Visible = $true; $showLog.Visible = $true
            Save-Making $job.folder $PhoneDevices[$device.SelectedIndex].Id
            $progress.Text = 'Checking this PC...'
            $timer.Start()
        } catch { $progress.Text = $_.Exception.Message; $job.process = $null }
    }
    $start.Add_Click($begin)
    $stop = {
        if ($job.process -and -not $job.process.HasExited) {
            if (-not $job.cancel) {
                $job.cancel = $true
                Set-Content -LiteralPath ($job.log + '.cancel') -Value 'cancel' -Encoding ASCII
                $progress.Text = 'Stopping the build process tree...'
                $job.killer = [Diagnostics.Stopwatch]::StartNew()
            }
            return
        }
        $job.folder = $null; $f.Close()
    }
    $cancel.Add_Click($stop)
    $f.Add_FormClosing({
        param($sender, $e)
        if ($job.process -and -not $job.process.HasExited) { $e.Cancel = $true; & $stop }
    })
    $timer = New-Object Windows.Forms.Timer; $timer.Interval = 500
    $timer.Add_Tick({
        if (-not $job.process) { return }
        try {
            $lines = $null; $got = 0
            if ([IO.File]::Exists($job.log)) {
                # Every new line is read here, not only the 300 below: the maker's own lines (a step
                # can write thousands of others after its STEP line) and, through Update-MakeState, the
                # part and its start. -cmatch: iOS's restore writes "Done sending filesystem", which is
                # not the maker's DONE.
                $in = New-Object IO.FileStream($job.log, 'Open', 'Read', 'ReadWrite')
                try {
                    if ($in.Length -lt $job.read) { $job.read = [long]0; $job.rest = ''; $job.shownLog = '' }
                    $avail = $in.Length - $job.read
                    if ($avail -gt 0) {
                        [void]$in.Seek($job.read, 'Begin')
                        $bytes = New-Object byte[] ([int][Math]::Min(4194304, $avail))
                        $got = $in.Read($bytes, 0, $bytes.Length); $job.read += $got
                    }
                } finally { $in.Dispose() }
                if ($got -gt 0) {
                    $new = @(($job.rest + [Text.Encoding]::UTF8.GetString($bytes, 0, $got)) -split "`r?`n")
                    $job.rest = $new[-1]
                    if ($new.Count -gt 1) {
                        $whole = @($new[0..($new.Count - 2)])
                        Update-MakeState $job.made $whole ([datetime]::Now)
                        $own = @($whole | Where-Object { $_ -cmatch '^(STEP |PROGRESS |DONE |FAILED )' })
                        if ($own.Count) { $job.status = $own[-1] }
                    }
                }
                if ($job.view -eq 'log' -and ($got -gt 0 -or -not $job.shownLog)) {
                    $lines = @(Get-Content -LiteralPath $job.log -Tail 300 -Encoding UTF8)
                    $text = $lines -join "`r`n"
                    # Follow the end only while the end is in view: someone who scrolled up to read keeps
                    # that place until they scroll back down.
                    $bottom = $tail.GetLineFromCharIndex($tail.GetCharIndexFromPosition((New-Object Drawing.Point(1, ($tail.ClientSize.Height - 1)))))
                    $atEnd = $tail.TextLength -eq 0 -or $bottom -ge $tail.GetLineFromCharIndex($tail.TextLength) - 1
                    if ($text -ne $job.shownLog -and $atEnd) { $job.shownLog = $text; $tail.Text = $text; $tail.SelectionStart = $tail.TextLength; $tail.ScrollToCaret() }
                }
                $steps = Get-MakeSteps $job.made $PhoneDevices[$device.SelectedIndex].Id ([datetime]::Now)
                $bar.Value = [int](1000 * $steps.Fraction)
                if ($job.view -ne 'log') {
                    $list = $steps.Lines -join "`r`n"
                    if ($list -ne $job.shown) { $job.shown = $list; $tail.Text = $list }
                }
                $status = @($job.status | Where-Object { $_ })
                if ($status.Count -and -not $job.cancel) {
                    $where = if ($job.made.Count -and $status[-1] -cnotmatch '^(DONE |FAILED )') { Get-MakeProgress $job.made $PhoneDevices[$device.SelectedIndex].Id ([datetime]::Now) } else { '' }
                    # The maker's own last line goes below, unless it only names the step again.
                    $progress.Text = if (-not $where) { $status[-1] } elseif ($status[-1] -cmatch '^STEP ') { $where } else { $where + "`r`n" + ($status[-1] -replace '^PROGRESS ', '') }
                }
            }
            if ($job.cancel -and -not $job.process.HasExited -and $job.killer.Elapsed.TotalSeconds -gt 10) {
                [void](Start-Process taskkill.exe -WindowStyle Hidden -ArgumentList @('/PID', $job.process.Id, '/T', '/F') -PassThru)
                $job.killer.Restart()
            }
            if (-not $job.process.HasExited) { return }
            $timer.Stop()
            if ($null -eq $lines -and [IO.File]::Exists($job.log)) { $lines = @(Get-Content -LiteralPath $job.log -Tail 300 -Encoding UTF8) }
            if ($null -eq $lines) { $lines = @() }
            $success = $job.process.ExitCode -eq 0 -and -not $job.cancel
            $job.process.Dispose(); $job.process = $null
            if ($success) { $success = Test-PhoneFolder $job.folder }
            if ($success) {
                Clear-Making
                # The build environment already had this model finished, and only copied it.
                $reused = @($lines | Where-Object { $_ -cmatch '^PROGRESS REUSED (.+)$' })
                if ($reused.Count) {
                    [void][Windows.Forms.MessageBox]::Show($f, ($reused[-1] -replace '^PROGRESS REUSED ', '') + "`n`nNothing new was downloaded or installed. To make a new phone instead, choose a new empty folder, tick ""Install iOS again"" and click Start.", 'vphone-windows', 'OK', 'Information')
                }
                $f.DialogResult = 'OK'; $f.Close(); return
            }
            $progress.Text = "Stopped. See the log below and $($job.log). Start again to resume."
            $bar.Visible = $false
            if ($job.view -ne 'log') { $job.view = 'log'; $showLog.Text = 'Show steps'; $job.shownLog = $lines -join "`r`n"; $tail.Text = $job.shownLog; $tail.SelectionStart = $tail.TextLength; $tail.ScrollToCaret() }
            $report = [IO.Path]::ChangeExtension($job.log, '.report.txt')
            if (Test-Path -LiteralPath $report) {
                $progress.Text = "Stopped. Start again to resume. To report it, attach $report to a new issue at github.com/atomsprout/vphone-windows/issues."
            }
            $job.folder = $null; $job.cancel = $false
            foreach ($c in $start, $device, $browse, $destination, $remove, $useWsl, $again) { $c.Enabled = $true }
            # Asked for once: a run that stopped after it goes on from there.
            $again.Checked = $false
        } catch { $progress.Text = $_.Exception.Message }
    })
    $f.Controls.AddRange(@($deviceLabel, $device, $intro, $destination, $browse, $remove, $useWsl, $again, $progress, $bar, $tail, $showLog, $start, $cancel))
    $f.Add_Shown({
        & $check
        # Shown comes twice here (the form is shown once before ShowDialog): start once.
        if ($Preset -and $Preset.Start -and -not $job.auto -and -not $job.process) {
            $job.auto = $true
            if ($job.problem) { $progress.Text = 'Not started: the check below names a problem on this PC. Change what it names (another folder, for free space), or click Start to try anyway.' }
            else { & $begin }
        }
    })
    $destination.Add_Leave({ if (-not $job.process) { & $check } })
    $font = $f.Font
    $f.Show(); $f.Hide()
    try { if ($f.ShowDialog($Owner) -eq 'OK') { return $job.folder } }
    finally { $timer.Stop(); $timer.Dispose(); $f.Dispose(); if ($font) { $font.Dispose() } }
}
# First start of the installed copy: say what a phone folder is, where to get one, and let the
# user choose it. Returns the folder, or nothing if the user closed the window.
function Show-FirstStart {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $guide = 'https://atomsprout.com/vphone-windows/docs/guide/install'
    $ipsw  = 'https://updates.cdn-apple.com/2026FallFCS/38dca0ee-bb5d-4132-ad13-62d57bcd6d32/iPhone17,3_27.0.1_24A446_Restore.ipsw'
    $f = New-Object Windows.Forms.Form
    $f.Text = 'vphone-windows: choose your phone folder'; $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.AutoScaleMode = 'Dpi'
    $f.ClientSize = New-Object Drawing.Size(600, 540); $f.Padding = New-Object Windows.Forms.Padding(18)
    $ico = Join-Path $PSScriptRoot 'vphone.ico'
    if (Test-Path -LiteralPath $ico) { $f.Icon = New-Object Drawing.Icon($ico) }
    $p = New-Object Windows.Forms.FlowLayoutPanel
    $p.Dock = 'Fill'; $p.FlowDirection = 'TopDown'; $p.WrapContents = $false
    $boldFont = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
    $add = {
        param($text, $bold, $url)
        $l = if ($url) { New-Object Windows.Forms.LinkLabel } else { New-Object Windows.Forms.Label }
        $l.Text = $text; $l.AutoSize = $true; $l.MaximumSize = New-Object Drawing.Size(520, 0)
        $l.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 10)
        if ($bold) { $l.Font = $boldFont }
        if ($url) { $l.Tag = $url; $l.Add_LinkClicked({ Start-Process $this.Tag }) }
        $p.Controls.Add($l)
    }
    & $add 'One more thing before iOS can start' $true
    & $add 'This app is the emulator. iOS itself is not included: it runs from a phone folder that you make once on your own PC, from firmware that Apple publishes.'
    & $add 'If you already have a phone folder, choose it below. It is the folder that has Disk.img, nvram.bin, ecid and config.plist directly inside.'
    & $add "If you do not have one yet, click one of the Make buttons below. Nothing else has to be installed. It downloads about 14 GB of firmware from Apple, then takes about $MakeMinutes minutes on the test PC and longer on a slower one, needs about 75 GiB free meanwhile, and starts the phone when it is done."
    $unfinished = Get-Making
    if ($unfinished) { & $add "A phone was being made in $($unfinished.Folder) (started $($unfinished.Started)) and did not finish. Continue making it goes on from where it stopped." }
    & $add 'Open the step-by-step guide' $false $guide
    & $add "Apple's firmware file this project is tested with (iPhone17,3, iOS 27.0.1, about 12 GB)" $false $ipsw
    $bar = New-Object Windows.Forms.FlowLayoutPanel
    $bar.Dock = 'Bottom'; $bar.FlowDirection = 'RightToLeft'; $bar.AutoSize = $true
    $bar.WrapContents = $true
    $state = @{ folder = $null }
    $close = New-Object Windows.Forms.Button; $close.Text = 'Close'; $close.AutoSize = $true
    $close.Add_Click({ $f.Close() })
    $pick = New-Object Windows.Forms.Button; $pick.Text = 'Choose phone folder...'; $pick.AutoSize = $true
    $pick.Add_Click({ $folder = Select-PhoneFolder $f; if ($folder) { $state.folder = $folder; $f.Close() } })
    $makers = @(foreach ($d in @($PhoneDevices | Where-Object { -not $_.PSObject.Properties['FirstPage'] -or $_.FirstPage })) {
        $b = New-Object Windows.Forms.Button; $b.Text = "Make an $($d.Title)"; $b.AutoSize = $true; $b.Tag = $d.Id
        $b.Add_Click({
            $folder = Show-MakePhone $f @{ Device = $this.Tag; Start = $true }
            if ($folder) { $state.folder = $folder; $f.Close() }
        })
        $b
    })
    # The bar fills from the right, so the makers go in backwards to read iPhone 16, iPhone Duo,
    # iPad mini from left to right.
    [array]::Reverse($makers)
    if ($unfinished) {
        $b = New-Object Windows.Forms.Button; $b.Text = 'Continue making it'; $b.AutoSize = $true; $b.Tag = $unfinished.Device
        $b.Add_Click({
            $folder = Show-MakePhone $f @{ Device = $this.Tag; Start = $true }
            if ($folder) { $state.folder = $folder; $f.Close() }
        })
        $makers = @($b) + $makers
    }
    $open = New-Object Windows.Forms.Button; $open.Text = 'Open an exported phone...'; $open.AutoSize = $true
    $open.Add_Click({ $folder = Import-Phone $f; if ($folder) { $state.folder = $folder; $f.Close() } })
    $bar.Controls.AddRange(@($close) + $makers + @($pick, $open))
    $f.Controls.Add($p); $f.Controls.Add($bar); $f.AcceptButton = $pick
    # Started hidden from a shortcut, the first show of a window is swallowed; spend it here.
    $font = $f.Font; $icon = $f.Icon
    try {
        $f.Show(); $f.Hide()
        [void]$f.ShowDialog()
        $state.folder
    } finally { $f.Dispose(); if ($boldFont) { $boldFont.Dispose() }; if ($font) { $font.Dispose() }; if ($icon) { $icon.Dispose() } }
}
# Held by one start at a time, from the look at the running phones until this one is among them: two
# starts at the same moment would take the same ports, or the same phone.
$startLock = $null
function Enter-Start {
    $script:startLock = New-Object Threading.Mutex($false, 'Local\vphone-windows-start')
    # An error here is a start that ended without letting go; the lock is ours then.
    $mine = $true
    try { $mine = $script:startLock.WaitOne(180000) } catch { }
    if (-not $mine) {
        $script:startLock.Dispose(); $script:startLock = $null
        throw 'Another phone is still being started. Try again in a moment.'
    }
}
# Asked before a phone starts without fast cores of its own. True to start it all the same.
function Confirm-SlowPhone {
    Add-Type -AssemblyName System.Windows.Forms
    $tip = if ($Phones -gt 1) { "This PC has too few fast cores for one more phone." }
        else { "For two phones of the same speed: shut the other one down, tick `"Two phones at once`" in the list of phones, and start both again." }
    [Windows.Forms.MessageBox]::Show("The phones that run have taken this PC's fast processor cores, so this one would be much slower.`n`n$tip`n`nStart it anyway?", 'vphone-windows', 'YesNo', 'Question', 'Button2') -eq 'Yes'
}
function Exit-Start {
    if (-not $script:startLock) { return }
    try { $script:startLock.ReleaseMutex() } catch { }
    $script:startLock.Dispose(); $script:startLock = $null
}
trap { if ($startLock) { Exit-Start }; if ($Gui){ Show-Note "$_" 'Error' }; break }
$ctl = Join-Path $PSScriptRoot 'vphone-ctl.ps1'
function Start-PhoneWindow($s) {
    Start-Process powershell -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass',
        '-File', "`"$ctl`"", '-Attend', '-Control', $s.Control, '-Port', $s.Vsock, '-Qmp', $s.Qmp, '-QemuPid', $s.Pid,
        '-VM', ('"' + $s.VM + '"'), '-DropFile', "`"$($s.DropFile)`"")
}
# A running phone (of Get-RunningPhones) whose window is gone gets a new window. True when that was done.
function Resume-PhoneWindow($s) {
    if (-not [int]$s.Control -or -not [int]$s.Vsock -or $s.NoBar) { return $false }
    $mark = "-QemuPid $($s.Pid) "
    $window = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.Contains('-Attend') -and $_.CommandLine.Contains($mark) }
    if ($window) { return $false }
    Start-PhoneWindow $s
    return $true
}
function Format-RunningPhone($s) {
    "$(if ($s.VM) { $s.VM } else { '(unknown phone)' }): process $($s.Pid), $($s.Smp) guest CPUs, -Port $($s.Vsock) for vphone-ctl.ps1, QMP $($s.Qmp)"
}
if ($ListRunning) {
    $running = @(Get-RunningPhones)
    if ($running.Count) { $running | ForEach-Object { Format-RunningPhone $_ } } else { 'No phone is running.' }
    exit 0
}
if ($Stop -or $StopAll) {
    $global:LASTEXITCODE = 0
    # -VM, the ports or -StopAll say which phones are meant, or there is only one. (-Qmp 0 is no port: it
    # leaves the question whether the phone is paused out.)
    $byVsock = $PSBoundParameters.ContainsKey('Vsock'); $byQmp = $PSBoundParameters.ContainsKey('Qmp')
    $running = @(Get-RunningPhones | Where-Object { $_.VM })
    if ($PSBoundParameters.ContainsKey('VM')) {
        $key = Get-FolderKey $VM
        if (Test-Path -LiteralPath $VM) { $key = Get-FolderKey (Resolve-Path -LiteralPath $VM).ProviderPath }
        $running = @($running | Where-Object { $_.Key -eq $key })
        if (-not $running.Count) { "This phone is not running: $VM"; exit 0 }
    } elseif ($byVsock -or $byQmp) {
        $running = @($running | Where-Object { (-not $byVsock -or $_.Vsock -eq $Vsock) -and (-not $byQmp -or -not $Qmp -or $_.Qmp -eq $Qmp) })
    }
    if ($running.Count -gt 1 -and -not $StopAll) {
        'Several phones are running. Stop one with -Stop -VM "<folder>", or all with -StopAll:'
        $running | ForEach-Object { '  ' + (Format-RunningPhone $_) }
        exit 1
    }
    if ($running.Count) {
        $failed = 0
        foreach ($s in $running) {
            if ($running.Count -gt 1) { "$($s.VM):" }
            $global:LASTEXITCODE = 0
            & $ctl -Port $s.Vsock -Qmp $(if ($byQmp) { $Qmp } else { $s.Qmp }) -QemuPid $s.Pid -Stop
            if ($global:LASTEXITCODE) { $failed = 1 }
        }
        exit $failed
    }
    & $ctl -Port $Vsock -Qmp $Qmp -Stop
    exit $(if ($null -eq $global:LASTEXITCODE) { 0 } else { [int]$global:LASTEXITCODE })
}
$packagedQemu = Join-Path $PSScriptRoot 'bin\qemu-system-aarch64.exe'
if (Test-Path -LiteralPath $packagedQemu -PathType Leaf) {
    if (-not $PSBoundParameters.ContainsKey('Qemu')) { $Qemu = $packagedQemu }
    if (-not $PSBoundParameters.ContainsKey('Dlls')) { $Dlls = Join-Path $PSScriptRoot 'bin' }
    if (-not $PSBoundParameters.ContainsKey('BiosDir')) { $BiosDir = Join-Path $PSScriptRoot 'share' }
    # The installed copy remembers its phones; -VM adds one and starts it. With several phones a
    # shortcut shows the list, and the command line starts the last one used.
    if ($PSBoundParameters.ContainsKey('VM')) {
        $VM = (Resolve-Path -LiteralPath $VM).Path
    } else {
        $usable = @(Get-Phones | Where-Object { Test-PhoneFolder $_ })
        $VM = Get-LastPhone
        if ($VM.Length -gt 3) { $VM = $VM.TrimEnd('\') }
        if ($usable -notcontains $VM) { $VM = if ($usable.Count -eq 1) { $usable[0] } else { '' } }
        if (-not $Gui) {
            if (-not $VM) { throw 'A VM folder is required. Run: vphone.cmd -VM "C:\path\to\your VM folder" (containing Disk.img, nvram.bin, ecid, config.plist and the Apple boot ROMs).' }
        } elseif (-not $usable.Count -and -not $ChooseVM) {
            $VM = Show-FirstStart
            if (-not $VM) { exit 1 }
        } elseif ($ChooseVM -or $usable.Count -gt 1) {
            # A phone that lost its window gets it back first: that is what the user is looking for.
            if (-not $ChooseVM) { foreach ($s in @(Get-RunningPhones)) { if (Resume-PhoneWindow $s) { exit 0 } } }
            $VM = Show-Phones
            if (-not $VM) { exit 0 }
        }
    }
    # Only a folder that holds a phone is remembered: a mistyped -VM must not become the last phone
    # (the next start without -VM would then fail) or stay in the list. It still stops below with
    # the message that says what is missing.
    if (Test-PhoneFolder $VM) {
        [void](New-Item -ItemType Directory -Force -Path (Split-Path $savedFile -Parent))
        Add-Phone $VM
        Set-Content -LiteralPath $savedFile -Value $VM -Encoding UTF8
    }
}
if ($Export) {
    if (Show-PhoneTransfer $null 'Export' $VM $Export) { exit 0 }
    exit 1
}
if ($CopyTo) {
    $CopyTo = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CopyTo)
    if (-not (Show-PhoneTransfer $null 'Copy' (Resolve-Path -LiteralPath $VM).ProviderPath $CopyTo)) { exit 1 }
    if (Test-Path -LiteralPath $packagedQemu -PathType Leaf) { Add-Phone $CopyTo }
    "Copied to $CopyTo"
    exit 0
}
Enter-Start
$others = @(Get-RunningPhones)
if ($others.Count) {
    # Without -VM a development copy has no phone of its own to start: the running one is meant.
    $same = @(if (Test-Path -LiteralPath $VM) {
        $key = Get-FolderKey (Resolve-Path -LiteralPath $VM).ProviderPath
        $others | Where-Object { $_.Key -eq $key }
    } elseif (-not $PSBoundParameters.ContainsKey('VM')) { $others })
    foreach ($s in $same) {
        if (Resume-PhoneWindow $s) {
            Exit-Start
            if (-not $Gui) { 'This phone is already running; its window was gone and has been opened again.' }
            exit 0
        }
    }
    $msg = if ($same.Count) {
        "This phone is already running. Stop it with Phone > Shut down in its window, or: vphone.cmd -Stop -VM `"$($same[0].VM)`""
    } elseif (@($others | Where-Object { -not $_.VM }).Count) {
        'An emulator is running, and which phone it runs could not be read (was it started as administrator?). Nothing was started: two emulators on one phone destroy its disk. Shut that phone down first.'
    } elseif ((Test-Path -LiteralPath (Join-Path $VM 'Disk.img')) -and (Test-PhoneDiskOpen $VM)) {
        "The disk of this phone is in use by another program, so it was not started: $VM"
    }
    if ($msg) {
        Exit-Start
        if ($Gui) { Show-Note $msg 'Warning' } else { $msg }
        exit 1
    }
}
if ($Phones -le 0) { $Phones = if ($env:VPHONE_PHONES -match '^[1-9]$') { [int]$env:VPHONE_PHONES } elseif (Test-Path -LiteralPath $twoFile) { 2 } else { 1 } }
$ports = Get-PhonePorts $Qmp $Vsock $PSBoundParameters.ContainsKey('Qmp') $PSBoundParameters.ContainsKey('Vsock') $others
$Qmp = $ports.Qmp; $Vsock = $ports.Vsock
$VM = (Resolve-Path -LiteralPath $VM).Path.Replace([char]92, [char]47)
# Start-Process below reads [ and ] in a log file's path as a wildcard and stops with a message that
# does not name the folder. Say what is wrong instead.
if ($VM.IndexOfAny([char[]]'[]') -ge 0) {
    throw "The path of the phone folder has [ or ] in it: $VM. Windows PowerShell cannot write the emulator's log files to such a folder. Move the folder, or rename it so that its path has no [ or ], and start again."
}
$Qemu = (Resolve-Path -LiteralPath $Qemu).Path
foreach ($f in $PhoneFiles) {
    if (-not (Test-Path "$VM/$f")) { throw "VM folder $VM has no $f" }
}
$phoneConfig = Get-PhoneConfig $VM
$ecid = $phoneConfig.Ecid; $rom = $phoneConfig.Rom; $seprom = $phoneConfig.SepRom; $res = $phoneConfig.Res

# The translation-engine switches vphone-linux's run-vphone.sh sets.
$env:VPHONE_TARGET_PAGE_BITS = '14'; $env:VPHONE_TLB_RANGE_PAGES = '1'
$env:VPHONE_XPAGE_LINKS = '1'; $env:VPHONE_RET_PREFETCH = '0'; $env:QEMU_TLB_UNSYNCED = '2'
# Translated blocks go on past forward branches; VPHONE_LONG_TB=0 in the environment turns it off.
if (-not $env:VPHONE_LONG_TB) { $env:VPHONE_LONG_TB = '3' }
$env:VPHONE_XHCI_NONREMOVABLE = '0x1fe'
# The graphics library keeps its record of used pipelines below HOME and prepares them at the next
# start. Windows does not set HOME for a program started from the Start menu.
if (-not $env:HOME) { $env:HOME = $env:USERPROFILE }
$env:REIMS_VGPU_WINDOW = '1'; $env:REIMS_VGPU_WINDOW_TITLE = 'vphone-windows'
# Ask Windows for an unused loopback port. Release it for the window's listener.
$controlListener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
try {
    $controlListener.Start()
    $controlPort = $controlListener.LocalEndpoint.Port
} finally { $controlListener.Stop() }
$env:REIMS_VGPU_WINDOW_CONTROL = "tcp:127.0.0.1:$controlPort"
$dropFile = Join-Path $env:TEMP ("vphone-drop-{0}.txt" -f [guid]::NewGuid())
$env:VPHONE_DROP_FILE = $dropFile
# A crash of the emulator leaves a record in qemu.err.log and a small dump file in the phone folder.
# The next start overwrites the log, so a log with a crash record is kept under another name first.
# The three newest dump files stay.
$env:VPHONE_CRASH_DIR = $VM
try {
    $oldLog = Join-Path $VM 'qemu.err.log'
    if ((Test-Path -LiteralPath $oldLog) -and (Select-String -LiteralPath $oldLog -Pattern 'vphone: crash: exception' -SimpleMatch -Quiet)) {
        Copy-Item -LiteralPath $oldLog -Destination (Join-Path $VM 'qemu.err.crash.log') -Force
        # Offered, not chosen: the crash may have had nothing to do with the graphics.
        if ($Gui -and -not $Safe) {
            Add-Type -AssemblyName System.Windows.Forms
            $answer = [Windows.Forms.MessageBox]::Show("The last start of this phone ended in a crash. Its log is kept as qemu.err.crash.log in the phone folder.`n`nStart it in safe mode this time? Safe mode leaves out the graphics features that drivers have mishandled and is slower. Safe mode lasts for this start only.", 'vphone-windows', 'YesNo', 'Question')
            if ($answer -eq 'Yes') { $Safe = $true }
        }
    }
    Get-ChildItem -LiteralPath $VM -Filter 'crash-*.dmp' -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 3 |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
} catch { }
$env:Path = "$Dlls;$env:Path"

# Disk.img is a sparse file that grows as iOS writes. On a full drive those writes fail, which can
# leave the phone's disk damaged, so a drive with little room left is named before the start.
try {
    $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot((Resolve-Path -LiteralPath $VM).Path))
    $freeGb = [math]::Floor($drive.AvailableFreeSpace / 1GB)
    if ($freeGb -lt 10) {
        $lowNote = "The drive of this phone ($($drive.Name.TrimEnd('\'))) has $freeGb GB free. The phone's disk grows as iOS writes, and if the drive fills up, the phone's disk can be damaged. Free some space on that drive."
        if ($Gui) { Show-Note $lowNote 'Warning' } else { "Warning: $lowNote" }
    }
} catch { }

# The OpenGL ES mipmap fix (vphone-glfix.ps1) is made here, once, while the phone is off: in a new
# phone, in an older phone at its first start with this version, and again after
# Phone > Fix OpenGL ES mipmaps...
if (Test-VphoneGLMipmapsWanted $VM) {
    $fixNote = $null
    if ($Gui) {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $fixForm = New-Object Windows.Forms.Form
        $fixForm.Text = 'vphone-windows'; $fixForm.StartPosition = 'CenterScreen'; $fixForm.FormBorderStyle = 'FixedDialog'
        $fixForm.ControlBox = $false; $fixForm.Font = New-Object Drawing.Font('Segoe UI', 10); $fixForm.AutoScaleMode = 'Dpi'
        $fixForm.ClientSize = New-Object Drawing.Size(460, 90)
        $fixLabel = New-Object Windows.Forms.Label; $fixLabel.Dock = 'Fill'; $fixLabel.Padding = New-Object Windows.Forms.Padding(14)
        $fixLabel.Text = 'Making the OpenGL ES mipmap fix in this phone (once; about a minute)...'
        # The first window a process started hidden shows takes that hidden state (see the phone list).
        $fixForm.Controls.Add($fixLabel); $fixForm.Show(); $fixForm.Hide(); $fixForm.Show(); [Windows.Forms.Application]::DoEvents()
        $fixShown = -1
        try {
            $fixNote = Repair-VphoneGLMipmaps $VM -Progress {
                param($x)
                $pct = [int][math]::Floor(100 * $x)
                if ($pct -ne $fixShown) { $script:fixShown = $pct; $fixLabel.Text = "Making the OpenGL ES mipmap fix in this phone (once): $pct%"; [Windows.Forms.Application]::DoEvents() }
            }
        } finally { $fixForm.Close(); $fixForm.Dispose() }
        if ($fixNote -match 'not made') { Show-Note $fixNote 'Warning' }
    } else {
        "Making the OpenGL ES mipmap fix in this phone (once; about a minute)..."
        $fixNote = Repair-VphoneGLMipmaps $VM
        $fixNote
    }
}

# AMD graphics: with the pixel interlock the driver hangs on the first passes that use it and the
# device is lost (issue 12; an RX 9070 XT reached the Home Screen for the first time with it off,
# 2026-12-10). So it is off on a PC whose graphics cards are AMD's, unless VPHONE_PIXEL_INTERLOCK is
# set. A PC that also has an NVIDIA card draws with that one and keeps the interlock.
if (-not $env:VPHONE_PIXEL_INTERLOCK) {
    try {
        Initialize-VPhoneCores
        $cards = @([VPhoneCores2]::VideoControllers())
        if (-not $cards.Count) { $cards = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { [string]$_.Name }) }
        if (($cards -match 'AMD|Radeon') -and -not ($cards -match 'NVIDIA')) { $env:VPHONE_PIXEL_INTERLOCK = '0' }
    } catch { }
}

# Safe mode: every graphics feature that a driver has been seen to mishandle is left out (the list of
# docs/command-line.md, "Graphics features"), the pixel interlock is off, and the graphics card works
# on copies of the phone's memory. It replaces those three variables for this start.
if ($Safe) {
    $env:VPHONE_VK_WITHHOLD = 'DynamicRenderingLocalRead,ShaderMaximalReconvergence,ShaderQuadControl,KhrShaderMaximalReconvergence,KhrShaderQuadControl,AttachmentFeedbackLoopLayout,GraphicsPipelineLibrary'
    $env:VPHONE_PIXEL_INTERLOCK = '0'
    $env:VPHONE_HOST_MEMORY = 'copy'
    $env:REIMS_VGPU_WINDOW_TITLE = 'vphone-windows (safe mode)'
}

# The performance-core threads of a hybrid CPU as an affinity mask, 0 where pinning does not
# apply: -AllCores, a non-hybrid CPU, several processor groups, or any detection failure.
$perfMask = [long]0; $physical = 0
if (-not $AllCores) {
    # Optional optimization: unsupported topology or any failure leaves affinity alone.
    try {
        Initialize-VPhoneCores
        $perfMask = [VPhoneCores2]::Performance(); $physical = [VPhoneCores2]::Cores
    } catch { }
}
# With other phones, or with -Phones, the cores are divided first (Get-PhoneCores); what follows then
# finds the number of guest CPUs already set, as if it had been asked for.
$fixedSmp = $PSBoundParameters.ContainsKey('Smp'); $coreKind = 0
if ($others.Count -or $Phones -gt 1) {
    $kinds = @()
    try { Initialize-VPhoneCores; $kinds = @([VPhoneCores2]::Kinds() | ForEach-Object { [pscustomobject]@{ Mask = [long]$_[0]; Cores = [int]$_[1]; Threads = [int]$_[2] } }) } catch { }
    $busy = $others
    if ($AllCores -and $kinds.Count) {
        $kinds = @([pscustomobject]@{ Mask = [long]0; Cores = [int]($kinds | Measure-Object Cores -Sum).Sum; Threads = [int]($kinds | Measure-Object Threads -Sum).Sum })
        $busy = @($others | ForEach-Object { [pscustomobject]@{ Kind = 0; Smp = $_.Smp } })
    }
    $share = Get-PhoneCores $kinds $busy $(if ($fixedSmp) { $Smp } else { 0 }) $Phones
    $Smp = $share.Smp; $fixedSmp = $true; $coreKind = $share.Kind
    if ($share.Shared) {
        $perfMask = [long]0; $env:VPHONE_CPUS = 'all'
        $sharedNote = "The phones that run have taken this PC's cores, so this one shares them: expect all of them to be slow, and this one to take long to start. Better: shut them down and start each with -Phones $($others.Count + 1)."
        if (-not $Gui) { "Warning: $sharedNote" } elseif (-not (Confirm-SlowPhone)) { Exit-Start; exit 1 }
    } elseif ($coreKind -gt 0) {
        # QEMU's own placement knows only the fastest cores; the affinity mask below does it here.
        $perfMask = $kinds[$coreKind].Mask; $env:VPHONE_CPUS = 'all'
        if (-not $Gui) { "Warning: the phones that run have taken the fast cores, so this one runs on the slower ones and is much slower. Better: shut them down and start each with -Phones $($others.Count + 1)." }
        elseif (-not (Confirm-SlowPhone)) { Exit-Start; exit 1 }
    } elseif ($env:VPHONE_CPUS -eq 'all' -and -not $AllCores -and $perfMask) {
        # Left behind by the window of a phone on slower cores that this start came from.
        $env:VPHONE_CPUS = $null
    }
}
# More guest CPUs than host threads stall the start: iOS spins on locks whose holders are not
# running (issue 3; with eight guest CPUs held to four host threads the phone was not up after
# 20 minutes, and answered 19 seconds after the limit was lifted).
# Without an explicit -Smp the default is the number of threads QEMU may use when that is lower
# than eight, and never fewer than two. An explicit -Smp is used as given.
$threads = [Environment]::ProcessorCount
if ($perfMask) {
    $threads = 0
    for ($bit = 0; $bit -lt 64; $bit++) { if (($perfMask -shr $bit) -band 1) { $threads++ } }
}
if (-not $fixedSmp -and $threads -lt $Smp) { $Smp = [Math]::Max(2, $threads) }
# The same holds for two guest CPUs on the two threads of one core. On six performance cores (twelve
# threads) eight guest CPUs did not reach the Home Screen in 15 minutes, with iOS waiting seconds for
# single disk writes; six did in 73 s (2026-12-10, the test machine held to six cores; a user's
# i9-13900H showed the same log). So no more guest CPUs than physical cores either. VPHONE_SMP_CORES=0
# turns this off.
if (-not $fixedSmp -and $physical -gt 0 -and $physical -lt $Smp -and $env:VPHONE_SMP_CORES -ne '0') { $Smp = [Math]::Max(2, $physical) }
# QEMU pins itself to the performance cores as well (os-win32.c); -AllCores must turn that off too.
if ($AllCores) { $env:VPHONE_CPUS = 'all' }
# With few performance cores the guest's CPUs fill them. QEMU then keeps only those threads and its
# main thread there, and lets graphics and disk threads use the efficiency cores (pull request 7).
# VPHONE_CPUS=tiered in the environment asks for this on any hybrid CPU.
elseif ($perfMask -and $coreKind -eq 0 -and ($threads -lt $Smp + 2 -or $env:VPHONE_CPUS -eq 'tiered')) {
    $env:VPHONE_CPUS = 'tiered'; $perfMask = [long]0
}

# VPHONE_DISK_CACHE=unsafe: QEMU does not wait for the PC's drive when iOS asks for its writes to be
# made durable. For a slow drive (docs/command-line.md); a power cut or a crash of Windows can then
# damage the phone.
$diskCache = if ($env:VPHONE_DISK_CACHE -eq 'unsafe') { ',cache=unsafe' } else { '' }
# QEMU key/value options escape literal commas by doubling them.
$vmQemu = $VM.Replace(',', ',,')
$machine = "vresearch101,ecid=$ecid,sep-rom=$vmQemu/$seprom," +
           "gfx-device=apple-gfx-mmio,memory-backend=ram0,gfx-modes=$res@60"
# Translated-code buffer, MiB: by the PC's memory, since the buffer is memory the emulator takes
# on top of the phone's. When it is full every translation is dropped and made again
# (docs/benchmarks.md). VPHONE_TB_SIZE sets it (1024 to 16384).
$tbSize = 2048
if ($env:VPHONE_TB_SIZE -match '^[0-9]+$') {
    $tbSize = [Math]::Min(16384, [Math]::Max(1024, [int]$env:VPHONE_TB_SIZE))
} else {
    try {
        $memBytes = [uint64]0
        if (-not ('VPhoneCores2' -as [type]) -and (Get-Command Initialize-VPhoneCores -ErrorAction SilentlyContinue)) { Initialize-VPhoneCores }
        if ('VPhoneCores2' -as [type]) { $memBytes = [VPhoneCores2]::TotalMemory() }
        $hostGb = if ($memBytes -gt 0) { $memBytes / 1GB } else { (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory / 1GB }
        # Phones that share the PC share its memory: each counts with its part of it.
        $hostGb = $hostGb / [Math]::Max($Phones, $others.Count + 1)
        if ($hostGb -ge 60) { $tbSize = 8192 } elseif ($hostGb -ge 30) { $tbSize = 6144 } elseif ($hostGb -ge 22) { $tbSize = 4096 }
    } catch { }
}
# A phone too many for the PC's memory makes Windows swap, and then every one of them crawls.
if ($others.Count -and $Mem -match '^(\d+)([GgMm]?)$') {
    $needGb = [double]$Matches[1] / $(if ($Matches[2] -eq 'G') { 1 } else { 1024 }) + 2
    $haveGb = $null
    try { Initialize-VPhoneCores; $haveGb = [VPhoneCores2]::FreeMemory() / 1GB - (Get-MemoryToCome $others $needGb) } catch { }
    if ($null -ne $haveGb -and $haveGb -lt $needGb) {
        $memNote = 'This PC has {0:N0} GB of memory left for it, and one more phone takes about {1:N0} GB. Windows would have to swap, and every phone would become very slow.' -f [Math]::Max(0, $haveGb), $needGb
        if ($Gui) {
            Add-Type -AssemblyName System.Windows.Forms
            if ([Windows.Forms.MessageBox]::Show("$memNote`n`nStart it anyway?", 'vphone-windows', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { Exit-Start; exit 1 }
        } else { "Warning: $memNote" }
    }
}
# With several phones the window says which one it is and opens beside the others.
$env:VPHONE_WINDOW_NAME = if ($others.Count -or $Phones -gt 1) { Split-Path $VM -Leaf } else { $null }
$env:VPHONE_WINDOW_SLOT = if ($others.Count) { [string]$others.Count } else { $null }
$a = @(
    '-M', $machine, '-accel', "tcg,tb-size=$tbSize",
    '-smp', "$Smp,maxcpus=$($Smp + 1)", '-m', $Mem, '-bios', "$VM/$rom",
    '-drive', "file=$vmQemu/nvram.bin,if=pflash,format=raw,offset=16384,file.locking=off",
    '-drive', "file=$vmQemu/Disk.img,if=pflash,format=raw,file.locking=off",
    '-drive', "file=$vmQemu/Disk.img,if=none,id=root-pci,format=raw,file.locking=off$diskCache",
    '-drive', "file=$vmQemu/nvram.bin,if=none,id=aux-pci,format=raw,offset=16384,file.locking=off",
    '-object', "memory-backend-ram,id=ram0,size=$Mem,share=on",
    '-global', "apple-gfx-mmio.resolution=$res",
    '-serial', "file:$VM/serial.log", '-monitor', 'none', '-display', 'none',
    '-qmp', "tcp:127.0.0.1:$Qmp,server=on,wait=off"
)
if (Test-Path "$VM/SEPStorage") {
    $a += @('-drive', "file=$vmQemu/SEPStorage,if=none,id=sep-storage,format=raw,file.locking=off")
}
if (Test-Path -LiteralPath $BiosDir) { $a += @('-L', (Resolve-Path -LiteralPath $BiosDir).Path.Replace([char]92, [char]47)) }
if ($Vsock -gt 0) { $a += @("-device", "virtio-vsock-user-pci,guest-cid=3,host-port=$Vsock") }
$a += $Extra
$style = if ($Console) { 'Normal' } else { 'Hidden' }
# Start-Process joins ArgumentList with spaces. Quote each argument using the
# Windows CRT rules so VM/firmware paths (and -Extra values) survive that join.
$quotedArgs = foreach ($arg in $a) {
    '"' + ([regex]::Replace([regex]::Replace([string]$arg, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
}
$p = Start-Process -FilePath $Qemu -ArgumentList $quotedArgs -WindowStyle $style -PassThru `
    -RedirectStandardError "$VM/qemu.err.log" -RedirectStandardOutput "$VM/qemu.out.log"
if ($perfMask) {
    # Optional optimization: a failure leaves affinity alone.
    try { $p.ProcessorAffinity = [IntPtr]$perfMask } catch { }
}
$running = @{ Pid = $p.Id; Control = $controlPort; Vsock = $Vsock; Qmp = $Qmp; VM = $VM; DropFile = $dropFile; NoBar = [bool]$NoBar; Smp = $Smp; Kind = $coreKind }
try { Save-RunningPhone $p $running } catch { }
Exit-Start
if ($Vsock -gt 0 -and -not $NoBar) {
    # Waits for iOS, sets its clock, unlocks it and shows the Home/Lock/Volume bar.
    Start-PhoneWindow $running
}
if (-not $Gui) {
    "vphone-windows started (pid $($p.Id)); the iPhone window appears in about a minute."
    if ($others.Count) { "Stop it with: vphone.cmd -Stop -VM `"$VM`"" } else { 'Stop it with: vphone.cmd -Stop' }
}
