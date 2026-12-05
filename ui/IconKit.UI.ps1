#Requires -Version 5.1
# IconKit v0.2 Windows UI. Every write goes through cli/iconkit.ps1.
param(
    [switch]$SelfTest,
    [switch]$InteractiveFixture,
    [string]$TestRoot,
    [string]$Report
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:Root = Split-Path -Parent $PSScriptRoot
$script:Cli = Join-Path $script:Root 'cli\iconkit.ps1'
$script:ThemesDir = Join-Path $script:Root 'resources\themes'
$script:StateRoot = Join-Path $env:LOCALAPPDATA 'IconKit\state'
$script:PreviewDir = Join-Path ([IO.Path]::GetTempPath()) ('IconKit-UI-Preview-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $script:PreviewDir -Force
$script:CustomColor = '#CDD6F4'
$script:Themes = [ordered]@{
    gray  = [pscustomobject]@{ Key = 'gray'; Id = 'ui-light-gray'; Name = '浅灰单色线条（默认）'; Color = '#D1D5DB'; Icon = (Join-Path $script:ThemesDir 'ui-light-gray\icons\folder.svg') }
    mocha = [pscustomobject]@{ Key = 'mocha'; Id = 'ui-mocha-mono'; Name = 'Mocha 单色'; Color = '#CBA6F7'; Icon = (Join-Path $script:ThemesDir 'ui-mocha-mono\icons\folder.svg') }
}
$script:ThemeKey = 'gray'
$script:Targets = New-Object 'System.Collections.Generic.List[object]'
$script:Selected = $null
$script:LastApplied = @()
$script:ShellCache = @{}
$script:Suppress = $false
$script:Rows = @{}
$script:Window = $null
. (Join-Path $PSScriptRoot 'Compact.Presentation.ps1')
if (-not $SelfTest -and -not $InteractiveFixture) { Read-UIOptions }

# ---------------------------------------------------------------- shell icons
if (-not ('IconKitShellIcon' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class IconKitShellIcon
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SHFILEINFO
    {
        public IntPtr hIcon;
        public int iIcon;
        public uint dwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName;
    }

    [ComImport, Guid("46EB5926-582E-4017-9FDF-E8998DAA0950"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IImageList
    {
        [PreserveSig] int Add(IntPtr hbmImage, IntPtr hbmMask, ref int pi);
        [PreserveSig] int ReplaceIcon(int i, IntPtr hicon, ref int pi);
        [PreserveSig] int SetOverlayImage(int iImage, int iOverlay);
        [PreserveSig] int Replace(int i, IntPtr hbmImage, IntPtr hbmMask);
        [PreserveSig] int AddMasked(IntPtr hbmImage, int crMask, ref int pi);
        [PreserveSig] int Draw(IntPtr pimldp);
        [PreserveSig] int Remove(int i);
        [PreserveSig] int GetIcon(int i, int flags, out IntPtr picon);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SHGetFileInfo(string pszPath, uint dwFileAttributes, ref SHFILEINFO psfi, uint cbFileInfo, uint uFlags);

    [DllImport("shell32.dll", EntryPoint = "#727")]
    private static extern int SHGetImageList(int iImageList, ref Guid riid, out IImageList ppv);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern void SHChangeNotify(int eventId, uint flags, string item1, IntPtr item2);

    [DllImport("user32.dll")]
    public static extern bool DestroyIcon(IntPtr hIcon);

    private static readonly Guid IID_IImageList = new Guid("46EB5926-582E-4017-9FDF-E8998DAA0950");

    public static IntPtr Get(string path, int size)
    {
        int list = 4;
        if (size <= 16) list = 1;
        else if (size <= 32) list = 0;
        else if (size <= 48) list = 2;
        IntPtr icon = GetFromImageList(path, list);
        if (icon != IntPtr.Zero) return icon;
        SHFILEINFO fi = new SHFILEINFO();
        uint flags = 0x00000100; // SHGFI_ICON
        if (size <= 16) flags |= 0x00000001; // SHGFI_SMALLICON
        SHGetFileInfo(path, 0, ref fi, (uint)Marshal.SizeOf(fi), flags);
        return fi.hIcon;
    }

    private static IntPtr GetFromImageList(string path, int list)
    {
        SHFILEINFO fi = new SHFILEINFO();
        IntPtr ok = SHGetFileInfo(path, 0, ref fi, (uint)Marshal.SizeOf(fi), 0x00004000); // SHGFI_SYSICONINDEX
        if (ok == IntPtr.Zero) return IntPtr.Zero;
        IImageList images;
        Guid iid = IID_IImageList;
        if (SHGetImageList(list, ref iid, out images) != 0 || images == null) return IntPtr.Zero;
        IntPtr icon;
        try
        {
            if (images.GetIcon(fi.iIcon, 0x00000001, out icon) != 0) return IntPtr.Zero;
            return icon;
        }
        finally
        {
            Marshal.ReleaseComObject(images);
        }
    }

    public static void Notify(string path)
    {
        if (!string.IsNullOrEmpty(path)) SHChangeNotify(0x00001000, 0x0005, path, IntPtr.Zero);
    }
}
'@
}

if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne [System.Threading.ApartmentState]::STA -and
    $env:ICONKIT_UI_STA_RELAUNCH -ne '1') {
    $exe = (Get-Process -Id $PID).Path
    $env:ICONKIT_UI_STA_RELAUNCH = '1'
    $argv = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($InteractiveFixture) { $argv += '-InteractiveFixture' }
    if ($SelfTest) {
        $argv += '-SelfTest'
        if ($TestRoot) { $argv += @('-TestRoot', $TestRoot) }
        if ($Report) { $argv += @('-Report', $Report) }
    }
    & $exe @argv
    exit $LASTEXITCODE
}

# ---------------------------------------------------------------- CLI
function Invoke-CliJson {
    param([string[]]$Arguments)
    $argLine = ($Arguments | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = "-NoProfile -STA -ExecutionPolicy Bypass -File `"$script:Cli`" $argLine"
    $psi.WorkingDirectory = $script:Root
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $stdout = $p.StandardOutput.ReadToEnd()
        $stderr = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        $json = $null
        if ($stdout.Trim()) {
            try { $json = $stdout.Trim() | ConvertFrom-Json } catch { }
        }
        return [pscustomobject]@{ Code = $p.ExitCode; Stdout = $stdout; Stderr = $stderr; Json = $json }
    }
    finally { $p.Dispose() }
}

function Write-Log {
    param([string]$Text)
    if ($script:Window -and $script:Window.FindName('LogBox')) {
        $box = $script:Window.FindName('LogBox')
        $box.AppendText(('[{0}] {1}{2}' -f (Get-Date).ToString('HH:mm:ss'), $Text, "`r`n"))
        $box.ScrollToEnd()
    }
    else { Write-Output $Text }
}

function Get-Sha256Hex {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

# ---------------------------------------------------------------- files and status
function Read-IniText {
    param([string]$Folder)
    $path = Join-Path $Folder 'desktop.ini'
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return [Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }
    try { return [Text.UTF8Encoding]::new($false, $true).GetString($bytes) }
    catch { return [Text.Encoding]::Default.GetString($bytes) }
}

function Get-IniIcon {
    param([string]$Text)
    $section = ''
    foreach ($line in ($Text -split "`r?`n")) {
        $trim = $line.Trim()
        if ($trim -match '^\[(.+)\]$') { $section = $matches[1].Trim(); continue }
        if ($section -ieq '.ShellClassInfo' -and $trim -match '^(IconResource|IconFile)\s*=\s*(.+)$') { return $matches[2].Trim() }
    }
    return $null
}

function Get-FolderStatus {
    param([string]$Path)
    $marker = $null
    $markerPath = Join-Path $Path '.iconkit.json'
    if (Test-Path -LiteralPath $markerPath) {
        try { $marker = Get-Content -LiteralPath $markerPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    }
    $icon = Get-IniIcon (Read-IniText $Path)
    $kind = 'none'
    if ($marker -and $marker.custom -eq $true) { $kind = 'custom' }
    elseif ($icon -and -not $marker) { $kind = 'foreign' }
    elseif ($marker) { $kind = 'iconkit' }
    $label = switch ($kind) {
        'custom' { L 'StatusCustom' }
        'foreign' { L 'StatusForeign' }
        'iconkit' { L 'StatusManaged' }
        default { L 'StatusNone' }
    }
    return [pscustomobject]@{ Kind = $kind; Label = $label; Marker = $marker; Icon = $icon }
}

function Get-BeforeIcon {
    param([string]$Path, [int]$Size)
    $stamp = 0
    try { $stamp = (Get-Item -LiteralPath $Path -Force).LastWriteTimeUtc.Ticks } catch { }
    $key = "$Path|$Size|$stamp"
    if ($script:ShellCache.ContainsKey($key)) { return $script:ShellCache[$key] }
    $h = [IconKitShellIcon]::Get($Path, $Size)
    if ($h -eq [IntPtr]::Zero) { return $null }
    try {
        $source = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
            $h,
            [System.Windows.Int32Rect]::Empty,
            [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
        $source.Freeze()
        $script:ShellCache[$key] = $source
        return $source
    }
    finally { [IconKitShellIcon]::DestroyIcon($h) | Out-Null }
}

function Get-IcoFrame {
    param([string]$Path, [int]$Size)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create($stream, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $frames = @($decoder.Frames)
        $best = $null
        foreach ($frame in $frames) {
            if ($frame.PixelWidth -eq $Size -and $frame.PixelHeight -eq $Size) { $best = $frame; break }
        }
        if ($null -eq $best) {
            $best = $frames | Sort-Object @{ Expression = { [Math]::Abs($_.PixelWidth - $Size) } } | Select-Object -First 1
        }
        if ($null -eq $best) { throw "ICO 没有可用的帧：$Path" }
        $best.Freeze()
        return $best
    }
    finally { $stream.Dispose() }
}

function Get-AfterIcon {
    param([string]$Source, [string]$Color, [int]$Size)
    if (-not (Test-Path -LiteralPath $Source)) { throw "图标文件不存在：$Source" }
    $ext = [IO.Path]::GetExtension($Source).ToLowerInvariant()
    if ($ext -eq '.ico') { return Get-IcoFrame -Path $Source -Size $Size }
    $hash = Get-Sha256Hex -Path $Source
    $key = "$hash-$($Color.TrimStart('#').ToLowerInvariant())-$Size"
    $out = Join-Path $script:PreviewDir "$key.ico"
    if (-not (Test-Path -LiteralPath $out)) {
        $r = Invoke-CliJson @('convert', $Source, '--out', $out, '--sizes', '16,24,32,48,256', '--color', $Color, '--json')
        if ($r.Code -ne 0) { throw (($r.Stderr + "`n" + $r.Stdout).Trim()) }
    }
    return Get-IcoFrame -Path $out -Size $Size
}

# ---------------------------------------------------------------- UI model
function Normalize-PathKey {
    param([string]$Path)
    return [IO.Path]::GetFullPath($Path).TrimEnd('\').ToLowerInvariant()
}

function Add-Target {
    param([string]$Path, [string]$Label = $null)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $key = Normalize-PathKey $full
    foreach ($t in $script:Targets) { if ((Normalize-PathKey $t.Path) -eq $key) { return $null } }
    $status = Get-FolderStatus $full
    $t = [pscustomobject]@{
        Path = $full
        Name = $(if ($Label) { $Label } else { Split-Path -Leaf $full })
        IsRoot = [bool]$Label
        Checked = $false
        CustomPath = $null
        AllowOverwrite = $false
        Kind = $status.Kind
        StatusLabel = $status.Label
        LastResult = ''
    }
    $script:Targets.Add($t)
    return $t
}

function Load-Root {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if (-not (Test-Path -LiteralPath $full)) { throw (L 'MissingFolder' $full) }
    if (-not (Get-Item -LiteralPath $full -Force).PSIsContainer) { throw (L 'NotFolder' $full) }
    $script:Targets.Clear()
    $script:Selected = $null
    $script:LastApplied = @()
    $script:Window.FindName('RootPath').Text = $full
    $null = Add-Target -Path $full -Label ('[根目录] ' + (Split-Path -Leaf $full))
    foreach ($child in (Get-ChildItem -LiteralPath $full -Directory -Force -ErrorAction Stop | Sort-Object Name)) {
        if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $null = Add-Target -Path $child.FullName
    }
    $script:Rows = @{}
    Refresh-TargetRows
    Update-Counts
    if ($script:Targets.Count) { Select-Target $script:Targets[0] } else { Clear-SelectionDisplay }
}

function Refresh-TargetRows {
    $panel = $script:Window.FindName('TargetRows')
    $panel.Children.Clear()
    $script:Window.FindName('EmptyTargets').Visibility = $(if ($script:Targets.Count) { 'Collapsed' } else { 'Visible' })
    $script:Rows = @{}
    foreach ($t in $script:Targets) {
        $statusInfo = Get-FolderStatus $t.Path
        if ($t.IsRoot) { $t.Name = L 'Root' (Split-Path -Leaf $t.Path) }
        $t.Kind = $statusInfo.Kind
        $t.StatusLabel = $statusInfo.Label
        $border = New-Object System.Windows.Controls.Border
        $border.Padding = [System.Windows.Thickness]::new(7,5,7,5)
        $border.MinHeight = 42
        $border.Cursor = [System.Windows.Input.Cursors]::Hand
        $border.Focusable = $true
        [System.Windows.Automation.AutomationProperties]::SetName($border, (L 'SelectRow' $t.Name))
        $border.Margin = [System.Windows.Thickness]::new(0, 1, 0, 1)
        $border.CornerRadius = [System.Windows.CornerRadius]::new(4)
        $border.Tag = $t
        $grid = New-Object System.Windows.Controls.Grid
        $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::new(24)
        $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(22)
        $c2 = New-Object System.Windows.Controls.ColumnDefinition
        $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = [System.Windows.GridLength]::new(90)
        $grid.ColumnDefinitions.Add($c0); $grid.ColumnDefinitions.Add($c1); $grid.ColumnDefinitions.Add($c2); $grid.ColumnDefinitions.Add($c3)
        $check = New-Object System.Windows.Controls.CheckBox
        $check.Tag = $t
        [System.Windows.Automation.AutomationProperties]::SetName($check, (L 'CheckRow' $t.Name))
        $check.VerticalAlignment = 'Center'
        $check.Margin = [System.Windows.Thickness]::new(0, 0, 4, 0)
        if ($t.Checked) { $check.IsChecked = $true }
        $check.Add_Click({
            $item = $this.Tag
            $item.Checked = [bool]$this.IsChecked
            Select-Target $item
            Update-Counts
        })
        [System.Windows.Controls.Grid]::SetColumn($check, 0)
        $grid.Children.Add($check) | Out-Null
        $img = New-Object System.Windows.Controls.Image
        $img.Width = 16; $img.Height = 16
        $img.Margin = [System.Windows.Thickness]::new(0, 0, 5, 0)
        try { $img.Source = Get-BeforeIcon -Path $t.Path -Size 16 } catch { }
        [System.Windows.Controls.Grid]::SetColumn($img, 1)
        $grid.Children.Add($img) | Out-Null
        $text = New-Object System.Windows.Controls.StackPanel
        $name = New-Object System.Windows.Controls.TextBlock
        $name.Text = $t.Name
        $name.FontWeight = 'SemiBold'
        $name.TextTrimming = 'CharacterEllipsis'
        $pathText = New-Object System.Windows.Controls.TextBlock
        $pathText.Text = $t.Path
        $pathText.FontSize = 10
        $pathText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
        $pathText.TextTrimming = 'CharacterEllipsis'
        $text.Children.Add($name) | Out-Null
        $text.Children.Add($pathText) | Out-Null
        [System.Windows.Controls.Grid]::SetColumn($text, 2)
        $grid.Children.Add($text) | Out-Null
        $status = New-Object System.Windows.Controls.TextBlock
        $status.Text = $t.StatusLabel
        $status.FontSize = 10
        $status.VerticalAlignment = 'Center'
        $status.TextAlignment = 'Right'
        $status.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
        [System.Windows.Controls.Grid]::SetColumn($status, 3)
        $grid.Children.Add($status) | Out-Null
        $border.Child = $grid
        $border.Add_MouseLeftButtonDown({
            param($sender, $eventArgs)
            Select-Target $sender.Tag
        })
        $border.Add_KeyDown({
            param($sender, $eventArgs)
            if ($eventArgs.OriginalSource -eq $sender -and $eventArgs.Key -in @('Enter', 'Space')) {
                $eventArgs.Handled = $true
                Select-Target $sender.Tag
            }
        })
        $script:Rows[(Normalize-PathKey $t.Path)] = $border
        $panel.Children.Add($border) | Out-Null
    }
    if ($script:Selected) { Update-SelectedHighlight }
}

function Update-SelectedHighlight {
    foreach ($key in $script:Rows.Keys) {
        $border = $script:Rows[$key]
        if ($script:Selected -and $key -eq (Normalize-PathKey $script:Selected.Path)) {
            $border.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'Selected')
            $border.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'Focus')
            $border.BorderThickness = [System.Windows.Thickness]::new(1)
        }
        else {
            $border.Background = [System.Windows.Media.Brushes]::Transparent
            $border.BorderBrush = [System.Windows.Media.Brushes]::Transparent
            $border.BorderThickness = [System.Windows.Thickness]::new(1)
        }
    }
}

function Update-Counts {
    $checked = @($script:Targets | Where-Object { $_.Checked }).Count
    $script:Window.FindName('CountText').Text = L 'Count' $checked
    $script:Window.FindName('ApplyButton').IsEnabled = ($checked -gt 0)
    $script:Window.FindName('UndoButton').IsEnabled = ($script:LastApplied.Count -gt 0)
}

function Select-Target {
    param($Target)
    if ($null -eq $Target) { return }
    $script:Selected = $Target
    $script:Window.FindName('EditPanel').IsEnabled = $true
    $script:Window.FindName('SelectedTitle').Text = $Target.Name
    $script:Window.FindName('SelectedPath').Text = $Target.Path
    $script:Suppress = $true
    $script:Window.FindName('CustomPathBox').Text = $(if ($Target.CustomPath) { $Target.CustomPath } else { '' })
    $script:Window.FindName('ModeTheme').IsChecked = (-not [bool]$Target.CustomPath)
    $script:Window.FindName('ModeCustom').IsChecked = [bool]$Target.CustomPath
    $script:Window.FindName('OverwriteCheck').IsChecked = [bool]$Target.AllowOverwrite
    $script:Window.FindName('OverwriteCheck').IsEnabled = ($Target.Kind -in @('custom', 'foreign'))
    $script:Suppress = $false
    Update-Preview
    Update-SelectedHighlight
}

function Update-Preview {
    if ($null -eq $script:Selected) { return }
    $size = 16
    $sizeBox = $script:Window.FindName('SizeBox')
    if ($sizeBox.SelectedItem) { $size = [int]$sizeBox.SelectedItem }
    $beforeBox = $script:Window.FindName('BeforeImage')
    $afterBox = $script:Window.FindName('AfterImage')
    $beforeBox.Width = $size; $beforeBox.Height = $size
    $afterBox.Width = $size; $afterBox.Height = $size
    $script:Window.FindName('SelectedTitle').Text = $script:Selected.Name
    $script:Window.FindName('BeforeLabel').Text = L 'Current' $size
    $script:Window.FindName('AfterLabel').Text = L 'Preview' $size
    $status = Get-FolderStatus $script:Selected.Path
    $script:Selected.Kind = $status.Kind
    $script:Selected.StatusLabel = $status.Label
    try { $beforeBox.Source = Get-BeforeIcon -Path $script:Selected.Path -Size $size } catch { $beforeBox.Source = $null }
    $afterBox.Source = $null
    $script:Window.FindName('PreviewHint').Text = ''

    if (($status.Kind -in @('custom', 'foreign')) -and -not $script:Selected.AllowOverwrite) {
        $afterBox.Source = $beforeBox.Source
        $script:Window.FindName('AfterLabel').Text = L 'Keep'
        $script:Window.FindName('PreviewHint').Text = (L 'KeepHint')
        return
    }
    try {
        if ($script:Selected.CustomPath) {
            $afterBox.Source = Get-AfterIcon -Source $script:Selected.CustomPath -Color $script:CustomColor -Size $size
        }
        else {
            $theme = $script:Themes[$script:ThemeKey]
            $afterBox.Source = Get-AfterIcon -Source $theme.Icon -Color $theme.Color -Size $size
        }
        $script:Window.FindName('PreviewHint').Text = ''
    }
    catch {
        $script:Window.FindName('PreviewHint').Text = (L 'PreviewError' $_.Exception.Message)
        $script:Window.FindName('AfterLabel').Text = (L 'PreviewFailed')
    }
}

# ---------------------------------------------------------------- actions
function Apply-Checked {
    param([switch]$NoConfirm)
    $targets = @($script:Targets | Where-Object { $_.Checked })
    if ($targets.Count -eq 0) { Write-Log (L 'NoSelection'); return $false }
    if (-not $NoConfirm) {
        $answer = [System.Windows.MessageBox]::Show(
            (L 'ApplyPrompt' $targets.Count),
            (L 'ApplyTitle'), 'YesNo', 'Question')
        if ($answer -ne 'Yes') { Write-Log (L 'Cancelled'); return $false }
    }
    $applied = New-Object 'System.Collections.Generic.List[string]'
    foreach ($t in $targets) {
        $status = Get-FolderStatus $t.Path
        $t.Kind = $status.Kind
        $t.StatusLabel = $status.Label
        if (($status.Kind -in @('custom', 'foreign')) -and -not $t.AllowOverwrite) {
            $t.StatusLabel = '跳过（自定义）'
            Write-Log (L 'Skipped' $t.Path)
            continue
        }
        if ($t.CustomPath) {
            $source = $t.CustomPath
            $color = $script:CustomColor
            $custom = $true
        }
        else {
            $theme = $script:Themes[$script:ThemeKey]
            $source = $theme.Icon
            $color = $theme.Color
            $custom = $false
        }
        if (-not (Test-Path -LiteralPath $source)) {
            $t.StatusLabel = '失败：图标不存在'
            Write-Log (L 'MissingIcon' $t.Path $source)
            continue
        }
        $argsList = @('set', $t.Path, '--icon', $source, '--color', $color, '--state', $script:StateRoot, '--json')
        if ($custom) { $argsList += '--custom' }
        if ($t.AllowOverwrite) { $argsList += '--force' }
        if ($script:Window.FindName('AllowUnsafe').IsChecked -eq $true) { $argsList += '--unsafe-user-path' }
        $r = Invoke-CliJson -Arguments $argsList
        if ($r.Code -eq 0 -and $r.Json -and $r.Json.status -eq 'applied') {
            $t.LastResult = 'applied'
            $t.StatusLabel = '已应用'
            $applied.Add($t.Path)
            [IconKitShellIcon]::Notify($t.Path)
            Write-Log (L 'Applied' $t.Path $r.Json.iconResource)
        }
        else {
            $t.LastResult = 'failed'
            $t.StatusLabel = '失败'
            $msg = if ($r.Stderr.Trim()) { $r.Stderr.Trim() } elseif ($r.Stdout.Trim()) { $r.Stdout.Trim() } else { "exit $($r.Code)" }
            Write-Log (L 'Failed' $t.Path $msg)
        }
    }
    if ($applied.Count -gt 0) { $script:LastApplied = @($applied) }
    Refresh-TargetRows
    Update-Counts
    if ($script:Selected) { Select-Target $script:Selected }
    if (-not $NoConfirm) {
        [System.Windows.MessageBox]::Show( (L 'ApplyDone' $applied.Count), 'IconKit', 'OK', 'Information') | Out-Null
    }
    return ($applied.Count -gt 0)
}

function Undo-Last {
    param([switch]$NoConfirm)
    if ($script:LastApplied.Count -eq 0) { Write-Log (L 'NoUndo'); return $false }
    if (-not $NoConfirm) {
        $answer = [System.Windows.MessageBox]::Show(
            (L 'UndoPrompt' $script:LastApplied.Count),
            (L 'UndoTitle'), 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return $false }
    }
    $keep = New-Object 'System.Collections.Generic.List[string]'
    $undoPaths = @($script:LastApplied)
    [array]::Reverse($undoPaths)
    foreach ($path in $undoPaths) {
        $argsList = @('undo', $path, '--state', $script:StateRoot, '--json')
        if ($script:Window.FindName('AllowUnsafe').IsChecked -eq $true) { $argsList += '--unsafe-user-path' }
        $r = Invoke-CliJson -Arguments $argsList
        $status = $null
        $remaining = 0
        if ($r.Json -and $r.Json.results) {
            $result = @($r.Json.results)[0]
            $status = $result.status
            if ($result.PSObject.Properties['remainingHistory'] -and $null -ne $result.remainingHistory) {
                $remaining = [int]$result.remainingHistory
            }
        }
        if ($r.Code -eq 0 -and $status -in @('undone', 'restored', 'no-backup')) {
            [IconKitShellIcon]::Notify($path)
            Write-Log (L 'Undone' $path $status $remaining)
            if ($status -eq 'undone') { $keep.Add($path) | Out-Null }
        }
        else {
            $keep.Add($path) | Out-Null
            $msg = if ($r.Stderr.Trim()) { $r.Stderr.Trim() } else { ($r.Stdout.Trim()) }
            Write-Log (L 'UndoFailed' $path $msg)
        }
    }
    $script:LastApplied = @($keep)
    Refresh-TargetRows
    Update-Counts
    if ($script:Selected) { Select-Target $script:Selected }
    if (-not $NoConfirm) {
        [System.Windows.MessageBox]::Show( (L 'UndoDone'), 'IconKit', 'OK', 'Information') | Out-Null
    }
    return ($keep.Count -eq 0)
}

function Choose-CustomFile {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = (L 'PickTitle')
    $dialog.Filter = 'PNG / SVG / ICO (*.png;*.svg;*.ico)|*.png;*.svg;*.ico|PNG (*.png)|*.png|SVG (*.svg)|*.svg|ICO (*.ico)|*.ico'
    $dialog.CheckFileExists = $true
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $path = $dialog.FileName
    $ext = [IO.Path]::GetExtension($path).ToLowerInvariant()
    if ($ext -notin @('.png', '.svg', '.ico')) {
        [System.Windows.MessageBox]::Show((L 'InvalidType'), 'IconKit', 'OK', 'Warning') | Out-Null
        return
    }
    try {
        $null = Get-AfterIcon -Source $path -Color $script:CustomColor -Size 32
    }
    catch {
        [System.Windows.MessageBox]::Show((L 'InvalidIcon' $_.Exception.Message), 'IconKit', 'OK', 'Warning') | Out-Null
        return
    }
    if ($null -eq $script:Selected) { return }
    $script:Selected.CustomPath = $path
    $script:Window.FindName('CustomPathBox').Text = $path
    $script:Window.FindName('ModeTheme').IsChecked = $false
    $script:Window.FindName('ModeCustom').IsChecked = $true
    Write-Log (L 'Picked' $path)
    Update-Preview
}

function Clear-CustomFile {
    if ($null -eq $script:Selected) { return }
    $script:Selected.CustomPath = $null
    $script:Window.FindName('CustomPathBox').Text = ''
    $script:Window.FindName('ModeTheme').IsChecked = $true
    $script:Window.FindName('ModeCustom').IsChecked = $false
    Write-Log (L 'Cleared')
    Update-Preview
}

# ---------------------------------------------------------------- XAML
$xaml = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Compact.xaml'), [Text.Encoding]::UTF8)

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$script:Window = [System.Windows.Markup.XamlReader]::Load($reader)
foreach ($s in @(16, 24, 32, 48, 64, 128, 256)) { $null = $script:Window.FindName('SizeBox').Items.Add($s) }
$script:Window.FindName('SizeBox').SelectedIndex = 0
Sync-CompactAppearance
Sync-CompactLanguage

# ---------------------------------------------------------------- events
$script:Window.FindName('BrowseRoot').Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = (L 'PickFolder')
    $dialog.ShowNewFolderButton = $false
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            $script:Window.FindName('RootPath').Text = $dialog.SelectedPath
            Load-Root $dialog.SelectedPath
            Write-Log (L 'Loaded' $dialog.SelectedPath)
        }
        catch { [System.Windows.MessageBox]::Show($_.Exception.Message, 'IconKit', 'OK', 'Warning') | Out-Null }
    }
})

$script:Window.FindName('AddTarget').Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = (L 'PickTarget')
    $dialog.ShowNewFolderButton = $false
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $t = Add-Target -Path $dialog.SelectedPath
        if ($null -eq $t) { Write-Log (L 'Duplicate') }
        else {
            Refresh-TargetRows
            Update-Counts
            Select-Target $t
            Write-Log (L 'Added' $dialog.SelectedPath)
        }
    }
})

$script:Window.FindName('ThemePicker').Add_SelectionChanged({
    if ($script:Suppress -or -not $this.SelectedItem) { return }
    $script:ThemeKey = [string]$this.SelectedItem.Tag
    $label = if ($script:ThemeKey -eq 'mocha') { L 'Mocha' } else { L 'Outline' }
    Write-Log (L 'ThemeSet' $label)
    Update-Preview
})
$script:Window.FindName('SizeBox').Add_SelectionChanged({
    if ($script:Suppress) { return }
    if ($script:Selected) { Update-Preview } else { Clear-SelectionDisplay }
})
$script:Window.FindName('OverwriteCheck').Add_Click({
    if ($script:Suppress -or -not $script:Selected) { return }
    $script:Selected.AllowOverwrite = [bool]$script:Window.FindName('OverwriteCheck').IsChecked
    Update-Preview
})
$script:Window.FindName('ModeTheme').Add_Checked({
    if ($script:Suppress -or -not $script:Selected) { return }
    $script:Selected.CustomPath = $null
    $script:Window.FindName('CustomPathBox').Text = ''
    Update-Preview
})
$script:Window.FindName('ModeCustom').Add_Checked({
    if ($script:Suppress -or -not $script:Selected) { return }
    if (-not $script:Selected.CustomPath) { Choose-CustomFile }
    if (-not $script:Selected.CustomPath) {
        $script:Suppress = $true
        $script:Window.FindName('ModeTheme').IsChecked = $true
        $script:Suppress = $false
    }
    Update-Preview
})
$script:Window.FindName('ChooseIcon').Add_Click({ Choose-CustomFile })
$script:Window.FindName('ClearIcon').Add_Click({ Clear-CustomFile })
$script:Window.FindName('ApplyButton').Add_Click({ $null = Apply-Checked })
$script:Window.FindName('UndoButton').Add_Click({ $null = Undo-Last })

$script:Window.FindName('AppearanceToggle').Add_Click({
    $script:Appearance = $(if ($script:Appearance -eq 'light') { 'dark' } else { 'light' })
    Sync-CompactAppearance
    Save-UIOptions
})
$script:Window.FindName('LanguageToggle').Add_Click({
    $script:Locale = $(if ($script:Locale -eq 'en') { 'zh-CN' } else { 'en' })
    Sync-CompactLanguage
    Save-UIOptions
})

$script:Window.Add_Closed({
    try {
        if (Test-Path -LiteralPath $script:PreviewDir) { Remove-Item -LiteralPath $script:PreviewDir -Recurse -Force -ErrorAction SilentlyContinue }
    } catch { }
})

# Use the original CLI bytes in a fixture runtime so generated icon caches
# cannot appear in the candidate tree during either form of verification.
function Initialize-CompactFixtureRuntime([string]$Fixture) {
    $runtime = Join-Path $Fixture 'runtime'
    if (Test-Path -LiteralPath $runtime) { throw 'Fixture runtime already exists. Use a fresh fixture.' }
    [void][IO.Directory]::CreateDirectory((Join-Path $runtime 'resources'))
    Copy-Item -LiteralPath (Join-Path $script:Root 'cli') -Destination $runtime -Recurse
    Copy-Item -LiteralPath $script:ThemesDir -Destination (Join-Path $runtime 'resources') -Recurse
    $script:Cli = Join-Path $runtime 'cli\iconkit.ps1'
}
# ---------------------------------------------------------------- self test
function Invoke-SelfTest {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    if (-not $TestRoot) {
        $TestRoot = Join-Path (Split-Path $script:Root) ('forge-ui-selftest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    }
    $TestRoot = [IO.Path]::GetFullPath($TestRoot)
    New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
    $root = Join-Path $TestRoot 'fixtures'
    $projects = Join-Path $root 'Projects'
    $archive = Join-Path $root 'Archive'
    $custom = Join-Path $root 'Custom'
    foreach ($d in @($root, $projects, $archive, $custom)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    Initialize-CompactFixtureRuntime $TestRoot
    $script:StateRoot = Join-Path $TestRoot 'state'
    $script:PreferencesPath = Join-Path $TestRoot 'test-ui-preferences.json'
    $checks = New-Object 'System.Collections.Generic.List[object]'
    function Add-Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
        $checks.Add([pscustomobject]@{ name = $Name; ok = $Ok; detail = $Detail }) | Out-Null
        Write-Output (('{0} {1} {2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail))
    }
    try {
        Load-Root $root
        $projectsTarget = @($script:Targets | Where-Object { $_.Path -eq $projects })[0]
        $archiveTarget = @($script:Targets | Where-Object { $_.Path -eq $archive })[0]
        $customTarget = @($script:Targets | Where-Object { $_.Path -eq $custom })[0]
        Add-Check 'UI lists selected root children' ($null -ne $projectsTarget -and $null -ne $archiveTarget -and $null -ne $customTarget)
        Add-Check 'root path is shown' ($script:Window.FindName('RootPath').Text -eq $root)
        Add-Check 'targets start unchecked' (-not $projectsTarget.Checked -and -not $archiveTarget.Checked)
        Select-Target $projectsTarget
        Add-Check 'default preview size is 16px' ([int]$script:Window.FindName('SizeBox').SelectedItem -eq 16)
        Add-Check 'before preview loaded' ($null -ne $script:Window.FindName('BeforeImage').Source)
        Add-Check 'after preview loaded' ($null -ne $script:Window.FindName('AfterImage').Source)
        $script:Window.FindName('SizeBox').SelectedItem = 256
        Add-Check 'large preview loaded' ($null -ne $script:Window.FindName('AfterImage').Source)
        $script:Window.FindName('SizeBox').SelectedItem = 16

        $projectsTarget.Checked = $true
        $archiveTarget.Checked = $true
        $customTarget.Checked = $false
        Update-Counts
        $applied = Apply-Checked -NoConfirm
        Add-Check 'UI apply called production CLI' ($applied -and (Test-Path (Join-Path $projects '.iconkit.json')) -and (Test-Path (Join-Path $archive '.iconkit.icon.ico')))
        Add-Check 'target preview was not written by preview' (-not (Test-Path (Join-Path $root 'desktop.ini')))
        $undo = Undo-Last -NoConfirm
        Add-Check 'UI undo restores pre-apply state' ($undo -and -not (Test-Path (Join-Path $projects 'desktop.ini')) -and -not (Test-Path (Join-Path $projects '.iconkit.json')) -and -not (Test-Path (Join-Path $archive 'desktop.ini')))
        Add-Check 'undo refreshes target status' ($projectsTarget.Kind -eq 'none' -and $archiveTarget.Kind -eq 'none')
        $projectsTarget.Checked = $false
        $archiveTarget.Checked = $false
        $customTarget.Checked = $false

        $projectsTarget.Checked = $true
        $archiveTarget.Checked = $false
        $customTarget.Checked = $false
        $null = Apply-Checked -NoConfirm
        $grayHash = Get-Sha256Hex -Path (Join-Path $projects '.iconkit.icon.ico')
        $script:ThemeKey = 'mocha'
        $null = Apply-Checked -NoConfirm
        $mochaHash = Get-Sha256Hex -Path (Join-Path $projects '.iconkit.icon.ico')
        Add-Check 'second apply changes the icon state' ($grayHash -ne $mochaHash)
        $null = Undo-Last -NoConfirm
        $afterUndoHash = Get-Sha256Hex -Path (Join-Path $projects '.iconkit.icon.ico')
        Add-Check 'undo restores state before the last apply' ($afterUndoHash -eq $grayHash)
        $null = Undo-Last -NoConfirm
        Add-Check 'second undo removes the remaining IconKit state' (-not (Test-Path (Join-Path $projects 'desktop.ini')))

        $png = Join-Path $TestRoot 'custom.png'
        Add-Type -AssemblyName System.Drawing
        $bmp = New-Object System.Drawing.Bitmap 64, 64
        try {
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try { $g.Clear([System.Drawing.Color]::FromArgb(255, 203, 166, 247)); $g.FillEllipse([System.Drawing.Brushes]::White, 10, 10, 44, 44) }
            finally { $g.Dispose() }
            $bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
        }
        finally { $bmp.Dispose() }
        Select-Target $customTarget
        $projectsTarget.Checked = $false
        $archiveTarget.Checked = $false
        $customTarget.CustomPath = $png
        $customTarget.Checked = $true
        $script:Window.FindName('CustomPathBox').Text = $png
        $null = Apply-Checked -NoConfirm
        $customMarker = Get-Content -LiteralPath (Join-Path $custom '.iconkit.json') -Raw | ConvertFrom-Json
        $customIcoHash = (Get-Sha256Hex -Path (Join-Path $custom '.iconkit.icon.ico'))
        Add-Check 'custom PNG applied with custom marker' ($customMarker.custom -eq $true)
        $script:ThemeKey = 'gray'
        $customTarget.AllowOverwrite = $false
        $null = Apply-Checked -NoConfirm
        $stillCustom = Get-Content -LiteralPath (Join-Path $custom '.iconkit.json') -Raw | ConvertFrom-Json
        Add-Check 'theme switch preserves custom by default' (($stillCustom.custom -eq $true) -and ((Get-Sha256Hex -Path (Join-Path $custom '.iconkit.icon.ico')) -eq $customIcoHash))
        $customTarget.AllowOverwrite = $true
        $customTarget.CustomPath = $null
        $null = Apply-Checked -NoConfirm
        $overwritten = Get-Content -LiteralPath (Join-Path $custom '.iconkit.json') -Raw | ConvertFrom-Json
        Add-Check 'explicit per-row authorization overwrites custom' ($overwritten.custom -eq $false)
        $null = Undo-Last -NoConfirm
        $restoredCustom = Get-Content -LiteralPath (Join-Path $custom '.iconkit.json') -Raw | ConvertFrom-Json
        Add-Check 'undo restores the custom override' (($restoredCustom.custom -eq $true) -and ((Get-Sha256Hex -Path (Join-Path $custom '.iconkit.icon.ico')) -eq $customIcoHash))

        $script:Window.FindName('SizeBox').SelectedItem = 48
        Select-Target $customTarget
        $archiveTarget.Checked = $true
        Refresh-TargetRows
        Update-Counts
        $appearanceButton = $script:Window.FindName('AppearanceToggle')
        $languageButton = $script:Window.FindName('LanguageToggle')
        $click = [System.Windows.Controls.Button]::ClickEvent
        Add-Check 'only two icon-only header controls' ($script:Window.FindName('HeaderControls').Children.Count -eq 2 -and $appearanceButton.Content -is [System.Windows.Shapes.Path] -and $languageButton.Content -is [System.Windows.Shapes.Path])
        Add-Check 'default is English light with action labels' ($script:Locale -eq 'en' -and $script:Appearance -eq 'light' -and $script:Window.FindName('ApplyButton').Content -eq 'Apply' -and $script:Window.FindName('UndoButton').Content -eq 'Undo' -and [System.Windows.Automation.AutomationProperties]::GetName($appearanceButton) -eq 'Switch to dark appearance')
        $moon = $script:Window.FindName('AppearanceGlyph').Data.ToString()
        $script:Window.Width = 1000; $script:Window.Height = 690
        $script:Window.ShowInTaskbar = $false
        $script:Window.Left = -2400; $script:Window.Top = -1800
        $script:Window.Show()
        function Capture-Compact([string]$Name) {
            $script:Window.UpdateLayout()
            $shot = Join-Path $TestRoot $Name
            $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 1000, 690, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
            $rtb.Render($script:Window)
            $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
            $fs = [IO.File]::Create($shot)
            try { $enc.Save($fs) } finally { $fs.Dispose() }
            Add-Check ('UI screenshot rendered: ' + $Name) (Test-Path -LiteralPath $shot) $shot
        }
        Capture-Compact 'ui-screenshot.png'
        $appearanceButton.RaiseEvent([System.Windows.RoutedEventArgs]::new($click))
        Add-Check 'dark switch keeps English and shows sun' ($script:Appearance -eq 'dark' -and $script:Locale -eq 'en' -and $script:Window.FindName('AppearanceGlyph').Data.ToString() -ne $moon -and [System.Windows.Automation.AutomationProperties]::GetName($appearanceButton) -eq 'Switch to light appearance')
        Capture-Compact 'en-dark.png'
        $languageButton.RaiseEvent([System.Windows.RoutedEventArgs]::new($click))
        Add-Check 'Chinese dark localizes controls without changing appearance' ($script:Appearance -eq 'dark' -and $script:Locale -eq 'zh-CN' -and $script:Window.FindName('CountText').Text -eq '已选 2 项' -and $script:Window.FindName('ApplyButton').Content -eq '应用' -and $script:Window.FindName('UndoButton').Content -eq '撤销' -and [System.Windows.Automation.AutomationProperties]::GetName($languageButton) -eq '切换到英文')
        Capture-Compact 'zh-dark.png'
        Read-UIOptions
        Add-Check 'both preferences persist in the fixture' ($script:Appearance -eq 'dark' -and $script:Locale -eq 'zh-CN')
        $appearanceButton.RaiseEvent([System.Windows.RoutedEventArgs]::new($click))
        Add-Check 'light switch keeps Chinese' ($script:Appearance -eq 'light' -and $script:Locale -eq 'zh-CN')
        Capture-Compact 'zh-light.png'
        $languageButton.RaiseEvent([System.Windows.RoutedEventArgs]::new($click))
        Add-Check 'all switches preserve selected item, checks and preview size' ($script:Selected -eq $customTarget -and $archiveTarget.Checked -and $customTarget.Checked -and -not $projectsTarget.Checked -and [int]$script:Window.FindName('SizeBox').SelectedItem -eq 48 -and $script:ThemeKey -eq 'gray' -and $script:LastApplied.Count -gt 0)
        $script:Window.Close()
    }
    catch {
        Add-Check 'self-test exception' $false $_.Exception.Message
    }
    $passed = @($checks | Where-Object { $_.ok }).Count
    $failed = @($checks | Where-Object { -not $_.ok }).Count
    $result = [ordered]@{
        status = $(if ($failed -eq 0) { 'PASS' } else { 'FAIL' })
        timestamp = (Get-Date).ToString('o')
        testRoot = $TestRoot
        stateDir = $script:StateRoot
        passed = $passed
        failed = $failed
        checks = $checks
    }
    $jsonPath = if ($Report) { $Report } else { Join-Path $TestRoot 'ui-selftest.json' }
    $json = $result | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($jsonPath, $json + "`r`n", [Text.UTF8Encoding]::new($false))
    Write-Output ("SELFTEST {0}: {1} passed, {2} failed -> {3}" -f $result.status, $passed, $failed, $jsonPath)
    if ($failed -gt 0) { exit 1 }
    exit 0
}

if ($SelfTest) { Invoke-SelfTest }
else {
    if ($InteractiveFixture) {
        $fixture = Join-Path (Split-Path $script:Root) ('compact-interactive-' + [Guid]::NewGuid().ToString('N'))
        if (Test-Path -LiteralPath $fixture) { throw 'Unexpected existing interactive fixture.' }
        $folders = Join-Path $fixture 'Demo'
        foreach ($name in @('Archive', 'Documents', 'Downloads', 'Projects')) {
            [void][IO.Directory]::CreateDirectory((Join-Path $folders $name))
        }
        Initialize-CompactFixtureRuntime $fixture
        $script:StateRoot = Join-Path $fixture 'state'
        $script:PreferencesPath = Join-Path $fixture 'ui-preferences.json'
        $script:Window.Title = 'IconKit - Compact fixture'
        Write-Output ('INTERACTIVE_FIXTURE=' + $fixture)
        Load-Root $folders
    }
    $null = $script:Window.ShowDialog()
}
