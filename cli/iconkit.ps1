#Requires -Version 5.1
# IconKit CLI - deterministic folder icon pipeline for Windows.
# Read-only by default unless a write command (set / apply) is called on a safe target.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$script:Root = Split-Path -Parent $PSScriptRoot
$script:LibDir = Join-Path $PSScriptRoot 'lib'
$script:LibraryDir = Join-Path $script:Root 'resources\library'
$script:GeneratedDir = Join-Path $script:Root 'resources\generated'
$script:SourcesFile = Join-Path $script:Root 'resources\sources.json'
$script:ThemesDir = Join-Path $script:Root 'resources\themes'
$script:DefaultStateDir = Join-Path $env:LOCALAPPDATA 'IconKit\state'
$script:DefaultSizes = @(16, 24, 32, 48, 256)
$script:JsonMode = $false
# In-memory probe log for test-only instrumentation. Populated only when
# ICONKIT_COLLECT_PROBES=1 (used by tests that dot-source this script with
# ICONKIT_LIB_MODE=1); never written to disk and unused by the CLI itself.
$script:IconKitProbeLog = New-Object 'System.Collections.Generic.List[string]'

. (Join-Path $script:LibDir 'SvgRenderer.ps1')

function Write-Info {
    param([string]$Message)
    if (-not $script:JsonMode) { [Console]::Out.WriteLine($Message) }
}
function Write-Warn {
    param([string]$Message)
    [Console]::Error.WriteLine("WARN: $Message")
}
function Write-Fail {
    param([string]$Message)
    [Console]::Error.WriteLine("ERROR: $Message")
}
function Throw-Cli {
    param([string]$Message, [int]$Code = 1)
    $e = New-Object System.Exception($Message)
    $e.Data['iconkitCode'] = $Code
    throw $e
}
function Get-Sha256Hex {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') }
    finally { $sha.Dispose() }
}
function Get-FileSha256 {
    param([string]$Path)
    return Get-Sha256Hex ([System.IO.File]::ReadAllBytes((ConvertTo-ExtendedPath $Path)))
}
function Out-Json {
    param($Object)
    [Console]::Out.WriteLine(($Object | ConvertTo-Json -Depth 8 -Compress:$false))
}

function Show-Help {
    param([string]$Topic)
    $global = @'
IconKit CLI 0.2 - choose an icon, convert it safely, apply it to a folder.

Usage:
  iconkit.ps1 <command> [options]
  iconkit.ps1 <command> --help

Commands:
  fetch <prefix/name>     Download one icon from Iconify and record provenance.
  import <file.svg>       Validate and import a local SVG into the library.
  inspect <file>          Show SVG / ICO metadata (use --json for machines).
  convert <file>          Render SVG or PNG into a multi-size .ico.
  set <folder>            Apply one icon to one folder (backs up first).
  apply <root> --theme T  Apply a theme to matching subfolders (no recursion by default).
  restore <folder...>     Restore the first/original IconKit backup.
  undo <folder...>        Undo the most recent apply, restoring the state before it.
  list                    List library icons.
  search <term>           Search library icons.
  theme validate <theme>  Validate a theme file (folder or filetype kind).
  theme preview <theme>   Render a theme's icons to 16/32 px PNGs + HTML sheet.
  help [command]          Show help.

Common options:
  --json                  Machine-readable output (stdout only).
  --state <dir>           Backup/state directory (default %LOCALAPPDATA%\IconKit\state).
  --dry-run               Print the plan, write nothing to the target folder.
  --force                 Overwrite existing files or personalized folder icons.
  --help                  Show help for a command.

Exit codes: 0 ok, 2 usage, 3 validation, 4 safety refusal, 5 io, 6 network, 7 render.
'@
    $topics = @{
        fetch = @'
fetch <prefix/name> [--out <dir>] [--force] [--json]
Downloads a single SVG from https://api.iconify.design, validates it, and writes
<prefix>__<name>.svg plus a provenance sidecar <prefix>__<name>.json.
The icon set must exist in resources/sources.json.
'@
        import = @'
import <file.svg> [--id <name>] [--out <dir>] [--json]
Validates a local SVG (no DTD/entities/scripts/external refs) and copies it into
the library with a provenance sidecar marked "local".
'@
        inspect = @'
inspect <file> [--json]
For .svg: viewBox, declared size, SHA-256, and sidecar license if present.
For .ico: frame count and per-frame size/format.
'@
        convert = @'
convert <input.svg|input.png> --out <file.ico> [--sizes 16,24,32,48,256]
        [--color #RRGGBB] [--json]
Writes an ICO with DIB frames for sizes < 256 and a PNG frame for 256.
The same input and options produce the same bytes.
'@
        set = @'
set <folder> --icon <prefix/name | file.svg | file.png | file.ico> [--index 0]
    [--dry-run] [--link-library] [--color #RRGGBB] [--force] [--custom]
    [--state <dir>] [--json]
Backs up the original folder attributes and desktop.ini bytes (first write only),
then writes .ShellClassInfo IconResource while preserving all other lines.
By default the .ico is copied into the folder as .iconkit.icon.ico (portable).
PNG is converted to multi-size ICO automatically (max 20 MiB, 32 million pixels,
and 8192 px per side). PNG and explicit --custom overrides survive theme apply
unless --force is passed. The source image is not changed.
'@
        apply = @'
apply <root> --theme <name|path> [--recursive] [--dry-run] [--force]
      [--link-library] [--color #RRGGBB] [--state <dir>] [--json]
Applies the first matching rule of a theme to subfolders of <root>.
Skipped by default: personalized folders (existing IconResource without an
IconKit marker) and folders marked custom. Does not recurse unless --recursive.
'@
        restore = @'
restore <folder...> [--dry-run] [--state <dir>] [--json]
Restores desktop.ini bytes and original attributes from the first backup,
then removes IconKit's marker and copied icon. Use `undo` to reverse only the
most recent apply.
'@
        undo = @'
undo <folder...> [--dry-run] [--state <dir>] [--json]
Restores the folder state captured immediately before the most recent apply
(including IconKit marker and copied ICO). If that was the first apply, it
restores the original first backup. Each call removes one history layer.
'@
        list = @'
list [--library <dir>] [--json]
Lists icons in resources/library (or --library) with license info from their sidecars.
'@
        search = @'
search <term> [--library <dir>] [--json]
Case-insensitive filename search over resources/library (or --library).
'@
        theme = @'
theme validate <name|path> [--json]
theme preview <name|path> [--sizes 16,32] [--out <dir>] [--ext .md] [--query text]
              [--color #RRGGBB] [--json]
Validates a theme JSON (schema, icon resolution, SVG/ICO safety) and renders an
offline 16/32 px preview. Folder themes use "rules"; filetype themes (kind
"filetype") use "extensions" and optional "directories". Preview writes PNGs,
manifest.json and index.html under --out (default %TEMP%\IconKit-ThemePreview-*).
Nothing is applied to folders; this is preview-only.
'@
    }
    if ($Topic -and $topics.ContainsKey($Topic)) { Write-Info $topics[$Topic] }
    else { Write-Info $global }
}

# ---------------------------------------------------------------- arg parsing
function Parse-Args {
    param([string[]]$Tokens)
    $options = @{}
    $positional = New-Object 'System.Collections.Generic.List[string]'
    $i = 0
    while ($i -lt $Tokens.Count) {
        $t = $Tokens[$i]
        if ($t -eq '--') {
            $i++
            while ($i -lt $Tokens.Count) { $positional.Add($Tokens[$i]); $i++ }
            break
        }
        if ($t -match '^--([A-Za-z0-9-]+)=(.*)$') {
            $options[$matches[1].ToLowerInvariant()] = $matches[2]
            $i++
            continue
        }
        if ($t -match '^--([A-Za-z0-9-]+)$') {
            $name = $matches[1].ToLowerInvariant()
            if ($i + 1 -lt $Tokens.Count -and $Tokens[$i + 1] -notmatch '^--') {
                $options[$name] = $Tokens[$i + 1]
                $i += 2
            }
            else {
                $options[$name] = $true
                $i++
            }
            continue
        }
        $positional.Add($t)
        $i++
    }
    return [pscustomobject]@{ Options = $options; Positional = $positional.ToArray() }
}
function Get-Opt {
    param($Options, [string]$Name, $Default = $null)
    if ($Options.ContainsKey($Name)) { return $Options[$Name] }
    return $Default
}
function Test-Flag {
    param($Options, [string]$Name)
    return $Options.ContainsKey($Name) -and ($Options[$Name] -ne $false)
}

# ---------------------------------------------------------------- safety
function Get-NormalizedPath {
    param([string]$Path)
    return [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
}
# Windows PowerShell 5.1 runs on .NET Framework, whose file APIs reject paths
# longer than MAX_PATH unless the extended-length prefix is used. Route every
# state/history/target byte IO through this helper so long but valid paths work.
function ConvertTo-ExtendedPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $p = $Path.Trim()
    if ($p.StartsWith('\\?\', [System.StringComparison]::OrdinalIgnoreCase)) { return $p }
    if (-not [System.IO.Path]::IsPathRooted($p)) {
        $p = Join-Path (Get-Location).ProviderPath $p
    }
    $full = $null
    try { $full = [System.IO.Path]::GetFullPath($p) } catch { $full = $p }
    $full = $full -replace '/', '\'
    if ($full.StartsWith('\\', [System.StringComparison]::Ordinal)) {
        return '\\?\UNC\' + $full.Substring(2)
    }
    return '\\?\' + $full
}
function ConvertTo-SettableFileAttributes {
    param($Attributes)
    $value = [System.IO.FileAttributes]$Attributes
    $mask = [System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Temporary -bor
        [System.IO.FileAttributes]::ReparsePoint -bor [System.IO.FileAttributes]::Device
    return ($value -band (-bnot $mask))
}
function Test-UnderRoot {
    param([string]$Path, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { return $false }
    $p = (Get-NormalizedPath $Path)
    $r = (Get-NormalizedPath $Root)
    if ($p.Equals($r, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $p.StartsWith($r + '\', [System.StringComparison]::OrdinalIgnoreCase)
}
function Assert-SafeFolder {
    param([string]$Path, [switch]$AllowUserPath)
    if ([string]::IsNullOrWhiteSpace($Path)) { Throw-Cli 'A folder path is required.' 2 }
    $full = Get-NormalizedPath $Path
    $fullLp = ConvertTo-ExtendedPath $full
    if (-not [System.IO.Directory]::Exists($fullLp)) { Throw-Cli "Folder does not exist: $Path" 3 }
    $fullAttrs = [System.IO.File]::GetAttributes($fullLp)
    if (($fullAttrs -band [System.IO.FileAttributes]::Directory) -eq 0) { Throw-Cli "Not a folder: $Path" 3 }
    if ($full -match '^[A-Za-z]:$') { Throw-Cli 'Refusing to modify a drive root.' 4 }
    $deny = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) |
        Where-Object { $_ }
    foreach ($d in $deny) {
        if (Test-UnderRoot $full $d) { Throw-Cli "Refusing to modify a protected system path: $full" 4 }
    }
    if ([System.IO.Path]::GetFileName($full) -ieq 'System Volume Information') { Throw-Cli 'Refusing to modify a system folder.' 4 }
    if (-not $AllowUserPath) {
        if (Test-UnderRoot $full $env:USERPROFILE) {
            Throw-Cli "Refusing to modify a real user folder without --unsafe-user-path: $full" 4
        }
    }
    $probe = $full
    while ($probe -and $probe -match '^[A-Za-z]:\\') {
        try {
            $probeAttrs = [System.IO.File]::GetAttributes((ConvertTo-ExtendedPath $probe))
            if (($probeAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                Throw-Cli "Refusing to cross a reparse point: $probe" 4
            }
        }
        catch [System.Exception] {
            if ($_.Exception.Data -and $_.Exception.Data.Contains('iconkitCode')) { throw }
        }
        $probe = Split-Path -Parent $probe
    }
    return $full
}

function Get-StateKey {
    param([string]$Folder)
    return Get-Sha256Hex ([System.Text.Encoding]::UTF8.GetBytes((Get-NormalizedPath $Folder).ToLowerInvariant()))
}
function Get-StateDir {
    param([string]$StateRoot, [string]$Folder)
    return Join-Path $StateRoot (Get-StateKey $Folder)
}
function Read-JsonFile {
    param([string]$Path, $Default = $null)
    $lp = ConvertTo-ExtendedPath $Path
    if (-not [System.IO.File]::Exists($lp)) { return $Default }
    return ([System.IO.File]::ReadAllText($lp, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}
function Write-JsonFile {
    param([string]$Path, $Object)
    $dir = Split-Path -Parent $Path
    if ($dir) { $null = [System.IO.Directory]::CreateDirectory((ConvertTo-ExtendedPath $dir)) }
    $json = $Object | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText((ConvertTo-ExtendedPath $Path), $json + "`r`n", [System.Text.UTF8Encoding]::new($false))
}

# ---------------------------------------------------------------- desktop.ini
function Read-DesktopIni {
    param([string]$Folder)
    $ini = Join-Path $Folder 'desktop.ini'
    $result = [pscustomobject]@{ Path = $ini; Exists = $false; Text = ''; Encoding = 'utf-16le'; Bom = $true }
    $iniLp = ConvertTo-ExtendedPath $ini
    if (-not [System.IO.File]::Exists($iniLp)) { return $result }
    $bytes = [System.IO.File]::ReadAllBytes($iniLp)
    $text = ''
    $enc = 'utf-16le'
    $bom = $false
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $text = [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2); $enc = 'utf-16le'; $bom = $true
    }
    elseif ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $text = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3); $enc = 'utf-8'; $bom = $true
    }
    else {
        try {
            $strict = [System.Text.UTF8Encoding]::new($false, $true)
            $text = $strict.GetString($bytes); $enc = 'utf-8'
        }
        catch {
            $text = [System.Text.Encoding]::Default.GetString($bytes); $enc = 'ansi'
        }
    }
    return [pscustomobject]@{ Path = $ini; Exists = $true; Text = $text; Encoding = $enc; Bom = $bom }
}
function Get-IniValue {
    param([string]$Text, [string]$Section, [string]$Key)
    $inSection = $false
    foreach ($line in ($Text -split "`r?`n")) {
        $trim = $line.Trim()
        if ($trim -match '^\[(.+)\]$') {
            $inSection = ($matches[1].Trim() -ieq $Section)
            continue
        }
        if ($inSection -and $trim -match '^([^=]+)=(.*)$') {
            if ($matches[1].Trim() -ieq $Key) { return $matches[2].Trim() }
        }
    }
    return $null
}
function Update-IniIconResource {
    param([string]$Text, [string]$IconRef)
    $hadTrailing = $Text.EndsWith("`n")
    $lines = New-Object 'System.Collections.Generic.List[string]'
    if ($Text.Length -gt 0) {
        foreach ($l in ($Text -split "`r?`n")) { $lines.Add($l) }
        if ($hadTrailing -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
            $lines.RemoveAt($lines.Count - 1)
        }
    }
    $sectionStart = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^\[(.+)\]$' -and $matches[1].Trim() -ieq '.ShellClassInfo') { $sectionStart = $i; break }
    }
    if ($sectionStart -lt 0) {
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { $lines.Add('') }
        $lines.Add('[.ShellClassInfo]')
        $lines.Add("IconResource=$IconRef")
    }
    else {
        $sectionEnd = $lines.Count
        for ($i = $sectionStart + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -match '^\[(.+)\]$') { $sectionEnd = $i; break }
        }
        for ($i = $sectionEnd - 1; $i -gt $sectionStart; $i--) {
            if ($lines[$i].Trim() -match '^(IconResource|IconFile|IconIndex)\s*=') { $lines.RemoveAt($i) }
        }
        $insertAt = $sectionStart + 1
        $lines.Insert($insertAt, "IconResource=$IconRef")
    }
    return (($lines -join "`r`n") + "`r`n")
}
function Write-DesktopIni {
    param([string]$Path, [string]$Text, [string]$Encoding)
    $enc = switch ($Encoding) {
        'utf-16le' { [System.Text.UnicodeEncoding]::new($false, $true) }
        'utf-8' { [System.Text.UTF8Encoding]::new($true) }
        default { [System.Text.Encoding]::Default }
    }
    $iniLp = ConvertTo-ExtendedPath $Path
    if ([System.IO.File]::Exists($iniLp)) {
        [System.IO.File]::SetAttributes($iniLp, [System.IO.FileAttributes]::Normal)
    }
    $tmp = "$Path.iconkit.tmp"
    $tmpLp = ConvertTo-ExtendedPath $tmp
    [System.IO.File]::WriteAllText($tmpLp, $Text, $enc)
    if ([System.IO.File]::Exists($iniLp)) {
        [System.IO.File]::Copy($tmpLp, $iniLp, $true)
        [System.IO.File]::Delete($tmpLp)
    }
    else {
        [System.IO.File]::Move($tmpLp, $iniLp)
    }
    [System.IO.File]::SetAttributes($iniLp, [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)
}

# ---------------------------------------------------------------- backup
function Backup-FolderState {
    param([string]$Folder, [string]$StateRoot, [string]$IconRef)
    $stateDir = Get-StateDir $StateRoot $Folder
    $metaPath = Join-Path $stateDir 'meta.json'
    if ([System.IO.File]::Exists((ConvertTo-ExtendedPath $metaPath))) { return $false }
    $null = [System.IO.Directory]::CreateDirectory((ConvertTo-ExtendedPath $stateDir))
    $folderLp = ConvertTo-ExtendedPath $Folder
    $ini = Join-Path $Folder 'desktop.ini'
    $iniLp = ConvertTo-ExtendedPath $ini
    $meta = [ordered]@{
        schemaVersion = 1
        folder = (Get-NormalizedPath $Folder)
        createdAt = (Get-Date).ToString('o')
        folderAttributes = [string][System.IO.File]::GetAttributes($folderLp)
        desktopIniExisted = $false
        desktopIniSha256 = $null
        desktopIniAttributes = $null
        iconRef = $IconRef
        copiedIcon = $null
    }
    if ([System.IO.File]::Exists($iniLp)) {
        $bytes = [System.IO.File]::ReadAllBytes($iniLp)
        [System.IO.File]::WriteAllBytes((ConvertTo-ExtendedPath (Join-Path $stateDir 'desktop.ini.bak')), $bytes)
        $meta.desktopIniExisted = $true
        $meta.desktopIniSha256 = Get-Sha256Hex $bytes
        $meta.desktopIniAttributes = [string][System.IO.File]::GetAttributes($iniLp)
    }
    Write-JsonFile -Path $metaPath -Object $meta
    return $true
}

function New-FolderHistorySnapshot {
    param([string]$Folder, [string]$StateRoot, [string]$Reason)
    $stateDir = Get-StateDir $StateRoot $Folder
    if (-not [System.IO.File]::Exists((ConvertTo-ExtendedPath (Join-Path $stateDir 'meta.json')))) { return $null }
    $historyRoot = Join-Path $stateDir 'history'
    $id = (Get-Date).ToString('yyyyMMddHHmmssfff') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $snapshotDir = Join-Path $historyRoot $id
    $snapshotLp = ConvertTo-ExtendedPath $snapshotDir
    try {
        $null = [System.IO.Directory]::CreateDirectory($snapshotLp)
        $folderLp = ConvertTo-ExtendedPath $Folder
        $snapshot = [ordered]@{
            schemaVersion = 1
            folder = (Get-NormalizedPath $Folder)
            createdAt = (Get-Date).ToString('o')
            reason = $Reason
            folderAttributes = [string][System.IO.File]::GetAttributes($folderLp)
            desktopIniExisted = $false
            desktopIniSha256 = $null
            desktopIniAttributes = $null
            markerExisted = $false
            markerSha256 = $null
            markerAttributes = $null
            copiedIconExisted = $false
            copiedIconSha256 = $null
            copiedIconAttributes = $null
        }
        $ini = Join-Path $Folder 'desktop.ini'
        $iniLp = ConvertTo-ExtendedPath $ini
        if ([System.IO.File]::Exists($iniLp)) {
            $bytes = [System.IO.File]::ReadAllBytes($iniLp)
            [System.IO.File]::WriteAllBytes((ConvertTo-ExtendedPath (Join-Path $snapshotDir 'desktop.ini.bak')), $bytes)
            $snapshot.desktopIniExisted = $true
            $snapshot.desktopIniSha256 = Get-Sha256Hex $bytes
            $snapshot.desktopIniAttributes = [string][System.IO.File]::GetAttributes($iniLp)
        }
        $marker = Join-Path $Folder '.iconkit.json'
        $markerLp = ConvertTo-ExtendedPath $marker
        if ([System.IO.File]::Exists($markerLp)) {
            $bytes = [System.IO.File]::ReadAllBytes($markerLp)
            [System.IO.File]::WriteAllBytes((ConvertTo-ExtendedPath (Join-Path $snapshotDir 'marker.bak')), $bytes)
            $snapshot.markerExisted = $true
            $snapshot.markerSha256 = Get-Sha256Hex $bytes
            $snapshot.markerAttributes = [string][System.IO.File]::GetAttributes($markerLp)
        }
        $copied = Join-Path $Folder '.iconkit.icon.ico'
        $copiedLp = ConvertTo-ExtendedPath $copied
        if ([System.IO.File]::Exists($copiedLp)) {
            $bytes = [System.IO.File]::ReadAllBytes($copiedLp)
            [System.IO.File]::WriteAllBytes((ConvertTo-ExtendedPath (Join-Path $snapshotDir 'copied-icon.bak')), $bytes)
            $snapshot.copiedIconExisted = $true
            $snapshot.copiedIconSha256 = Get-Sha256Hex $bytes
            $snapshot.copiedIconAttributes = [string][System.IO.File]::GetAttributes($copiedLp)
        }
        Write-JsonFile -Path (Join-Path $snapshotDir 'snapshot.json') -Object $snapshot
        return $snapshotDir
    }
    catch {
        if ([System.IO.Directory]::Exists($snapshotLp)) {
            try { [System.IO.Directory]::Delete($snapshotLp, $true) } catch { }
        }
        throw
    }
}

function Get-HistorySnapshots {
    param([string]$Folder, [string]$StateRoot)
    $historyRoot = Join-Path (Get-StateDir $StateRoot $Folder) 'history'
    $historyLp = ConvertTo-ExtendedPath $historyRoot
    if (-not [System.IO.Directory]::Exists($historyLp)) { return @() }
    return @([System.IO.Directory]::GetDirectories($historyLp) |
        Sort-Object { [System.IO.Path]::GetFileName($_) } -Descending |
        ForEach-Object {
            # Directory.GetDirectories echoes the extended-length prefix; hand
            # callers a normal path because Join-Path cannot parse '\\?\'.
            [pscustomobject]@{ FullName = (Join-Path $historyRoot ([System.IO.Path]::GetFileName($_))) }
        })
}

function Restore-FirstBackup {
    param([string]$Folder, [string]$StateRoot, [bool]$DryRun)
    $stateDir = Get-StateDir $StateRoot $Folder
    $meta = Read-JsonFile -Path (Join-Path $stateDir 'meta.json')
    if ($null -eq $meta) { return [pscustomobject]@{ folder = $Folder; status = 'no-backup' } }
    if ($DryRun) { return [pscustomobject]@{ folder = $Folder; status = 'would-restore'; scope = 'original' } }
    $ini = Join-Path $Folder 'desktop.ini'
    $iniLp = ConvertTo-ExtendedPath $ini
    if ($meta.desktopIniExisted) {
        $bak = Join-Path $stateDir 'desktop.ini.bak'
        $bakLp = ConvertTo-ExtendedPath $bak
        if (-not [System.IO.File]::Exists($bakLp)) { Throw-Cli "Backup bytes missing for $Folder" 5 }
        if ([System.IO.File]::Exists($iniLp)) { [System.IO.File]::SetAttributes($iniLp, [System.IO.FileAttributes]::Normal) }
        [System.IO.File]::Copy($bakLp, $iniLp, $true)
        $bytes = [System.IO.File]::ReadAllBytes($iniLp)
        if ((Get-Sha256Hex $bytes) -ne $meta.desktopIniSha256) { Throw-Cli "Restored desktop.ini hash mismatch for $Folder" 5 }
        if ($meta.desktopIniAttributes) {
            [System.IO.File]::SetAttributes($iniLp, (ConvertTo-SettableFileAttributes $meta.desktopIniAttributes))
        }
    }
    elseif ([System.IO.File]::Exists($iniLp)) {
        [System.IO.File]::Delete($iniLp)
    }
    $marker = Read-JsonFile -Path (Join-Path $Folder '.iconkit.json')
    if ($marker -and $marker.copyIcon -eq $true) {
        $copied = Join-Path $Folder '.iconkit.icon.ico'
        $copiedLp = ConvertTo-ExtendedPath $copied
        if ([System.IO.File]::Exists($copiedLp)) { [System.IO.File]::Delete($copiedLp) }
    }
    $markerPath = Join-Path $Folder '.iconkit.json'
    $markerLp = ConvertTo-ExtendedPath $markerPath
    if ([System.IO.File]::Exists($markerLp)) { [System.IO.File]::Delete($markerLp) }
    if ($meta.folderAttributes) {
        [System.IO.File]::SetAttributes((ConvertTo-ExtendedPath $Folder), (ConvertTo-SettableFileAttributes $meta.folderAttributes))
    }
    [System.IO.Directory]::Delete((ConvertTo-ExtendedPath $stateDir), $true)
    return [pscustomobject]@{ folder = $Folder; status = 'restored'; scope = 'original' }
}

function Restore-HistorySnapshot {
    param([string]$Folder, [string]$StateRoot, [string]$SnapshotDir, [bool]$DryRun)
    $snapshot = Read-JsonFile -Path (Join-Path $SnapshotDir 'snapshot.json')
    if ($null -eq $snapshot) { Throw-Cli "History snapshot is invalid: $SnapshotDir" 5 }
    if ($DryRun) {
        return [pscustomobject]@{ folder = $Folder; status = 'would-undo'; scope = 'last-apply'; snapshot = (Split-Path -Leaf $SnapshotDir) }
    }
    $ini = Join-Path $Folder 'desktop.ini'
    $iniLp = ConvertTo-ExtendedPath $ini
    if ([System.IO.File]::Exists($iniLp)) { [System.IO.File]::SetAttributes($iniLp, [System.IO.FileAttributes]::Normal) }
    if ($snapshot.desktopIniExisted) {
        $bak = Join-Path $SnapshotDir 'desktop.ini.bak'
        $bakLp = ConvertTo-ExtendedPath $bak
        if (-not [System.IO.File]::Exists($bakLp)) { Throw-Cli "History desktop.ini missing for $Folder" 5 }
        [System.IO.File]::Copy($bakLp, $iniLp, $true)
        $bytes = [System.IO.File]::ReadAllBytes($iniLp)
        if ((Get-Sha256Hex $bytes) -ne $snapshot.desktopIniSha256) { Throw-Cli "Undo desktop.ini hash mismatch for $Folder" 5 }
        if ($snapshot.desktopIniAttributes) {
            [System.IO.File]::SetAttributes($iniLp, (ConvertTo-SettableFileAttributes $snapshot.desktopIniAttributes))
        }
    }
    elseif ([System.IO.File]::Exists($iniLp)) {
        [System.IO.File]::Delete($iniLp)
    }

    $marker = Join-Path $Folder '.iconkit.json'
    $markerLp = ConvertTo-ExtendedPath $marker
    if ($snapshot.markerExisted) {
        $bak = Join-Path $SnapshotDir 'marker.bak'
        $bakLp = ConvertTo-ExtendedPath $bak
        if (-not [System.IO.File]::Exists($bakLp)) { Throw-Cli "History marker missing for $Folder" 5 }
        if ([System.IO.File]::Exists($markerLp)) { [System.IO.File]::SetAttributes($markerLp, [System.IO.FileAttributes]::Normal) }
        [System.IO.File]::Copy($bakLp, $markerLp, $true)
        if ($snapshot.markerAttributes) {
            [System.IO.File]::SetAttributes($markerLp, (ConvertTo-SettableFileAttributes $snapshot.markerAttributes))
        }
    }
    elseif ([System.IO.File]::Exists($markerLp)) {
        [System.IO.File]::Delete($markerLp)
    }

    $copied = Join-Path $Folder '.iconkit.icon.ico'
    $copiedLp = ConvertTo-ExtendedPath $copied
    if ($snapshot.copiedIconExisted) {
        $bak = Join-Path $SnapshotDir 'copied-icon.bak'
        $bakLp = ConvertTo-ExtendedPath $bak
        if (-not [System.IO.File]::Exists($bakLp)) { Throw-Cli "History ICO missing for $Folder" 5 }
        if ([System.IO.File]::Exists($copiedLp)) { [System.IO.File]::SetAttributes($copiedLp, [System.IO.FileAttributes]::Normal) }
        [System.IO.File]::Copy($bakLp, $copiedLp, $true)
        if ($snapshot.copiedIconAttributes) {
            [System.IO.File]::SetAttributes($copiedLp, (ConvertTo-SettableFileAttributes $snapshot.copiedIconAttributes))
        }
    }
    elseif ([System.IO.File]::Exists($copiedLp)) {
        [System.IO.File]::Delete($copiedLp)
    }

    if ($snapshot.folderAttributes) {
        [System.IO.File]::SetAttributes((ConvertTo-ExtendedPath $Folder), (ConvertTo-SettableFileAttributes $snapshot.folderAttributes))
    }
    [System.IO.Directory]::Delete((ConvertTo-ExtendedPath $SnapshotDir), $true)
    $remaining = @(Get-HistorySnapshots -Folder $Folder -StateRoot $StateRoot).Count
    return [pscustomobject]@{ folder = $Folder; status = 'undone'; scope = 'last-apply'; remainingHistory = $remaining }
}

# ---------------------------------------------------------------- icon resolution
function Get-IconSetRecord {
    param([string]$Prefix)
    $catalog = Read-JsonFile -Path $script:SourcesFile
    if ($null -eq $catalog) { Throw-Cli 'resources/sources.json is missing.' 5 }
    $setsProp = $catalog.PSObject.Properties['sets']
    if ($null -eq $setsProp) { Throw-Cli 'resources/sources.json has no "sets" object.' 5 }
    foreach ($p in $setsProp.Value.PSObject.Properties) {
        if ($p.Name -ieq $Prefix) { return $p.Value }
    }
    return $null
}
function Resolve-IconSource {
    param([string]$Ref, [int[]]$Sizes, [string]$Color, [string]$StateRoot, [switch]$DryRun)
    $null = $StateRoot
    if ($Ref -match '^([a-z0-9-]+)/([a-z0-9-]+)$') {
        $prefix = $matches[1]; $name = $matches[2]
        $svg = Join-Path $script:LibraryDir "${prefix}__${name}.svg"
        if (-not (Test-Path -LiteralPath $svg)) {
            Throw-Cli "Icon '$Ref' is not in the library. Run: iconkit.ps1 fetch $Ref" 3
        }
        New-Item -ItemType Directory -Path $script:GeneratedDir -Force | Out-Null
        $colorKey = $Color.TrimStart('#').ToLowerInvariant()
        $ico = Join-Path $script:GeneratedDir ("{0}__{1}__{2}__{3}.ico" -f $prefix, $name, $colorKey, (($Sizes | Sort-Object -Unique) -join '-'))
        if (-not (Test-Path -LiteralPath $ico)) {
            $text = Read-IconKitSvgText -Path $svg
            $bytes = ConvertTo-IconKitIco -Text $text -Sizes $Sizes -Color $Color
            [System.IO.File]::WriteAllBytes($ico, $bytes)
        }
        return [pscustomobject]@{ Kind = 'library'; Svg = $svg; Ico = $ico; Id = $Ref; Name = "${prefix}__${name}" }
    }
    if (-not (Test-Path -LiteralPath $Ref)) { Throw-Cli "Icon file not found: $Ref" 3 }
    $item = Get-Item -LiteralPath $Ref -Force
    switch ($item.Extension.ToLowerInvariant()) {
        '.ico' {
            $null = Get-IconKitIcoInfo -Path $item.FullName
            return [pscustomobject]@{ Kind = 'ico'; Svg = $null; Ico = $item.FullName; Id = $null; Name = $item.BaseName }
        }
        '.svg' {
            $text = Read-IconKitSvgText -Path $item.FullName
            $null = Test-IconKitSvgSafe -Text $text
            New-Item -ItemType Directory -Path $script:GeneratedDir -Force | Out-Null
            $colorKey = $Color.TrimStart('#').ToLowerInvariant()
            $ico = Join-Path $script:GeneratedDir ("local__{0}__{1}__{2}.ico" -f $item.BaseName, $colorKey, (($Sizes | Sort-Object -Unique) -join '-'))
            if (-not (Test-Path -LiteralPath $ico)) {
                [System.IO.File]::WriteAllBytes($ico, (ConvertTo-IconKitIco -Text $text -Sizes $Sizes -Color $Color))
            }
            return [pscustomobject]@{ Kind = 'svg'; Svg = $item.FullName; Ico = $ico; Id = $null; Name = $item.BaseName }
        }
        '.png' {
            $bytes = ConvertFrom-IconKitPngFile -Path $item.FullName -Sizes $Sizes
            $hash = Get-Sha256Hex $bytes
            $ico = Join-Path $script:GeneratedDir "local-png-$hash.ico"
            if (-not $DryRun -and -not (Test-Path -LiteralPath $ico)) {
                $null = New-Item -ItemType Directory -Path $script:GeneratedDir -Force
                [IO.File]::WriteAllBytes($ico, $bytes)
            }
            return [pscustomobject]@{ Kind = 'png'; Svg = $null; Ico = $ico; Id = $null; Name = $item.BaseName }
        }
        default { Throw-Cli "Unsupported icon type '$($item.Extension)'. Use .svg, .png, or .ico." 3 }
    }
}
function Install-FolderIcon {
    param(
        [string]$Folder,
        [string]$IconPath,
        [int]$Index = 0,
        [bool]$CopyIcon = $true,
        [bool]$DryRun = $false,
        [string]$StateRoot,
        [bool]$Force = $false,
        [bool]$Custom = $false,
        [switch]$AllowUserPath
    )
    $full = Assert-SafeFolder -Path $Folder -AllowUserPath:$AllowUserPath
    $ini = Join-Path $full 'desktop.ini'
    $markerPath = Join-Path $full '.iconkit.json'
    $marker = Read-JsonFile -Path $markerPath
    $current = Read-DesktopIni -Folder $full
    $existingIcon = Get-IniValue -Text $current.Text -Section '.ShellClassInfo' -Key 'IconResource'
    if (-not $existingIcon) { $existingIcon = Get-IniValue -Text $current.Text -Section '.ShellClassInfo' -Key 'IconFile' }
    if (-not $Force -and (-not $DryRun -or $Custom)) {
        if ($marker -and $marker.custom -eq $true) {
            Throw-Cli "Folder has a custom IconKit override; use --force to replace it: $full" 4
        }
        if ($existingIcon -and -not $marker) {
            Throw-Cli "Folder already has an icon not managed by IconKit; use --force to replace: $full" 4
        }
    }
    if ($IconPath.IndexOf(',') -ge 0) { Throw-Cli 'Icon path must not contain a comma.' 3 }

    $iconRef = $null
    $copiedName = $null
    if ($DryRun) {
        if ($CopyIcon) { $iconRef = ".iconkit.icon.ico,$Index" } else { $iconRef = "$IconPath,$Index" }
        return [pscustomobject]@{
            folder = $full; status = 'dry-run'; iconResource = $iconRef
            wouldCreateDesktopIni = (-not $current.Exists); copyIcon = $CopyIcon
        }
    }

    if ($CopyIcon) {
        $copiedName = '.iconkit.icon.ico'
        $dest = Join-Path $full $copiedName
        $iconRef = "$copiedName,$Index"
    }
    else {
        $iconRef = "$IconPath,$Index"
    }
    $newText = Update-IniIconResource -Text $current.Text -IconRef $iconRef

    $historyDir = $null
    if ([System.IO.File]::Exists((ConvertTo-ExtendedPath (Join-Path (Get-StateDir $StateRoot $full) 'meta.json')))) {
        $historyDir = New-FolderHistorySnapshot -Folder $full -StateRoot $StateRoot -Reason 'before IconKit apply'
    }
    try {
        # All backups must succeed before the target folder is touched, so a
        # backup failure leaves the folder byte-identical and reports an error.
        $created = Backup-FolderState -Folder $full -StateRoot $StateRoot -IconRef $iconRef
        if ($CopyIcon) {
            $dest = Join-Path $full $copiedName
            $destLp = ConvertTo-ExtendedPath $dest
            if ([System.IO.File]::Exists($destLp)) {
                [System.IO.File]::SetAttributes($destLp, [System.IO.FileAttributes]::Normal)
            }
            [System.IO.File]::Copy((ConvertTo-ExtendedPath $IconPath), $destLp, $true)
            [System.IO.File]::SetAttributes($destLp, [System.IO.FileAttributes]::Hidden)
        }

        $iniExisted = $current.Exists
        Write-DesktopIni -Path $ini -Text $newText -Encoding $current.Encoding
        $folderLp = ConvertTo-ExtendedPath $full
        $folderAttrs = [System.IO.File]::GetAttributes($folderLp)
        if (($folderAttrs -band [System.IO.FileAttributes]::ReadOnly) -eq 0) {
            [System.IO.File]::SetAttributes($folderLp, $folderAttrs -bor [System.IO.FileAttributes]::ReadOnly)
        }
        $check = Read-DesktopIni -Folder $full
        $written = Get-IniValue -Text $check.Text -Section '.ShellClassInfo' -Key 'IconResource'
        if ($written -ne $iconRef) { Throw-Cli "Verification failed: IconResource reads '$written'." 5 }

        $markerData = [ordered]@{
            schemaVersion = 1
            appliedBy = 'IconKit'
            custom = $Custom
            iconResource = $iconRef
            iconSource = $IconPath
            copyIcon = $CopyIcon
            lastAppliedAt = (Get-Date).ToString('o')
            desktopIniExistedBefore = $iniExisted
        }
        Write-JsonFile -Path $markerPath -Object $markerData
        return [pscustomobject]@{
            folder = $full; status = 'applied'; iconResource = $iconRef
            backupCreated = $created; desktopIni = $ini
        }
    }
    catch {
        if ($historyDir) {
            $historyLp = ConvertTo-ExtendedPath $historyDir
            if ([System.IO.Directory]::Exists($historyLp)) {
                try { [System.IO.Directory]::Delete($historyLp, $true) } catch { }
            }
        }
        throw
    }
}

# ---------------------------------------------------------------- commands
function Invoke-Fetch {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'fetch requires an icon id such as lucide/folder.' 2 }
    $id = $Parsed.Positional[0]
    if ($id -notmatch '^([a-z0-9-]+)/([a-z0-9-]+)$') { Throw-Cli "Invalid icon id '$id'. Expected prefix/name." 3 }
    $prefix = $matches[1]; $name = $matches[2]
    $rec = Get-IconSetRecord -Prefix $prefix
    if ($null -eq $rec) {
        Throw-Cli "Icon set '$prefix' is not in resources/sources.json; add and review its license first." 3
    }
    $outDir = Get-Opt $o 'out' $script:LibraryDir
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    $svgPath = Join-Path $outDir "${prefix}__${name}.svg"
    $jsonPath = Join-Path $outDir "${prefix}__${name}.json"
    $url = "https://api.iconify.design/$prefix/$name.svg"
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("iconkit-fetch-{0}.svg" -f [Guid]::NewGuid().ToString('n'))
    try {
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            & $curl.Source '-sS' '-m' '30' '--url' $url '-o' $tmp 2>$null
            if ($LASTEXITCODE -ne 0) { Throw-Cli "Download failed (curl exit $LASTEXITCODE): $url" 6 }
        }
        else {
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 30
        }
        $bytes = [System.IO.File]::ReadAllBytes($tmp)
        if ($bytes.Length -gt 262144) { Throw-Cli 'Downloaded SVG is too large.' 3 }
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        $info = Get-IconKitSvgInfo -Text $text
        $sha = Get-Sha256Hex $bytes
    }
    finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }

    if (Test-Path -LiteralPath $svgPath) {
        $oldSha = Get-FileSha256 -Path $svgPath
        if ($oldSha -ne $sha -and -not (Test-Flag $o 'force')) {
            Throw-Cli "Library file exists with different content: $svgPath (use --force)." 3
        }
    }
    [System.IO.File]::WriteAllBytes($svgPath, $bytes)
    $sidecar = [ordered]@{
        id = "$prefix/$name"
        prefix = $prefix
        name = $name
        source = 'iconify'
        url = $url
        license = $rec.license
        spdx = $rec.spdx
        licenseUrl = $rec.licenseUrl
        width = $info.viewBoxWidth
        height = $info.viewBoxHeight
        sha256 = $sha
        bytes = $bytes.Length
        fetchedAt = (Get-Date).ToString('o')
        notes = $rec.notes
    }
    Write-JsonFile -Path $jsonPath -Object $sidecar
    if ($script:JsonMode) { Out-Json ([ordered]@{ id = "$prefix/$name"; svg = $svgPath; sidecar = $jsonPath; sha256 = $sha; license = $rec.license; spdx = $rec.spdx }) }
    else {
        Write-Info "Fetched $prefix/$name"
        Write-Info "  svg:     $svgPath"
        Write-Info "  license: $($rec.license) ($($rec.spdx))"
        Write-Info "  sha256:  $sha"
    }
}

function Invoke-Import {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'import requires an SVG path.' 2 }
    $src = $Parsed.Positional[0]
    if (-not (Test-Path -LiteralPath $src)) { Throw-Cli "File not found: $src" 3 }
    $item = Get-Item -LiteralPath $src -Force
    if ($item.Extension -ine '.svg') { Throw-Cli 'import only accepts .svg files.' 3 }
    $text = Read-IconKitSvgText -Path $item.FullName
    $info = Get-IconKitSvgInfo -Text $text
    $bytes = [System.IO.File]::ReadAllBytes($item.FullName)
    $sha = Get-Sha256Hex $bytes
    $base = Get-Opt $o 'id' ('local__' + $item.BaseName)
    if ($base -notmatch '^[A-Za-z0-9._-]+$') { Throw-Cli 'Invalid --id value.' 3 }
    $outDir = Get-Opt $o 'out' $script:LibraryDir
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    $dest = Join-Path $outDir "$base.svg"
    if ((Test-Path -LiteralPath $dest) -and (Test-Path -LiteralPath (Join-Path $outDir "$base.json"))) {
        $old = Read-JsonFile (Join-Path $outDir "$base.json")
        if ($old -and $old.sha256 -eq $sha) {
            Write-Info "Already imported: $dest"
            if ($script:JsonMode) { Out-Json ([ordered]@{ status = 'unchanged'; svg = $dest; sha256 = $sha }) }
            return
        }
        if (-not (Test-Flag $o 'force')) { Throw-Cli "Library file exists with different content: $dest (use --force)." 3 }
    }
    [System.IO.File]::WriteAllBytes($dest, $bytes)
    $sidecar = [ordered]@{
        id = $base; prefix = 'local'; name = $item.BaseName; source = 'local'
        url = $item.FullName; license = 'user-provided (not verified)'; spdx = 'NOASSERTION'
        licenseUrl = $null; width = $info.viewBoxWidth; height = $info.viewBoxHeight
        sha256 = $sha; bytes = $bytes.Length; fetchedAt = (Get-Date).ToString('o')
        notes = 'Local file; license must be verified by the user before redistribution.'
    }
    Write-JsonFile -Path (Join-Path $outDir "$base.json") -Object $sidecar
    if ($script:JsonMode) { Out-Json ([ordered]@{ status = 'imported'; svg = $dest; sidecar = (Join-Path $outDir "$base.json"); sha256 = $sha }) }
    else { Write-Info "Imported $($item.Name) -> $dest"; Write-Info "  sha256: $sha" }
}

function Invoke-Inspect {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'inspect requires a file path.' 2 }
    $path = $Parsed.Positional[0]
    if (-not (Test-Path -LiteralPath $path)) { Throw-Cli "File not found: $path" 3 }
    $item = Get-Item -LiteralPath $path -Force
    $sha = Get-FileSha256 -Path $item.FullName
    switch ($item.Extension.ToLowerInvariant()) {
        '.svg' {
            $text = Read-IconKitSvgText -Path $item.FullName
            $info = Get-IconKitSvgInfo -Text $text
            $sidecar = Join-Path $item.DirectoryName ($item.BaseName + '.json')
            $prov = Read-JsonFile -Path $sidecar
            $result = [ordered]@{
                type = 'svg'; path = $item.FullName; bytes = $item.Length; sha256 = $sha
                viewBox = "$($info.viewBoxX) $($info.viewBoxY) $($info.viewBoxWidth) $($info.viewBoxHeight)"
                width = $info.viewBoxWidth; height = $info.viewBoxHeight
                license = $(if ($prov) { $prov.license } else { $null })
                spdx = $(if ($prov) { $prov.spdx } else { $null })
                source = $(if ($prov) { $prov.source } else { $null })
                id = $(if ($prov) { $prov.id } else { $null })
            }
            if ($script:JsonMode) { Out-Json $result } else {
                Write-Info "SVG  $($item.FullName)"
                Write-Info "  size:    $($info.viewBoxWidth)x$($info.viewBoxHeight) (viewBox $($result.viewBox))"
                Write-Info "  sha256:  $sha"
                if ($prov) { Write-Info "  license: $($prov.license) ($($prov.spdx)), $($prov.source)" }
            }
        }
        '.ico' {
            $info = Get-IconKitIcoInfo -Path $item.FullName
            $result = [ordered]@{
                type = 'ico'; path = $item.FullName; bytes = $item.Length; sha256 = $sha
                frameCount = $info.frameCount
                frames = @($info.frames | ForEach-Object {
                    [ordered]@{ width = $_.width; height = $_.height; format = $_.format; bytes = $_.bytes } })
            }
            if ($script:JsonMode) { Out-Json $result } else {
                Write-Info "ICO  $($item.FullName)"
                Write-Info "  frames:  $($info.frameCount)"
                foreach ($f in $info.frames) { Write-Info ("    {0}x{1} {2} ({3} bytes)" -f $f.width, $f.height, $f.format, $f.bytes) }
                Write-Info "  sha256:  $sha"
            }
        }
        '.png' {
            $img = [System.Windows.Media.Imaging.BitmapImage]::new()
            $img.BeginInit(); $img.CacheOption = 'OnLoad'; $img.UriSource = [Uri]::new($item.FullName); $img.EndInit()
            $result = [ordered]@{ type = 'png'; path = $item.FullName; bytes = $item.Length; sha256 = $sha; width = $img.PixelWidth; height = $img.PixelHeight }
            if ($script:JsonMode) { Out-Json $result } else { Write-Info "PNG  $($item.FullName)"; Write-Info "  size: $($img.PixelWidth)x$($img.PixelHeight)"; Write-Info "  sha256: $sha" }
        }
        default { Throw-Cli "Unsupported file type '$($item.Extension)'. Use .svg, .ico or .png." 3 }
    }
}

function Invoke-Convert {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'convert requires an input .svg or .png.' 2 }
    $out = Get-Opt $o 'out'
    if (-not $out) { Throw-Cli 'convert requires --out <file.ico>.' 2 }
    $sizes = $script:DefaultSizes
    if ($o.ContainsKey('sizes')) {
        $sizes = @($o['sizes'] -split ',' | ForEach-Object { [int]$_.Trim() })
    }
    $color = Get-Opt $o 'color' '#000000'
    if ($color -notmatch '^#[0-9a-fA-F]{6}$') { Throw-Cli "--color must look like #RRGGBB (got '$color')." 2 }
    $input = $Parsed.Positional[0]
    if (-not (Test-Path -LiteralPath $input)) { Throw-Cli "File not found: $input" 3 }
    $item = Get-Item -LiteralPath $input -Force
    switch ($item.Extension.ToLowerInvariant()) {
        '.svg' { $bytes = ConvertTo-IconKitIco -Text (Read-IconKitSvgText -Path $item.FullName) -Sizes $sizes -Color $color }
        '.png' { $bytes = ConvertFrom-IconKitPngFile -Path $item.FullName -Sizes $sizes }
        default { Throw-Cli "convert accepts .svg or .png, not '$($item.Extension)'." 3 }
    }
    $fullOut = [System.IO.Path]::GetFullPath($out)
    $parent = Split-Path -Parent $fullOut
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    [System.IO.File]::WriteAllBytes($fullOut, $bytes)
    $sha = Get-Sha256Hex $bytes
    $icoInfo = Get-IconKitIcoInfo -Path $fullOut
    $result = [ordered]@{
        output = $fullOut; input = $item.FullName; bytes = $bytes.Length; sha256 = $sha
        sizes = @($icoInfo.frames | ForEach-Object { $_.width }); frames = $icoInfo.frameCount
    }
    if ($script:JsonMode) { Out-Json $result } else {
        Write-Info "Wrote $fullOut"
        Write-Info "  sizes:  $(($result.sizes) -join ', ')"
        Write-Info "  bytes:  $($bytes.Length)"
        Write-Info "  sha256: $sha"
    }
}

function Invoke-Set {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'set requires a folder path.' 2 }
    $iconRef = Get-Opt $o 'icon'
    if (-not $iconRef) { Throw-Cli 'set requires --icon <prefix/name | file.svg | file.png | file.ico>.' 2 }
    $folder = Assert-SafeFolder -Path $Parsed.Positional[0] -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
    $stateRoot = Get-Opt $o 'state' $script:DefaultStateDir
    $sizes = $script:DefaultSizes
    if ($o.ContainsKey('sizes')) { $sizes = @($o['sizes'] -split ',' | ForEach-Object { [int]$_.Trim() }) }
    $color = Get-Opt $o 'color' '#000000'
    $index = if ($o.ContainsKey('index')) { [int]$o['index'] } else { 0 }
    $copyIcon = -not (Test-Flag $o 'link-library')
    $dryRun = Test-Flag $o 'dry-run'

    $resolved = Resolve-IconSource -Ref $iconRef -Sizes $sizes -Color $color -StateRoot $stateRoot -DryRun:$dryRun
    $custom = ($resolved.Kind -eq 'png') -or (Test-Flag $o 'custom')
    $res = Install-FolderIcon -Folder $folder -IconPath $resolved.Ico -Index $index `
        -CopyIcon $copyIcon -DryRun $dryRun -StateRoot $stateRoot -Custom:$custom -Force:(Test-Flag $o 'force') -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
    if ($script:JsonMode) { Out-Json $res } else {
        if ($dryRun) {
            Write-Info "DRY-RUN $($res.folder)"
            Write-Info "  would set IconResource=$($res.iconResource)"
            Write-Info "  desktop.ini exists: $(-not $res.wouldCreateDesktopIni); copy icon: $($res.copyIcon)"
        }
        else {
            Write-Info "Applied icon to $($res.folder)"
            Write-Info "  IconResource=$($res.iconResource)"
            Write-Info "  desktop.ini: $($res.desktopIni)"
            Write-Info "  backup created: $($res.backupCreated)"
        }
    }
}

function Invoke-Apply {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'apply requires a root folder.' 2 }
    $themeRef = Get-Opt $o 'theme'
    if (-not $themeRef) { Throw-Cli 'apply requires --theme <name|path>.' 2 }
    $root = Assert-SafeFolder -Path $Parsed.Positional[0] -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
    $themePath = $themeRef
    if (-not (Test-Path -LiteralPath $themePath)) {
        $themePath = Join-Path $script:ThemesDir "$themeRef.json"
    }
    if (-not (Test-Path -LiteralPath $themePath)) { Throw-Cli "Theme not found: $themeRef" 3 }
    $theme = Read-JsonFile -Path $themePath
    if ($null -eq $theme -or $null -eq $theme.PSObject.Properties['rules']) { Throw-Cli "Theme file is invalid: $themePath" 3 }
    $themeDir = Split-Path -Parent ([System.IO.Path]::GetFullPath($themePath))
    $themeAssetDir = Join-Path $themeDir ([System.IO.Path]::GetFileNameWithoutExtension($themePath))
    if (-not (Test-Path -LiteralPath $themeAssetDir)) { $themeAssetDir = $themeDir }
    $stateRoot = Get-Opt $o 'state' $script:DefaultStateDir
    $dryRun = Test-Flag $o 'dry-run'
    $force = Test-Flag $o 'force'
    $copyIcon = -not (Test-Flag $o 'link-library')
    $recursive = Test-Flag $o 'recursive'
    $color = Get-Opt $o 'color' '#000000'
    $sizes = $script:DefaultSizes
    if ($o.ContainsKey('sizes')) { $sizes = @($o['sizes'] -split ',' | ForEach-Object { [int]$_.Trim() }) }

    $targets = New-Object 'System.Collections.Generic.List[object]'
    $pending = New-Object 'System.Collections.Generic.Queue[object]'
    $pending.Enqueue([pscustomobject]@{ Path = $root; Depth = 0 })
    while ($pending.Count -gt 0) {
        $cur = $pending.Dequeue()
        $childDirs = @()
        try {
            $childDirs = @([System.IO.Directory]::GetDirectories((ConvertTo-ExtendedPath $cur.Path)) |
                Sort-Object { [System.IO.Path]::GetFileName($_) })
        }
        catch {
            Throw-Cli "Cannot enumerate folder '$($cur.Path)': $($_.Exception.Message)" 5
        }
        foreach ($d in $childDirs) {
            $name = [System.IO.Path]::GetFileName($d)
            $attrs = [System.IO.File]::GetAttributes($d)
            if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if (($attrs -band [System.IO.FileAttributes]::Hidden) -ne 0) { continue }
            if ($name.StartsWith('.')) { continue }
            $childPath = Join-Path $cur.Path $name
            $targets.Add([pscustomobject]@{ Item = [pscustomobject]@{ FullName = $childPath; Name = $name }; Depth = $cur.Depth + 1 })
            if ($targets.Count -gt 500) { Throw-Cli 'apply refuses to touch more than 500 folders in one run.' 4 }
            if ($recursive) { $pending.Enqueue([pscustomobject]@{ Path = $childPath; Depth = $cur.Depth + 1 }) }
        }
    }

    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($t in $targets) {
        $folder = $t.Item.FullName
        $rule = $null
        foreach ($r in $theme.rules) {
            if ($folder -and $t.Item.Name -like $r.match) { $rule = $r; break }
        }
        if ($null -eq $rule) {
            $results.Add([pscustomobject]@{ folder = $folder; status = 'unmatched' }); continue
        }
        $marker = $null
        $markerPath = Join-Path $folder '.iconkit.json'
        $markerPresent = [System.IO.File]::Exists((ConvertTo-ExtendedPath $markerPath))
        try {
            $marker = Read-JsonFile -Path $markerPath
        }
        catch {
            $results.Add([pscustomobject]@{
                folder = $folder; status = 'error'
                error = "Cannot read .iconkit.json marker: $($_.Exception.Message)"
            })
            continue
        }
        if ($markerPresent -and
            (-not ($marker -is [pscustomobject]) -or $null -eq $marker.PSObject.Properties['custom'])) {
            $results.Add([pscustomobject]@{
                folder = $folder; status = 'error'
                error = 'Marker .iconkit.json exists but has no manageable schema (missing custom flag); left untouched.'
            })
            continue
        }
        if ($marker -and $marker.custom -eq $true -and -not $force) {
            $results.Add([pscustomobject]@{ folder = $folder; status = 'skipped-custom' }); continue
        }
        $iniText = ''
        try {
            $iniText = (Read-DesktopIni -Folder $folder).Text
        }
        catch {
            $results.Add([pscustomobject]@{
                folder = $folder; status = 'error'
                error = "Cannot read desktop.ini: $($_.Exception.Message)"
            })
            continue
        }
        $existingIcon = Get-IniValue -Text $iniText -Section '.ShellClassInfo' -Key 'IconResource'
        if (-not $existingIcon) { $existingIcon = Get-IniValue -Text $iniText -Section '.ShellClassInfo' -Key 'IconFile' }
        if ($existingIcon -and -not $marker -and -not $force) {
            $results.Add([pscustomobject]@{ folder = $folder; status = 'skipped-personalized' }); continue
        }
        try {
            if ($dryRun) {
                $results.Add([pscustomobject]@{
                    folder = $folder; status = 'would-apply'; icon = $rule.icon; rule = $rule.match
                })
                continue
            }
            $ruleColor = $color
            if ($rule.PSObject.Properties['color'] -and $rule.color -match '^#[0-9a-fA-F]{6}$') { $ruleColor = $rule.color }
            $ruleIcon = [string]$rule.icon
            if ($ruleIcon -notmatch '^[a-z0-9-]+/[a-z0-9-]+$' -and -not [System.IO.Path]::IsPathRooted($ruleIcon)) {
                $candidate = Join-Path $themeAssetDir $ruleIcon
                if (Test-Path -LiteralPath $candidate) { $ruleIcon = (Get-Item -LiteralPath $candidate -Force).FullName }
            }
            $resolved = Resolve-IconSource -Ref $ruleIcon -Sizes $sizes -Color $ruleColor -StateRoot $stateRoot
            $res = Install-FolderIcon -Folder $folder -IconPath $resolved.Ico -Index 0 `
                -CopyIcon $copyIcon -DryRun $false -StateRoot $stateRoot -Force:$force -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
            $results.Add([pscustomobject]@{ folder = $folder; status = $res.status; icon = $rule.icon; rule = $rule.match })
        }
        catch {
            $results.Add([pscustomobject]@{ folder = $folder; status = 'error'; error = $_.Exception.Message })
        }
    }

    $errorCount = @($results | Where-Object { $_.status -eq 'error' }).Count
    if ($script:JsonMode) {
        Out-Json ([ordered]@{ theme = $theme.id; root = $root; dryRun = $dryRun; errorCount = $errorCount; results = $results })
    }
    else {
        Write-Info "Theme: $($theme.id)  root: $root  dry-run: $dryRun"
        foreach ($r in $results) {
            $extra = if ($r.PSObject.Properties['icon']) { " -> $($r.icon)" } elseif ($r.PSObject.Properties['error']) { " ($($r.error))" } else { '' }
            Write-Info ("  {0,-22} {1}{2}" -f $r.status, $r.folder, $extra)
        }
        $applied = @($results | Where-Object { $_.status -eq 'applied' -or $_.status -eq 'would-apply' }).Count
        Write-Info "Matched and applied: $applied of $($targets.Count)"
        if ($errorCount -gt 0) { Write-Warn "$errorCount folder(s) failed; see per-folder errors above." }
    }
    if ($errorCount -gt 0) {
        Throw-Cli "apply finished with $errorCount error(s); per-folder results are listed above." 5
    }
}

function Invoke-Restore {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'restore requires at least one folder path.' 2 }
    $stateRoot = Get-Opt $o 'state' $script:DefaultStateDir
    $dryRun = Test-Flag $o 'dry-run'
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($p in $Parsed.Positional) {
        $folder = Assert-SafeFolder -Path $p -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
        $results.Add((Restore-FirstBackup -Folder $folder -StateRoot $stateRoot -DryRun $dryRun))
    }
    if ($script:JsonMode) { Out-Json ([ordered]@{ dryRun = $dryRun; results = $results }) }
    else {
        foreach ($r in $results) { Write-Info ("  {0,-14} {1}" -f $r.status, $r.folder) }
    }
}

function Invoke-Undo {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'undo requires at least one folder path.' 2 }
    $stateRoot = Get-Opt $o 'state' $script:DefaultStateDir
    $dryRun = Test-Flag $o 'dry-run'
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($p in $Parsed.Positional) {
        $folder = Assert-SafeFolder -Path $p -AllowUserPath:(Test-Flag $o 'unsafe-user-path')
        $snapshots = @(Get-HistorySnapshots -Folder $folder -StateRoot $stateRoot)
        if ($snapshots.Count -gt 0) {
            $results.Add((Restore-HistorySnapshot -Folder $folder -StateRoot $stateRoot -SnapshotDir $snapshots[0].FullName -DryRun $dryRun))
        }
        else {
            $results.Add((Restore-FirstBackup -Folder $folder -StateRoot $stateRoot -DryRun $dryRun))
        }
    }
    if ($script:JsonMode) { Out-Json ([ordered]@{ dryRun = $dryRun; results = $results }) }
    else {
        foreach ($r in $results) {
            $extra = if ($r.PSObject.Properties['remainingHistory']) { " (remaining history: $($r.remainingHistory))" } else { '' }
            Write-Info ("  {0,-14} {1}{2}" -f $r.status, $r.folder, $extra)
        }
    }
}

function Get-LibraryItems {
    param([string]$LibraryDir = $script:LibraryDir)
    if (-not (Test-Path -LiteralPath $LibraryDir)) { return @() }
    Get-ChildItem -LiteralPath $LibraryDir -Filter '*.svg' -File |
        ForEach-Object {
            $prov = Read-JsonFile -Path (Join-Path $_.DirectoryName ($_.BaseName + '.json'))
            [pscustomobject]@{
                id = $(if ($prov) { $prov.id } else { $_.BaseName })
                file = $_.FullName
                source = $(if ($prov) { $prov.source } else { $null })
                license = $(if ($prov) { $prov.license } else { $null })
                spdx = $(if ($prov) { $prov.spdx } else { $null })
                sha256 = $(if ($prov) { $prov.sha256 } else { $null })
            }
        }
}
function Invoke-List {
    param($Parsed)
    $lib = Get-Opt $Parsed.Options 'library' $script:LibraryDir
    $items = @(Get-LibraryItems -LibraryDir $lib)
    if ($script:JsonMode) { Out-Json ([ordered]@{ count = $items.Count; icons = $items }) }
    else {
        if ($items.Count -eq 0) { Write-Info 'Library is empty.'; return }
        foreach ($i in $items) { Write-Info ("{0}  [{1}]  {2}" -f $i.id, $i.spdx, $i.file) }
    }
}
function Invoke-Search {
    param($Parsed)
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'search requires a term.' 2 }
    $term = $Parsed.Positional[0]
    $lib = Get-Opt $Parsed.Options 'library' $script:LibraryDir
    $items = @(Get-LibraryItems -LibraryDir $lib | Where-Object { $_.id -like "*$term*" -or $_.file -like "*$term*" })
    if ($script:JsonMode) { Out-Json ([ordered]@{ term = $term; count = $items.Count; icons = $items }) }
    else {
        if ($items.Count -eq 0) { Write-Info "No library icons match '$term'."; return }
        foreach ($i in $items) { Write-Info $i.id }
    }
}

# ---------------------------------------------------------------- theme tools
$script:ThemeKinds = @('style', 'semantic', 'custom-override', 'filetype')

function Get-ObjectProp {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Test-IconKitNonLocalPath {
    param([AllowNull()][string]$Path)
    if ($null -eq $Path) { return $false }
    $p = $Path.Trim()
    return ($p.StartsWith('\\') -or $p.StartsWith('//'))
}

# Drive/attribute probes used by the local-path policy. The ICONKIT_MOCK_*
# environment overrides exist for inert tests and may only make checks stricter:
# a mocked drive type is honored only when it is NOT 'Fixed', and the reparse
# mock only reports ReparsePoint for one exact path. They can never widen access.
function Get-IconKitDriveType {
    param([string]$Root)
    $mock = $env:ICONKIT_MOCK_DRIVE_TYPE
    if ($mock -and $mock -ne 'Fixed') { return $mock }
    try { return ([string][IO.DriveInfo]::new($Root).DriveType) } catch { return 'Unknown' }
}

function Get-IconKitItemAttributes {
    param([string]$Path)
    # Returns $null when attributes cannot be determined (indeterminate), so
    # callers can fail closed instead of treating an unreadable existing item
    # as a safe plain file. Mocks only ever make checks stricter.
    $mockReparse = $env:ICONKIT_MOCK_REPARSE_PATH
    if ($mockReparse -and ([string]$Path).Equals($mockReparse, [StringComparison]::OrdinalIgnoreCase)) {
        return [IO.FileAttributes]::ReparsePoint
    }
    $mockFail = $env:ICONKIT_MOCK_ATTRS_FAIL_PATH
    if ($mockFail -and ([string]$Path).Equals($mockFail, [StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }
    try { return (Get-Item -LiteralPath $Path -Force).Attributes } catch { return $null }
}

function Test-IconKitPathExists {
    param([string]$Path)
    if ($env:ICONKIT_COLLECT_PROBES -eq '1') { $script:IconKitProbeLog.Add($Path) }
    return (Test-Path -LiteralPath $Path)
}

function Get-IconKitReparsePoint {
    param([string]$Path)
    # Top-down inspection: verify the drive root, then each path component in
    # order. A component is only probed after every ancestor above it has been
    # verified non-reparse, so existence probes never traverse an unverified
    # link. Stops at the first missing component (nothing deeper can exist).
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if (-not $root) { return $full }
    $chain = New-Object 'System.Collections.Generic.List[string]'
    $chain.Add($root)
    $acc = $root
    foreach ($seg in @($full.Substring($root.Length) -split '[\\/]' | Where-Object { $_ -ne '' })) {
        $acc = Join-Path $acc $seg
        $chain.Add($acc)
    }
    foreach ($p in $chain) {
        if (-not (Test-IconKitPathExists -Path $p)) { return $null }
        $attrs = Get-IconKitItemAttributes -Path $p
        if ($null -eq $attrs) { return $p }
        if (($attrs -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $p }
    }
    return $null
}

function Assert-IconKitLocalPathSafe {
    param([string]$Path, [string]$What = 'path')
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if (-not $root -or $root.StartsWith('\\') -or $root.StartsWith('//')) {
        Throw-Cli "$What must be a local fixed-drive path; refusing non-local path." 3
    }
    $driveType = Get-IconKitDriveType -Root $root
    if ($driveType -ne 'Fixed') {
        Throw-Cli "$What is on a '$driveType' drive; only fixed local drives are allowed." 3
    }
    $reparse = Get-IconKitReparsePoint -Path $full
    if ($null -ne $reparse) { Throw-Cli "$What contains a reparse point ('$reparse'); refusing redirected path." 3 }
    return $full
}

function Assert-IconKitWriteTarget {
    param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][string]$Path, [string]$What = 'file')
    # Per-write guard: the target must resolve inside the already-verified
    # directory, stay on a fixed local drive, and not be an existing reparse
    # point. The containing directory's ancestry was verified before creation;
    # this check guards the leaf itself so a pre-planted link is never written
    # through. Returns the normalized target path.
    $dirFull = [IO.Path]::GetFullPath($Directory).TrimEnd('\')
    $fileFull = [IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $fileFull
    if (-not $parent -or [IO.Path]::GetFullPath($parent).TrimEnd('\') -ne $dirFull) {
        Throw-Cli "$What target escapes the verified output directory." 3
    }
    $root = [IO.Path]::GetPathRoot($fileFull)
    if (-not $root -or $root.StartsWith('\\') -or $root.StartsWith('//')) {
        Throw-Cli "$What target must be a local fixed-drive path." 3
    }
    if ((Get-IconKitDriveType -Root $root) -ne 'Fixed') {
        Throw-Cli "$What target is on a non-fixed drive; refusing write." 3
    }
    if (Test-IconKitPathExists -Path $fileFull) {
        $attrs = Get-IconKitItemAttributes -Path $fileFull
        if ($null -eq $attrs) {
            Throw-Cli "$What target exists but its attributes cannot be verified; refusing to write." 3
        }
        if (($attrs -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            Throw-Cli "$What target is a reparse point; refusing to write through it." 3
        }
    }
    return $fileFull
}

function Resolve-ThemeFile {
    param([string]$Ref)
    if (Test-IconKitNonLocalPath -Path $Ref) { Throw-Cli 'Theme path must be local; refusing a non-local (UNC) path.' 3 }
    # Trusted-root check runs before any bare existence probe: the path policy
    # inspects ancestors top-down, then the leaf probe happens only after.
    $refFull = Assert-IconKitLocalPathSafe -Path $Ref -What 'Theme path'
    if (Test-IconKitPathExists -Path $refFull) { return $refFull }
    $candidate = Join-Path $script:ThemesDir "$Ref.json"
    $candFull = Assert-IconKitLocalPathSafe -Path $candidate -What 'Theme path'
    if (-not (Test-IconKitPathExists -Path $candFull)) { Throw-Cli "Theme not found: $Ref" 3 }
    return $candFull
}

function Get-ThemeAssetDir {
    param([string]$ThemePath)
    $dir = Split-Path -Parent $ThemePath
    $candidate = Join-Path $dir ([System.IO.Path]::GetFileNameWithoutExtension($ThemePath))
    $candFull = Assert-IconKitLocalPathSafe -Path $candidate -What 'Theme asset dir'
    if (Test-IconKitPathExists -Path $candFull) {
        $item = Get-Item -LiteralPath $candFull -Force
        if ($item.PSIsContainer) { return $candFull }
    }
    return $dir
}

function Resolve-ThemeIconFile {
    param([string]$Ref, [string]$ThemeAssetDir)
    if (Test-IconKitNonLocalPath -Path $Ref) { Throw-Cli 'Theme icon must be a library id or a local path; refusing a non-local (UNC) path.' 3 }
    if ($Ref -match '^([a-z0-9-]+)/([a-z0-9-]+)$') {
        $svg = Join-Path $script:LibraryDir ("{0}__{1}.svg" -f $matches[1], $matches[2])
        $svgFull = Assert-IconKitLocalPathSafe -Path $svg -What 'Theme icon'
        if (-not (Test-IconKitPathExists -Path $svgFull)) {
            Throw-Cli "Icon '$Ref' is not in the library. Run: iconkit.ps1 fetch $Ref" 3
        }
        return $svgFull
    }
    if ([System.IO.Path]::IsPathRooted($Ref)) { $candidate = $Ref }
    else { $candidate = Join-Path $ThemeAssetDir $Ref }
    $candFull = Assert-IconKitLocalPathSafe -Path $candidate -What 'Theme icon'
    if (-not (Test-IconKitPathExists -Path $candFull)) { Throw-Cli "Theme icon not found: $Ref" 3 }
    return $candFull
}

function Get-ThemeEntries {
    param($Theme)
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $extProp = $Theme.PSObject.Properties['extensions']
    if ($null -ne $extProp -and $null -ne $extProp.Value) {
        foreach ($p in $extProp.Value.PSObject.Properties) {
            $e = $p.Value
            $entries.Add([pscustomobject]@{
                group = 'file'; key = $p.Name
                label = $(if ($null -ne (Get-ObjectProp $e 'label')) { [string](Get-ObjectProp $e 'label') } else { $p.Name })
                icon = (Get-ObjectProp $e 'icon')
                color = (Get-ObjectProp $e 'color')
            })
        }
    }
    $dirProp = $Theme.PSObject.Properties['directories']
    if ($null -ne $dirProp -and $null -ne $dirProp.Value) {
        foreach ($p in $dirProp.Value.PSObject.Properties) {
            $e = $p.Value
            $entries.Add([pscustomobject]@{
                group = 'directory'; key = $p.Name
                label = $(if ($null -ne (Get-ObjectProp $e 'label')) { [string](Get-ObjectProp $e 'label') } else { $p.Name })
                icon = (Get-ObjectProp $e 'icon')
                color = (Get-ObjectProp $e 'color')
            })
        }
    }
    $ruleProp = $Theme.PSObject.Properties['rules']
    if ($null -ne $ruleProp -and $null -ne $ruleProp.Value) {
        foreach ($r in $ruleProp.Value) {
            $entries.Add([pscustomobject]@{
                group = 'folder'; key = [string](Get-ObjectProp $r 'match')
                label = [string](Get-ObjectProp $r 'match')
                icon = (Get-ObjectProp $r 'icon')
                color = (Get-ObjectProp $r 'color')
            })
        }
    }
    return $entries
}

function Test-ThemeFile {
    param([string]$Path)
    $errors = New-Object 'System.Collections.Generic.List[string]'
    $warnings = New-Object 'System.Collections.Generic.List[string]'
    $theme = $null
    $parseFailed = $false
    $rootArray = $false
    try {
        $rawText = [System.IO.File]::ReadAllText((ConvertTo-ExtendedPath $Path), [System.Text.Encoding]::UTF8)
        $probe = ($rawText -replace '^\uFEFF', '').TrimStart()
        if ($probe.StartsWith('[')) { $rootArray = $true }
        else { $theme = $rawText | ConvertFrom-Json }
    }
    catch { $parseFailed = $true; $errors.Add("Cannot parse theme JSON: $($_.Exception.Message)") }
    $entries = @()
    $assetDir = $null
    $themeIsObject = ($null -ne $theme -and $theme.GetType().Name -eq 'PSCustomObject')
    if ($rootArray) { $errors.Add('theme JSON root must be an object, not an array.') }
    elseif (-not $parseFailed) {
        if ($null -eq $theme) { $errors.Add('theme JSON is null or empty; expected an object.') }
        elseif (-not $themeIsObject) { $errors.Add("theme JSON must be an object (got '$($theme.GetType().Name)').") }
    }
    if ($themeIsObject) {
        $sv = Get-ObjectProp $theme 'schemaVersion'
        if ($sv -ne 1) { $errors.Add("schemaVersion must be 1 (got '$sv').") }
        $id = Get-ObjectProp $theme 'id'
        if ($null -eq $id -or [string]$id -notmatch '^[a-z0-9-]+$') { $errors.Add("id must match ^[a-z0-9-]+$ (got '$id').") }
        $kind = Get-ObjectProp $theme 'kind'
        if ($script:ThemeKinds -notcontains [string]$kind) {
            $errors.Add("kind must be one of: $($script:ThemeKinds -join ', ') (got '$kind').")
        }
        if ([string]$kind -eq 'filetype') {
            $extProp = $theme.PSObject.Properties['extensions']
            if ($null -eq $extProp -or $null -eq $extProp.Value -or $extProp.Value -isnot [pscustomobject]) {
                $errors.Add('filetype theme requires a non-empty "extensions" object.')
            }
            else {
                if (@($extProp.Value.PSObject.Properties).Count -eq 0) {
                    $errors.Add('filetype theme "extensions" must define at least one extension.')
                }
                foreach ($p in $extProp.Value.PSObject.Properties) {
                    if ($p.Name -cnotmatch '^\.[a-z0-9]+$') { $errors.Add("extension key '$($p.Name)' must look like .ext") }
                }
            }
            $dirProp = $theme.PSObject.Properties['directories']
            if ($null -eq $dirProp) { $warnings.Add('filetype theme has no "directories" section; folder icons will be unmapped.') }
        }
        elseif ($null -eq (Get-ObjectProp $theme 'rules') -or
                (Get-ObjectProp $theme 'rules') -is [string]) {
            $errors.Add("theme of kind '$kind' requires a 'rules' array.")
        }
        if ($null -eq (Get-ObjectProp $theme 'name')) { $warnings.Add('theme has no display "name".') }
        $assetDir = Get-ThemeAssetDir -ThemePath $Path
        $entries = @(Get-ThemeEntries -Theme $theme)
        if ($entries.Count -eq 0) { $errors.Add('theme defines no icons (no extensions, directories, or rules).') }
        foreach ($en in $entries) {
            $icon = $en.icon
            if ($null -eq $icon -or [string]::IsNullOrWhiteSpace([string]$icon)) {
                $errors.Add("entry '$($en.group)/$($en.key)' has no icon."); continue
            }
            $iconPath = $null
            try { $iconPath = Resolve-ThemeIconFile -Ref ([string]$icon) -ThemeAssetDir $assetDir }
            catch { $errors.Add("entry '$($en.group)/$($en.key)': $($_.Exception.Message)"); continue }
            $ext = [IO.Path]::GetExtension($iconPath).ToLowerInvariant()
            if ($ext -eq '.svg') {
                try {
                    $null = Test-IconKitSvgSafe -Text (Read-IconKitSvgText -Path $iconPath)
                }
                catch { $errors.Add("entry '$($en.group)/$($en.key)' icon fails SVG validation: $($_.Exception.Message)") }
            }
            elseif ($ext -eq '.ico') {
                try { $null = Get-IconKitIcoInfo -Path $iconPath }
                catch { $errors.Add("entry '$($en.group)/$($en.key)' icon fails ICO validation: $($_.Exception.Message)") }
            }
            elseif ($ext -ne '.png') {
                $errors.Add("entry '$($en.group)/$($en.key)' icon type '$ext' is not supported (use .svg, .ico, .png).")
            }
            if ($en.color -and [string]$en.color -notmatch '^#[0-9a-fA-F]{6}$') {
                $warnings.Add("entry '$($en.group)/$($en.key)' color '$($en.color)' is not #RRGGBB; it will be ignored.")
            }
        }
    }
    return [pscustomobject]@{
        ok = ($errors.Count -eq 0); path = $Path; theme = $theme; entries = $entries
        errors = @($errors); warnings = @($warnings)
    }
}

function ConvertTo-ShareableMessage {
    param([AllowNull()][string]$Text)
    if ($null -eq $Text) { return $Text }
    $t = [string]$Text
    $t = $t -replace '\\\\[^\r\n]+', '[network-path]'
    $t = $t -replace '[A-Za-z]:\\[^\r\n]+', '[local-path]'
    return $t
}

function ConvertTo-ThemeKeyFile {
    param([string]$Text)
    $clean = ($Text.ToLowerInvariant() -replace '[^a-z0-9.]+', '_').Trim('_')
    if ([string]::IsNullOrEmpty($clean)) { $clean = 'item' }
    return $clean
}

function Write-ThemePreviewHtml {
    param([string]$OutFile, [string]$VerifiedDir, [string]$ThemeName, [object[]]$Entries, [int[]]$Sizes)
    $sb = New-Object System.Text.StringBuilder
    $null = $sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">')
    $null = $sb.AppendLine('<title>' + [System.Net.WebUtility]::HtmlEncode($ThemeName) + ' preview</title>')
    $null = $sb.AppendLine('<style>body{font-family:Segoe UI,Arial,sans-serif;margin:16px;background:#fff;color:#222}table{border-collapse:collapse}td,th{border:1px solid #ddd;padding:6px 10px;text-align:center}th{background:#f5f5f5}.k{color:#666;font-size:12px}.z{image-rendering:pixelated}</style>')
    $null = $sb.AppendLine('</head><body>')
    $null = $sb.AppendLine('<h2>' + [System.Net.WebUtility]::HtmlEncode($ThemeName) + '</h2>')
    $null = $sb.AppendLine('<p>Offline preview generated by IconKit <code>theme preview</code>. Sizes: ' + ($Sizes -join 'px, ') + 'px.</p>')
    $null = $sb.AppendLine('<table><tr><th>Entry</th><th>Key</th>' + (($Sizes | ForEach-Object { "<th>$_ px</th>" }) -join '') + '<th>Zoom</th></tr>')
    foreach ($en in $Entries) {
        $null = $sb.AppendLine('<tr><td>' + [System.Net.WebUtility]::HtmlEncode([string]$en.label) + '</td><td class="k">' + [System.Net.WebUtility]::HtmlEncode([string]$en.key) + '</td>')
        foreach ($s in $Sizes) {
            $png = $en.pngs[[string]$s]
            if ($png) {
                $null = $sb.AppendLine('<td><img src="' + $png + '" width="' + $s + '" height="' + $s + '" style="image-rendering:pixelated"></td>')
            }
            else { $null = $sb.AppendLine('<td>-</td>') }
        }
        $zoomPng = $null; $zoomSize = 0
        foreach ($s in $Sizes) { if ($en.pngs[[string]$s] -and $s -ge 16) { $zoomPng = $en.pngs[[string]$s]; $zoomSize = $s; break } }
        if ($zoomPng) {
            $null = $sb.AppendLine('<td><img class="z" src="' + $zoomPng + '" width="' + ($zoomSize * 4) + '" height="' + ($zoomSize * 4) + '" style="image-rendering:pixelated"></td>')
        }
        else { $null = $sb.AppendLine('<td>-</td>') }
        $null = $sb.AppendLine('</tr>')
    }
    $null = $sb.AppendLine('</table></body></html>')
    $OutFile = Assert-IconKitWriteTarget -Directory $VerifiedDir -Path $OutFile -What 'Preview HTML'
    [System.IO.File]::WriteAllText($OutFile, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
}

function Invoke-Theme {
    param($Parsed)
    $o = $Parsed.Options
    if ($Parsed.Positional.Count -lt 1) { Throw-Cli 'theme requires a subcommand: validate or preview.' 2 }
    $action = $Parsed.Positional[0].ToLowerInvariant()
    if ($action -notin @('validate', 'preview')) { Throw-Cli "Unknown theme subcommand '$action'. Use validate or preview." 2 }
    if ($Parsed.Positional.Count -lt 2) { Throw-Cli "theme $action requires a theme name or path." 2 }
    $themePath = Resolve-ThemeFile -Ref $Parsed.Positional[1]
    $check = Test-ThemeFile -Path $themePath

    if ($action -eq 'validate') {
        $counts = [ordered]@{
            file = @($check.entries | Where-Object { $_.group -eq 'file' }).Count
            directory = @($check.entries | Where-Object { $_.group -eq 'directory' }).Count
            folder = @($check.entries | Where-Object { $_.group -eq 'folder' }).Count
        }
        $result = [ordered]@{
            ok = $check.ok; theme = $themePath; kind = (Get-ObjectProp $check.theme 'kind')
            id = (Get-ObjectProp $check.theme 'id'); counts = $counts
            entries = $check.entries.Count; errors = $check.errors; warnings = $check.warnings
        }
        if ($script:JsonMode) { Out-Json $result }
        else {
            if ($check.ok) { Write-Info "OK: $($result.id) ($($result.kind)) - $($check.entries.Count) entries." }
            foreach ($w in $check.warnings) { Write-Warn $w }
            foreach ($e in $check.errors) { Write-Fail $e }
        }
        if (-not $check.ok) { Throw-Cli "Theme validation failed for $themePath." 3 }
        return
    }

    # preview
    if (-not $check.ok) {
        if ($script:JsonMode) {
            Out-Json ([ordered]@{ ok = $false; theme = $themePath; errors = $check.errors; warnings = $check.warnings })
        }
        else {
            foreach ($e in $check.errors) { Write-Fail $e }
            foreach ($w in $check.warnings) { Write-Warn $w }
        }
        Throw-Cli "Theme validation failed for $themePath; fix errors before preview." 3
    }
    $sizes = @(16, 32)
    if ($o.ContainsKey('sizes')) {
        $sizes = @($o['sizes'] -split ',' | ForEach-Object { [int]$_.Trim() })
    }
    foreach ($s in $sizes) { if ($s -lt 1 -or $s -gt 256) { Throw-Cli "Preview size must be 1-256 (got $s)." 2 } }
    $color = Get-Opt $o 'color' '#000000'
    if ($color -notmatch '^#[0-9a-fA-F]{6}$') { Throw-Cli "--color must look like #RRGGBB (got '$color')." 2 }
    $extFilter = $null
    if ($o.ContainsKey('ext')) { $extFilter = '.' + ($o['ext'] -replace '^\.', '').ToLowerInvariant() }
    $query = Get-Opt $o 'query'
    $themeKind = [string](Get-ObjectProp $check.theme 'kind')
    if ($null -ne $extFilter -and $themeKind -ne 'filetype') {
        Throw-Cli "--ext only applies to filetype themes (this theme is '$themeKind')." 2
    }

    $entries = @($check.entries | Where-Object {
        ($null -eq $extFilter -or ($_.group -eq 'file' -and $_.key -eq $extFilter)) -and
        ($null -eq $query -or
            ([string]$_.key -like "*$query*" -or [string]$_.label -like "*$query*" -or [string]$_.icon -like "*$query*"))
    })
    if ($entries.Count -eq 0) { Throw-Cli 'No theme entries match the given filters.' 3 }

    $outDir = Get-Opt $o 'out'
    if (-not $outDir) {
        $outDir = Join-Path ([IO.Path]::GetTempPath()) ("IconKit-ThemePreview-" + (Get-ObjectProp $check.theme 'id') + "-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    }
    if (Test-IconKitNonLocalPath -Path $outDir) { Throw-Cli 'Preview --out must be a local directory; refusing a non-local (UNC) path.' 3 }
    # Preflight: verify the target's ancestry before probing it, refuse a
    # non-directory, create it, then re-verify the freshly created directory
    # before any PNG/manifest/HTML bytes are written.
    $outDir = Assert-IconKitLocalPathSafe -Path $outDir -What 'Preview output'
    if (Test-IconKitPathExists -Path $outDir) {
        $outItem = Get-Item -LiteralPath $outDir -Force
        if (-not $outItem.PSIsContainer) { Throw-Cli "Preview --out exists and is not a directory: $outDir" 3 }
    }
    $null = New-Item -ItemType Directory -Path $outDir -Force
    $outDir = Assert-IconKitLocalPathSafe -Path $outDir -What 'Preview output'

    $assetDir = Get-ThemeAssetDir -ThemePath $themePath
    $renderCache = @{}
    $usedBaseNames = @{}
    $results = New-Object 'System.Collections.Generic.List[object]'
    $skipped = New-Object 'System.Collections.Generic.List[string]'
    foreach ($en in $entries) {
        $iconPath = $null
        try { $iconPath = Resolve-ThemeIconFile -Ref ([string]$en.icon) -ThemeAssetDir $assetDir }
        catch { $skipped.Add("$($en.group)/$($en.key): $($_.Exception.Message)"); continue }
        $ext = [IO.Path]::GetExtension($iconPath).ToLowerInvariant()
        if ($ext -ne '.svg') { $skipped.Add("$($en.group)/$($en.key): preview renders SVG icons only ($ext skipped)"); continue }
        $entryColor = $color
        if ($en.color -and [string]$en.color -match '^#[0-9a-fA-F]{6}$') { $entryColor = [string]$en.color }
        $text = Read-IconKitSvgText -Path $iconPath
        $pngs = [ordered]@{}
        $base = ConvertTo-ThemeKeyFile ($en.group + '-' + $en.key)
        $candidate = $base; $suffix = 0
        while ($usedBaseNames.ContainsKey($candidate)) { $suffix++; $candidate = "$base-$suffix" }
        $usedBaseNames[$candidate] = $true
        $base = $candidate
        foreach ($s in $sizes) {
            $cacheKey = "$iconPath|$entryColor|$s"
            if (-not $renderCache.ContainsKey($cacheKey)) {
                $renderCache[$cacheKey] = ConvertTo-IconKitPng -Text $text -Size $s -Color $entryColor
            }
            $fileName = "{0}__{1}px.png" -f $base, $s
            $filePath = Assert-IconKitWriteTarget -Directory $outDir -Path (Join-Path $outDir $fileName) -What 'Preview PNG'
            [IO.File]::WriteAllBytes($filePath, $renderCache[$cacheKey])
            $pngs[[string]$s] = $fileName
        }
        $shareIcon = [string]$en.icon
        if ($shareIcon -and ([IO.Path]::IsPathRooted($shareIcon) -or $shareIcon -match '^[a-zA-Z]:')) {
            $shareIcon = [IO.Path]::GetFileName($shareIcon)
        }
        $results.Add([pscustomobject]@{
            group = $en.group; key = $en.key; label = $en.label; icon = $shareIcon
            color = $entryColor; pngs = $pngs
        })
    }
    if ($results.Count -eq 0) { Throw-Cli 'No previewable SVG entries matched.' 3 }

    $shareSkipped = @($skipped | ForEach-Object { ConvertTo-ShareableMessage -Text $_ })
    $manifestPath = Assert-IconKitWriteTarget -Directory $outDir -Path (Join-Path $outDir 'manifest.json') -What 'Preview manifest'
    $htmlPath = Join-Path $outDir 'index.html'
    $manifest = [ordered]@{
        theme = [string](Get-ObjectProp $check.theme 'id'); id = (Get-ObjectProp $check.theme 'id'); kind = $themeKind
        generatedAt = (Get-Date).ToString('o'); sizes = $sizes
        entries = $results; skipped = $shareSkipped
    }
    ($manifest | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    Write-ThemePreviewHtml -OutFile $htmlPath -VerifiedDir $outDir -ThemeName ([string](Get-ObjectProp $check.theme 'name')) -Entries $results.ToArray() -Sizes $sizes

    if ($script:JsonMode) {
        Out-Json ([ordered]@{
            ok = $true; theme = [string](Get-ObjectProp $check.theme 'id'); kind = $themeKind
            count = $results.Count; skipped = $shareSkipped; entries = $results
            files = [ordered]@{ html = 'index.html'; manifest = 'manifest.json' }
        })
    }
    else {
        Write-Info "Preview: $($results.Count) entr$(if ($results.Count -eq 1) {'y'} else {'ies'}) at $($sizes -join 'px, ')px -> $outDir"
        Write-Info "  html:     $htmlPath"
        Write-Info "  manifest: $manifestPath"
        foreach ($s in $skipped) { Write-Warn "skipped $s" }
    }
}

# ---------------------------------------------------------------- main
# ICONKIT_LIB_MODE=1 dot-sources this file for tests: all functions are defined
# but no command dispatch, STA relaunch, or exit runs.
if ($env:ICONKIT_LIB_MODE -ne '1') {
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne [System.Threading.ApartmentState]::STA -and
    $env:ICONKIT_STA_RELAUNCH -ne '1') {
    $exe = (Get-Process -Id $PID).Path
    $env:ICONKIT_STA_RELAUNCH = '1'
    & $exe -NoProfile -STA -ExecutionPolicy Bypass -File $PSCommandPath @args
    exit $LASTEXITCODE
}

$argv = @($args)
if ($argv.Count -eq 0) { Show-Help; exit 0 }
$command = $argv[0].ToLowerInvariant()
$rest = @()
if ($argv.Count -gt 1) { $rest = $argv[1..($argv.Count - 1)] }
$parsed = Parse-Args -Tokens $rest
$script:JsonMode = Test-Flag $parsed.Options 'json'

$wantHelp = (Test-Flag $parsed.Options 'help') -or ($command -eq 'help') -or
    ($command -eq '--help') -or ($command -eq '-h') -or ($command -eq '-?')
if ($wantHelp) {
    $topic = $null
    if ($command -eq 'help' -and $rest.Count -gt 0) { $topic = $rest[0] }
    elseif ($command -ne 'help' -and $command -ne '--help' -and $command -ne '-h' -and $command -ne '-?') { $topic = $command }
    Show-Help -Topic $topic
    exit 0
}

try {
    switch ($command) {
        'fetch'   { Invoke-Fetch $parsed }
        'import'  { Invoke-Import $parsed }
        'inspect' { Invoke-Inspect $parsed }
        'convert' { Invoke-Convert $parsed }
        'set'     { Invoke-Set $parsed }
        'apply'   { Invoke-Apply $parsed }
        'restore' { Invoke-Restore $parsed }
        'undo'    { Invoke-Undo $parsed }
        'list'    { Invoke-List $parsed }
        'search'  { Invoke-Search $parsed }
        'theme'   { Invoke-Theme $parsed }
        default   { Write-Fail "Unknown command '$command'."; Show-Help; exit 2 }
    }
    exit 0
}
catch {
    $code = 1
    if ($_.Exception.Data -and $_.Exception.Data.Contains('iconkitCode')) {
        $code = [int]$_.Exception.Data['iconkitCode']
    }
    elseif ($_.Exception.Message -match '^(Unsafe SVG|Invalid SVG|PNG |SVG is too large|Unsupported paint|Icon size|Not an ICO|Not a valid ICO|Invalid ICO|Import only|convert accepts|Invalid --id|Invalid icon id)') {
        $code = 3
    }
    elseif ($_.Exception.Message -match '^(Render|Could not render)') {
        $code = 7
    }
    Write-Fail $_.Exception.Message
    exit $code
}
}
