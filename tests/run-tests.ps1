#Requires -Version 5.1
# IconKit V0.1 integration tests. Creates ONLY new fixtures under
# a unique folder under the system temporary directory, not personal folders,
# system folders, the registry, or external repositories.

param([switch]$Offline)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$script:Cli = Join-Path (Split-Path -Parent $PSScriptRoot) 'cli\iconkit.ps1'
$script:SvgSample = Join-Path (Split-Path -Parent $PSScriptRoot) 'resources\samples\lucide-folder.svg'
$script:Results = New-Object 'System.Collections.Generic.List[object]'
$script:Session = $null

function New-SessionDir {
    $name = 'IconKit-Test-' + [guid]::NewGuid().ToString('N')
    $candidate = Join-Path ([IO.Path]::GetTempPath()) $name
    $null = New-Item -ItemType Directory -Path $candidate
    return $candidate
}
function Get-Sha {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') }
    finally { $sha.Dispose() }
}
function Get-FileSha {
    param([string]$Path)
    return Get-Sha ([System.IO.File]::ReadAllBytes($Path))
}
function Run-Cli {
    param([string[]]$CliArgs)
    # The default temp directory is often under USERPROFILE. Grant the override
    # only for targets inside this newly created test session.
    if ($CliArgs.Count -ge 2 -and $CliArgs[0] -in @('set','apply','restore')) {
        $prefix = [IO.Path]::GetFullPath($script:Session).TrimEnd('\') + '\'
        $targets = @()
        for ($i = 1; $i -lt $CliArgs.Count -and -not $CliArgs[$i].StartsWith('--'); $i++) {
            $targets += [IO.Path]::GetFullPath($CliArgs[$i])
        }
        if ($targets.Count -gt 0 -and @($targets | Where-Object { -not $_.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) {
            $CliArgs += '--unsafe-user-path'
        }
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $all = & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $script:Cli @CliArgs 2>&1
        $code = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $prev }
    $stdout = @(($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n").Trim()
    return [pscustomobject]@{ Code = $code; Output = (($all | ForEach-Object { "$_" }) -join "`n").Trim(); Stdout = $stdout }
}
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    $status = if ($Ok) { 'PASS' } else { 'FAIL' }
    $script:Results.Add([pscustomobject]@{ Test = $Name; Status = $status; Detail = $Detail })
    $color = if ($Ok) { 'Green' } else { 'Red' }
    Write-Host ("[{0}] {1}{2}" -f $status, $Name, $(if ($Detail) { " :: $Detail" } else { '' })) -ForegroundColor $color
}
function New-FixtureFolder {
    param([string]$Path)
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    return $Path
}
function Write-Utf16Ini {
    param([string]$Path, [string]$Text)
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UnicodeEncoding]::new($false, $true))
    (Get-Item -LiteralPath $Path -Force).Attributes = [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
}

# ---------------------------------------------------------------- setup
$script:Session = New-SessionDir
$sourceRoot = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path $script:Session 'isolated-source'
$testResources = Join-Path $testRoot 'resources'
$testLibrary = Join-Path $testResources 'library'
$null = New-Item -ItemType Directory -Path $testLibrary -Force
Copy-Item -LiteralPath (Join-Path $sourceRoot 'cli') -Destination $testRoot -Recurse
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\themes') -Destination $testResources -Recurse
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\sources.json') -Destination $testResources
Copy-Item -LiteralPath $script:SvgSample -Destination (Join-Path $testLibrary 'lucide__folder.svg')
Copy-Item -LiteralPath ($script:SvgSample -replace '\.svg$', '.json') -Destination (Join-Path $testLibrary 'lucide__folder.json')
$script:Cli = Join-Path $testRoot 'cli\iconkit.ps1'
$fixtures = Join-Path $script:Session 'Fixtures'
$projects = New-FixtureFolder (Join-Path $fixtures 'Projects')
$workspace = New-FixtureFolder (Join-Path $fixtures 'Workspace')
$libraryFx = New-FixtureFolder (Join-Path $fixtures 'Library')
$assets = New-FixtureFolder (Join-Path $fixtures 'Assets')
$inbox = New-FixtureFolder (Join-Path $fixtures 'Inbox')
$state = Join-Path $script:Session 'state'

$originalIniText = "[.ShellClassInfo]`r`nInfoTip=Original note`r`nConfirmFileOp=0`r`n`r`n[OtherSection]`r`nKey=Val`r`n"
Write-Utf16Ini -Path (Join-Path $projects 'desktop.ini') -Text $originalIniText
$originalIniSha = Get-FileSha (Join-Path $projects 'desktop.ini')
$originalFolderAttrs = [string](Get-Item -LiteralPath $projects -Force).Attributes

foreach ($n in @('My Documents', 'Projects 2026', 'Photos', 'Personalized', 'CustomFolder', 'VisualCheck')) {
    New-FixtureFolder (Join-Path $workspace $n) | Out-Null
}
New-FixtureFolder (Join-Path $workspace 'Nested\DeepDocs') | Out-Null
Write-Utf16Ini -Path (Join-Path $workspace 'Personalized\desktop.ini') -Text "[.ShellClassInfo]`r`nIconResource=C:\Windows\system32\shell32.dll,3`r`n"
$personalizedIniSha = Get-FileSha (Join-Path $workspace 'Personalized\desktop.ini')
'{"schemaVersion":1,"appliedBy":"User","custom":true}' |
    Set-Content -LiteralPath (Join-Path $workspace 'CustomFolder\.iconkit.json') -Encoding UTF8
$customMarkerSha = Get-FileSha (Join-Path $workspace 'CustomFolder\.iconkit.json')

$restoreFolder = New-FixtureFolder (Join-Path $inbox 'RestoreMe')
$restoreIniText = "[.ShellClassInfo]`r`nInfoTip=Restore fixture`r`n`r`n[KeepMe]`r`nA=1`r`n"
Write-Utf16Ini -Path (Join-Path $restoreFolder 'desktop.ini') -Text $restoreIniText
$restoreIniSha = Get-FileSha (Join-Path $restoreFolder 'desktop.ini')
$restoreAttrs = [string](Get-Item -LiteralPath $restoreFolder -Force).Attributes
$plainRestore = New-FixtureFolder (Join-Path $inbox 'PlainRestore')

Copy-Item -LiteralPath $script:SvgSample -Destination (Join-Path $libraryFx 'lucide__folder.svg')
Copy-Item -LiteralPath ($script:SvgSample -replace '\.svg$', '.json') -Destination (Join-Path $libraryFx 'lucide__folder.json')
$sampleSha = Get-FileSha $script:SvgSample

Write-Host "IconKit test session: $script:Session"
Write-Host ""

# ---------------------------------------------------------------- 1. help / inspect
$r = Run-Cli @('--help')
Check 'help exits 0' ($r.Code -eq 0) "exit=$($r.Code)"
$r = Run-Cli @('inspect', $script:SvgSample, '--json')
$ok = $false; $detail = "exit=$($r.Code)"
if ($r.Code -eq 0) {
    try {
        $j = $r.Output | ConvertFrom-Json
        $ok = ($j.sha256 -eq $sampleSha -and $j.type -eq 'svg' -and $j.license -eq 'ISC')
        $detail = "sha=$($j.sha256) license=$($j.license)"
    }
    catch { $detail = "json parse failed: $($r.Output)" }
}
Check 'inspect SVG reports sha/license' $ok $detail

# ---------------------------------------------------------------- 2. convert
$ico1 = Join-Path $assets 'folder.ico'
$r = Run-Cli @('convert', $script:SvgSample, '--out', $ico1, '--json')
$ok = $false; $detail = "exit=$($r.Code)"
if ($r.Code -eq 0 -and (Test-Path $ico1)) {
    try {
        $j = $r.Output | ConvertFrom-Json
        $ok = ($j.frames -eq 5 -and (@($j.sizes) -join ',') -eq '16,24,32,48,256')
        $detail = "frames=$($j.frames) sizes=$(@($j.sizes) -join ',')"
    }
    catch { $detail = "json parse failed" }
}
Check 'convert SVG -> multi-size ICO' $ok $detail

$ico2 = Join-Path $assets 'folder-again.ico'
$null = Run-Cli @('convert', $script:SvgSample, '--out', $ico2, '--json')
$deterministic = $false
if ((Test-Path $ico1) -and (Test-Path $ico2)) { $deterministic = ((Get-FileSha $ico1) -eq (Get-FileSha $ico2)) }
Check 'convert is byte-deterministic' $deterministic

$icoBytes = [System.IO.File]::ReadAllBytes($ico1)
$count = [BitConverter]::ToUInt16($icoBytes, 4)
$pngFrame = $null
for ($i = 0; $i -lt $count; $i++) {
    $o = 6 + 16 * $i
    $off = [BitConverter]::ToUInt32($icoBytes, $o + 12)
    $len = [BitConverter]::ToUInt32($icoBytes, $o + 8)
    if ($icoBytes[$off] -eq 0x89) { $pngFrame = $icoBytes[$off..($off + $len - 1)] }
}
$pngPath = Join-Path $assets 'folder-256.png'
if ($pngFrame) { [System.IO.File]::WriteAllBytes($pngPath, $pngFrame) }
Check 'ICO contains a 256 PNG frame' ($null -ne $pngFrame)

$pngIco = Join-Path $assets 'from-png.ico'
$r = Run-Cli @('convert', $pngPath, '--out', $pngIco, '--json')
$ok = $false
if ($r.Code -eq 0) {
    try { $ok = ((($r.Output | ConvertFrom-Json).frames) -eq 5) } catch { }
}
Check 'convert PNG -> ICO' $ok "exit=$($r.Code)"

$r = Run-Cli @('inspect', $ico1, '--json')
$ok = $false
if ($r.Code -eq 0) {
    try {
        $j = $r.Output | ConvertFrom-Json
        $ok = ($j.type -eq 'ico' -and $j.frameCount -eq 5 -and @($j.frames | Where-Object { $_.width -eq 256 }).Count -eq 1)
    }
    catch { }
}
Check 'inspect ICO reports frames' $ok "exit=$($r.Code)"

# ---------------------------------------------------------------- 3. set dry-run + apply
$projectsIni = Join-Path $projects 'desktop.ini'
$r = Run-Cli @('set', $projects, '--icon', 'lucide/folder', '--state', $state, '--dry-run', '--json')
$unchanged = (Get-FileSha $projectsIni) -eq $originalIniSha
$noIcon = -not (Test-Path (Join-Path $projects '.iconkit.icon.ico'))
Check 'set --dry-run writes nothing' ($r.Code -eq 0 -and $unchanged -and $noIcon) "exit=$($r.Code)"

$r = Run-Cli @('set', $projects, '--icon', 'lucide/folder', '--state', $state, '--json')
$iniText = [System.IO.File]::ReadAllText($projectsIni, [System.Text.Encoding]::Unicode)
$ok = ($r.Code -eq 0) -and
    ($iniText -match 'IconResource=\.iconkit\.icon\.ico,0') -and
    ($iniText -match 'InfoTip=Original note') -and
    ($iniText -match 'ConfirmFileOp=0') -and
    ($iniText -match '\[OtherSection\]') -and ($iniText -match 'Key=Val')
Check 'set preserves other sections/keys' $ok "exit=$($r.Code)"

$iniAttrs = [string](Get-Item -LiteralPath $projectsIni -Force).Attributes
$folderAttrs = [string](Get-Item -LiteralPath $projects -Force).Attributes
Check 'desktop.ini hidden+system' ($iniAttrs -match 'Hidden' -and $iniAttrs -match 'System') $iniAttrs
Check 'folder read-only flag added' ($folderAttrs -match 'ReadOnly') $folderAttrs
Check 'copied ICO kept in folder' (Test-Path (Join-Path $projects '.iconkit.icon.ico'))
Check 'IconKit marker written' (Test-Path (Join-Path $projects '.iconkit.json'))

$iniBeforeRerun = Get-FileSha $projectsIni
$r = Run-Cli @('set', $projects, '--icon', 'lucide/folder', '--state', $state, '--json')
$rerunOk = ($r.Code -eq 0) -and ((Get-FileSha $projectsIni) -eq $iniBeforeRerun)
if ($r.Code -eq 0) {
    try { $rerunOk = $rerunOk -and ((($r.Output | ConvertFrom-Json).backupCreated) -eq $false) } catch { }
}
Check 'set is idempotent and keeps one backup' $rerunOk "exit=$($r.Code)"

$r = Run-Cli @('set', (Join-Path $workspace 'Personalized'), '--icon', 'lucide/folder', '--state', $state, '--json')
$personalizedUnchanged = (Get-FileSha (Join-Path $workspace 'Personalized\desktop.ini')) -eq $personalizedIniSha
Check 'set refuses personalized folder without --force' ($r.Code -eq 4 -and $personalizedUnchanged) "exit=$($r.Code)"

$r = Run-Cli @('set', (Join-Path $workspace 'Personalized'), '--icon', 'lucide/folder', '--state', $state, '--force', '--json')
Check 'set --force replaces personalized icon' ($r.Code -eq 0) "exit=$($r.Code)"
$null = Run-Cli @('restore', (Join-Path $workspace 'Personalized'), '--state', $state, '--json')

$r = Run-Cli @('apply', $workspace, '--theme', 'style', '--state', $state, '--dry-run', '--json')
$noWrites = $true
foreach ($n in @('My Documents', 'Nested', 'Photos', 'VisualCheck')) {
    if (Test-Path (Join-Path $workspace "$n\desktop.ini")) { $noWrites = $false }
}
$ok = ($r.Code -eq 0) -and $noWrites
if ($r.Code -eq 0) {
    try { $ok = $ok -and (@(($r.Output | ConvertFrom-Json).results | Where-Object { $_.status -eq 'would-apply' }).Count -ge 3) } catch { }
}
Check 'apply --dry-run writes nothing' $ok "exit=$($r.Code)"

$r = Run-Cli @('apply', $workspace, '--theme', 'semantic', '--state', $state, '--json')
$ok = $false
if ($r.Code -eq 0) {
    try {
        $res = @(($r.Output | ConvertFrom-Json).results)
        $docs = $res | Where-Object { $_.folder -like '*My Documents' }
        $proj = $res | Where-Object { $_.folder -like '*Projects 2026' }
        $photos = $res | Where-Object { $_.folder -like '*Photos' }
        $ok = ($docs.status -eq 'applied' -and $proj.status -eq 'applied' -and $photos.status -eq 'unmatched')
    }
    catch { }
}
Check 'apply semantic matches names' $ok "exit=$($r.Code)"

$r = Run-Cli @('apply', $workspace, '--theme', 'style', '--state', $state, '--json')
$ok = $false
if ($r.Code -eq 0) {
    try {
        $res = @(($r.Output | ConvertFrom-Json).results)
        $custom = $res | Where-Object { $_.folder -like '*CustomFolder' }
        $pers = $res | Where-Object { $_.folder -like '*Personalized' }
        $photos = $res | Where-Object { $_.folder -like '*Photos' }
        $ok = ($custom.status -eq 'skipped-custom' -and $pers.status -eq 'skipped-personalized' -and $photos.status -eq 'applied')
    }
    catch { }
}
Check 'apply respects custom + personalized precedence' $ok "exit=$($r.Code)"
Check 'apply does not recurse by default' (-not (Test-Path (Join-Path $workspace 'Nested\DeepDocs\desktop.ini')))
Check 'custom marker untouched' ((Get-FileSha (Join-Path $workspace 'CustomFolder\.iconkit.json')) -eq $customMarkerSha)

$r = Run-Cli @('apply', $workspace, '--theme', 'style', '--state', $state, '--recursive', '--json')
$recursed = (Test-Path (Join-Path $workspace 'Nested\DeepDocs\desktop.ini')) -and ((Test-Path (Join-Path $workspace 'Nested\DeepDocs\.iconkit.json')))
Check 'apply --recursive opts in' ($r.Code -eq 0 -and $recursed) "exit=$($r.Code)"

# ---------------------------------------------------------------- 4. restore
$r = Run-Cli @('restore', $projects, '--state', $state, '--json')
$restoredSha = Get-FileSha $projectsIni
$restoredAttrs = [string](Get-Item -LiteralPath $projects -Force).Attributes
$ok = ($r.Code -eq 0) -and ($restoredSha -eq $originalIniSha) -and ($restoredAttrs -eq $originalFolderAttrs) -and
    (-not (Test-Path (Join-Path $projects '.iconkit.json'))) -and
    (-not (Test-Path (Join-Path $projects '.iconkit.icon.ico')))
Check 'restore returns original bytes + attributes' $ok "exit=$($r.Code) attrs=$restoredAttrs"

$r = Run-Cli @('restore', $projects, '--state', $state, '--json')
Check 'restore without backup is reported' ($r.Code -eq 0 -and $r.Output -match 'no-backup') "exit=$($r.Code)"

$restoreFolders = @($restoreFolder, $plainRestore, (Join-Path $workspace 'My Documents'), (Join-Path $workspace 'Projects 2026'),
    (Join-Path $workspace 'Photos'), (Join-Path $workspace 'Nested'), (Join-Path $workspace 'Nested\DeepDocs'),
    (Join-Path $workspace 'VisualCheck'))
$r = Run-Cli (@('restore') + $restoreFolders + @('--state', $state, '--json'))
$ok = ($r.Code -eq 0) -and ((Get-FileSha (Join-Path $restoreFolder 'desktop.ini')) -eq $restoreIniSha) -and
    ([string](Get-Item -LiteralPath $restoreFolder -Force).Attributes -eq $restoreAttrs) -and
    (-not (Test-Path (Join-Path $plainRestore 'desktop.ini'))) -and
    (-not (Test-Path (Join-Path $workspace 'Photos\desktop.ini'))) -and
    (-not (Test-Path (Join-Path $workspace 'Nested\DeepDocs\desktop.ini')))
Check 'batch restore returns fixtures to original state' $ok "exit=$($r.Code)"

Check 'restore keeps custom marker' (Test-Path (Join-Path $workspace 'CustomFolder\.iconkit.json'))
Check 'restore keeps personalized ini bytes' ((Get-FileSha (Join-Path $workspace 'Personalized\desktop.ini')) -eq $personalizedIniSha)

# ---------------------------------------------------------------- 5. safety
$r = Run-Cli @('set', $env:SystemRoot, '--icon', 'lucide/folder', '--state', $state, '--dry-run', '--json')
Check 'refuses system folder' ($r.Code -eq 4) "exit=$($r.Code)"
$r = Run-Cli @('set', $env:USERPROFILE, '--icon', 'lucide/folder', '--state', $state, '--dry-run', '--json')
Check 'refuses real user folder by default' ($r.Code -eq 4) "exit=$($r.Code)"
$missing = Join-Path $script:Session 'does-not-exist'
$r = Run-Cli @('set', $missing, '--icon', 'lucide/folder', '--state', $state, '--json')
Check 'missing folder is clear validation error' ($r.Code -eq 3 -and $r.Output -match 'does not exist') "exit=$($r.Code)"

$badDir = Join-Path $script:Session 'bad-svg'
New-Item -ItemType Directory -Path $badDir -Force | Out-Null
$cases = @{
    'script'  = '<svg xmlns="http://www.w3.org/2000/svg"><script>x</script></svg>'
    'dtd'     = '<?xml version="1.0"?><!DOCTYPE svg [<!ENTITY x "y">]><svg xmlns="http://www.w3.org/2000/svg"/>'
    'event'   = '<svg xmlns="http://www.w3.org/2000/svg" onload="x()"/>'
    'href'    = '<svg xmlns="http://www.w3.org/2000/svg"><image href="http://example.com/x.png"/></svg>'
    'url'     = '<svg xmlns="http://www.w3.org/2000/svg"><rect fill="url(#g)"/></svg>'
}
$allRejected = $true
foreach ($k in $cases.Keys) {
    $p = Join-Path $badDir "$k.svg"
    [System.IO.File]::WriteAllText($p, $cases[$k], [System.Text.UTF8Encoding]::new($false))
    $rr = Run-Cli @('import', $p, '--out', (Join-Path $badDir 'lib'), '--json')
    if ($rr.Code -ne 3) { $allRejected = $false; Write-Host "    $k exit=$($rr.Code) $($rr.Output)" }
}
Check 'rejects unsafe SVG inputs (script/DTD/event/href/url)' $allRejected

$big = Join-Path $badDir 'big.svg'
$pad = ('x' * 270000)
[System.IO.File]::WriteAllText($big, "<svg xmlns=""http://www.w3.org/2000/svg""><desc>$pad</desc></svg>", [System.Text.UTF8Encoding]::new($false))
$r = Run-Cli @('import', $big, '--out', (Join-Path $badDir 'lib'), '--json')
Check 'rejects oversized SVG' ($r.Code -eq 3) "exit=$($r.Code)"

$r = Run-Cli @('fetch', 'nosuch/set', '--json')
Check 'fetch rejects unlisted icon set' ($r.Code -eq 3) "exit=$($r.Code)"
$r = Run-Cli @('convert', $script:SvgSample, '--out', (Join-Path $assets 'bad.ico'), '--color', 'blue', '--json')
Check 'convert rejects invalid color' ($r.Code -eq 2) "exit=$($r.Code)"

# ---------------------------------------------------------------- 6. fetch / import / list
$netSkip = [bool]$Offline
if ($Offline) {
    $script:Results.Add([pscustomobject]@{ Test = 'fetch lucide/folder'; Status = 'SKIP'; Detail = 'Offline mode requested' })
} else {
    $r = Run-Cli @('fetch', 'lucide/folder', '--out', (Join-Path $script:Session 'fetched'), '--json')
    $ok = $false
    if ($r.Code -eq 0) {
        try { $ok = ((($r.Output | ConvertFrom-Json).sha256) -eq $sampleSha) } catch { }
    }
    Check 'fetch lucide/folder records provenance' ($r.Code -eq 0 -and $ok) "exit=$($r.Code)"
}
$localSvg = Join-Path $script:Session 'local-icon.svg'
Copy-Item -LiteralPath $script:SvgSample -Destination $localSvg
$r = Run-Cli @('import', $localSvg, '--id', 'local__test', '--out', $libraryFx, '--json')
Check 'import local SVG' ($r.Code -eq 0 -and (Test-Path (Join-Path $libraryFx 'local__test.json'))) "exit=$($r.Code)"

$r = Run-Cli @('list', '--json', '--library', $libraryFx)
$ok = $false
if ($r.Code -eq 0) { try { $ok = ((($r.Output | ConvertFrom-Json).icons | Where-Object { $_.id -eq 'lucide/folder' }) -ne $null) } catch { } }
Check 'list reports library' $ok "exit=$($r.Code)"

$r = Run-Cli @('search', 'lucide', '--json', '--library', $libraryFx)
$ok = $false
if ($r.Code -eq 0) { try { $ok = ((($r.Output | ConvertFrom-Json).count) -ge 1) } catch { } }
Check 'search filters library' $ok "exit=$($r.Code)"

# ---------------------------------------------------------------- 7. leave visible sample
$visual = Join-Path $workspace 'VisualCheck'
$r = Run-Cli @('set', $visual, '--icon', 'lucide/folder', '--state', $state, '--json')
$visualOk = ($r.Code -eq 0) -and (Test-Path (Join-Path $visual 'desktop.ini')) -and (Test-Path (Join-Path $visual '.iconkit.icon.ico'))
Check 'visual-check sample applied for human review' $visualOk "exit=$($r.Code)"

# ---------------------------------------------------------------- 8. bundled theme pack
$projectRoot = Split-Path -Parent $PSScriptRoot
$themeFile = Join-Path $projectRoot 'resources\themes\catppuccin-mocha.json'
$themeIconCount = @(Get-ChildItem (Join-Path $projectRoot 'resources\themes\catppuccin-mocha\icons') -Filter '*.svg' -File -ErrorAction SilentlyContinue).Count
Check 'bundled theme + 5 icons present' ((Test-Path $themeFile) -and ($themeIconCount -eq 5)) "icons=$themeIconCount"

$themeFx = Join-Path $script:Session 'ThemeFx'
foreach ($n in 'Projects', 'Workspace', 'Library', 'Assets', 'Inbox') {
    New-Item -ItemType Directory -Path (Join-Path $themeFx $n) -Force | Out-Null
}
$themeState = Join-Path $script:Session 'state-theme'
$r = Run-Cli @('apply', $themeFx, '--theme', 'catppuccin-mocha', '--state', $themeState, '--json')
$themeOk = $false
$themeIcoShas = @()
if ($r.Code -eq 0) {
    try {
        $res = $r.Output | ConvertFrom-Json
        $themeOk = (@($res.results | Where-Object { $_.status -eq 'applied' }).Count -eq 5)
        foreach ($d in Get-ChildItem $themeFx -Directory) {
            $ico = Join-Path $d.FullName '.iconkit.icon.ico'
            if (-not (Test-Path $ico)) { $themeOk = $false }
            else { $themeIcoShas += (Get-FileSha $ico) }
        }
    }
    catch { $themeOk = $false }
}
Check 'apply bundled theme (theme-relative icon paths)' $themeOk "exit=$($r.Code)"
Check 'theme gives each folder a distinct icon/color' (@($themeIcoShas | Select-Object -Unique).Count -eq 5)

$colorA = New-FixtureFolder (Join-Path $script:Session 'ColorA')
$colorB = New-FixtureFolder (Join-Path $script:Session 'ColorB')
$r1 = Run-Cli @('set', $colorA, '--icon', $script:SvgSample, '--color', '#89B4FA', '--state', $themeState, '--json')
$r2 = Run-Cli @('set', $colorB, '--icon', $script:SvgSample, '--color', '#A6E3A1', '--state', $themeState, '--json')
$shaA = Get-FileSha (Join-Path $colorA '.iconkit.icon.ico')
$shaB = Get-FileSha (Join-Path $colorB '.iconkit.icon.ico')
Check 'same icon, different color -> distinct ICO' ($r1.Code -eq 0 -and $r2.Code -eq 0 -and $shaA -ne $shaB)

# ---------------------------------------------------------------- 9. Phosphor Duotone theme + alpha
Add-Type -AssemblyName System.Drawing
function Get-IcoAlphaStats {
    param([string]$Path)
    $ico = [IO.File]::ReadAllBytes($Path)
    $n = [BitConverter]::ToUInt16($ico, 4)
    $frames = @{}
    for ($i = 0; $i -lt $n; $i++) {
        $e = 6 + $i * 16
        $w = [int]$ico[$e]; if ($w -eq 0) { $w = 256 }
        $frames[$w] = @{
            size = [int][BitConverter]::ToUInt32($ico, $e + 8)
            off  = [int][BitConverter]::ToUInt32($ico, $e + 12)
        }
    }
    function Get-Stats([byte[]]$Alpha) {
        $a0 = 0; $a255 = 0; $mid = 0; $near51 = 0
        foreach ($a in $Alpha) {
            if ($a -eq 0) { $a0++ }
            elseif ($a -eq 255) { $a255++ }
            else { $mid++; if ($a -ge 45 -and $a -le 60) { $near51++ } }
        }
        [pscustomobject]@{ Opaque = $a255; Transparent = $a0; Partial = $mid; Near51 = $near51 }
    }
    $f = $frames[256]
    $ms = New-Object IO.MemoryStream(, $ico)
    $ms.Position = $f.off
    $bmp = [Drawing.Bitmap]::new($ms)
    $data = $bmp.LockBits([Drawing.Rectangle]::new(0, 0, 256, 256),
        [Drawing.Imaging.ImageLockMode]::ReadOnly, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $buf = New-Object byte[] ($data.Stride * 256)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $buf, 0, $buf.Length)
    $stride = $data.Stride
    $bmp.UnlockBits($data); $bmp.Dispose()
    $alpha = New-Object byte[] (256 * 256)
    for ($y = 0; $y -lt 256; $y++) { for ($x = 0; $x -lt 256; $x++) { $alpha[$y * 256 + $x] = $buf[$y * $stride + $x * 4 + 3] } }
    $s256 = Get-Stats $alpha

    $f = $frames[48]
    $bw = [int][BitConverter]::ToInt32($ico, $f.off + 4)
    $bh = [int][BitConverter]::ToInt32($ico, $f.off + 8)
    $rows = [int]([Math]::Abs($bh) / 2)
    $dstride = $bw * 4
    $dataOff = $f.off + 40
    $alpha = New-Object byte[] ($bw * $rows)
    for ($y = 0; $y -lt $rows; $y++) { for ($x = 0; $x -lt $bw; $x++) { $alpha[$y * $bw + $x] = $ico[[int]($dataOff + $y * $dstride + $x * 4 + 3)] } }
    $s48 = Get-Stats $alpha
    [pscustomobject]@{ Size256 = $s256; Size48 = $s48 }
}

$phDir = Join-Path $projectRoot 'resources\themes\phosphor-duotone'
$phThemeFile = Join-Path $projectRoot 'resources\themes\phosphor-duotone.json'
$phIconCount = @(Get-ChildItem (Join-Path $phDir 'icons') -Filter '*-duotone.svg' -File -ErrorAction SilentlyContinue).Count
Check 'bundled Phosphor Duotone theme + 5 icons present' ((Test-Path $phThemeFile) -and ($phIconCount -eq 5)) "icons=$phIconCount"

$mochaIco = @{}
foreach ($d in Get-ChildItem $themeFx -Directory) { $mochaIco[$d.Name] = Get-FileSha (Join-Path $d.FullName '.iconkit.icon.ico') }
$r = Run-Cli @('apply', $themeFx, '--theme', 'phosphor-duotone', '--state', $themeState, '--json')
$phOk = $false; $phChanged = 0
if ($r.Code -eq 0) {
    try {
        $res = $r.Output | ConvertFrom-Json
        $phOk = (@($res.results | Where-Object { $_.status -eq 'applied' }).Count -eq 5)
        foreach ($d in Get-ChildItem $themeFx -Directory) {
            if ((Get-FileSha (Join-Path $d.FullName '.iconkit.icon.ico')) -ne $mochaIco[$d.Name]) { $phChanged++ }
        }
    }
    catch { $phOk = $false }
}
Check 'Phosphor theme applies over Mocha (compat)' $phOk "exit=$($r.Code)"
Check 'Phosphor replaces all five Mocha icons' ($phChanged -eq 5) "changed=$phChanged/5"

$stats = Get-IcoAlphaStats (Join-Path $themeFx 'Projects\.iconkit.icon.ico')
Check 'duotone secondary fill kept at 256 (alpha ~51)' ($stats.Size256.Near51 -ge 500 -and $stats.Size256.Partial -gt 0) "near51=$($stats.Size256.Near51) partial=$($stats.Size256.Partial)"
Check 'duotone alpha kept at 48 (DIB)' ($stats.Size48.Partial -ge 50 -and $stats.Size48.Near51 -ge 20) "near51=$($stats.Size48.Near51) partial=$($stats.Size48.Partial)"

# ---------------------------------------------------------------- 10. Phosphor Regular mono preview theme
function Get-IcoTopOpaqueColor {
    param([string]$Path)
    $ico = [IO.File]::ReadAllBytes($Path)
    $n = [BitConverter]::ToUInt16($ico, 4)
    $off = $null
    for ($i = 0; $i -lt $n; $i++) {
        $e = 6 + $i * 16
        $w = [int]$ico[$e]; if ($w -eq 0) { $w = 256 }
        if ($w -eq 256) { $off = [int][BitConverter]::ToUInt32($ico, $e + 12) }
    }
    $ms = New-Object IO.MemoryStream(, $ico)
    $ms.Position = $off
    $bmp = [Drawing.Bitmap]::new($ms)
    $data = $bmp.LockBits([Drawing.Rectangle]::new(0, 0, 256, 256),
        [Drawing.Imaging.ImageLockMode]::ReadOnly, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $buf = New-Object byte[] ($data.Stride * 256)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $buf, 0, $buf.Length)
    $stride = $data.Stride
    $bmp.UnlockBits($data); $bmp.Dispose()
    $colors = @{}
    for ($y = 0; $y -lt 256; $y++) {
        for ($x = 0; $x -lt 256; $x++) {
            $o = $y * $stride + $x * 4
            if ($buf[$o + 3] -eq 255) {
                $key = '{0:X2}{1:X2}{2:X2}' -f $buf[$o + 2], $buf[$o + 1], $buf[$o]
                if ($colors.ContainsKey($key)) { $colors[$key]++ } else { $colors[$key] = 1 }
            }
        }
    }
    ($colors.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
}

$monoDir = Join-Path $projectRoot 'resources\themes\phosphor-regular-mono'
$monoThemeFile = Join-Path $projectRoot 'resources\themes\phosphor-regular-mono.json'
$monoIcons = @(Get-ChildItem (Join-Path $monoDir 'icons') -Filter '*.svg' -File -ErrorAction SilentlyContinue)
$monoAllRegular = $true
foreach ($f in $monoIcons) {
    $text = [IO.File]::ReadAllText($f.FullName)
    if ($text -match 'opacity' -or $text -notmatch 'fill="currentColor"') { $monoAllRegular = $false }
}
Check 'bundled Phosphor Regular mono theme + 5 regular SVGs' ((Test-Path $monoThemeFile) -and ($monoIcons.Count -eq 5) -and $monoAllRegular) "icons=$($monoIcons.Count) regular=$monoAllRegular"

$monoTheme = Get-Content $monoThemeFile -Raw | ConvertFrom-Json
$monoColors = @($monoTheme.rules | ForEach-Object { $_.color } | Sort-Object -Unique)
Check 'mono theme uses one gray for all five rules' (($monoTheme.rules.Count -eq 5) -and ($monoColors.Count -eq 1) -and ($monoColors[0] -eq '#D1D5DB')) "rules=$($monoTheme.rules.Count) colors=$($monoColors -join ',')"

$beforeMono = @{}
foreach ($d in Get-ChildItem $themeFx -Directory) { $beforeMono[$d.Name] = Get-FileSha (Join-Path $d.FullName '.iconkit.icon.ico') }
$r = Run-Cli @('apply', $themeFx, '--theme', 'phosphor-regular-mono', '--state', $themeState, '--json')
$monoOk = $false; $monoChanged = 0
if ($r.Code -eq 0) {
    try {
        $res = $r.Output | ConvertFrom-Json
        $monoOk = (@($res.results | Where-Object { $_.status -eq 'applied' }).Count -eq 5)
        foreach ($d in Get-ChildItem $themeFx -Directory) {
            if ((Get-FileSha (Join-Path $d.FullName '.iconkit.icon.ico')) -ne $beforeMono[$d.Name]) { $monoChanged++ }
        }
    }
    catch { $monoOk = $false }
}
Check 'Phosphor Regular mono applies over Duotone (compat)' $monoOk "exit=$($r.Code)"
Check 'mono replaces all five Duotone icons' ($monoChanged -eq 5) "changed=$monoChanged/5"

$monoStats = Get-IcoAlphaStats (Join-Path $themeFx 'Projects\.iconkit.icon.ico')
$topColor = Get-IcoTopOpaqueColor (Join-Path $themeFx 'Projects\.iconkit.icon.ico')
Check 'mono ICO is #D1D5DB without the duotone 20% layer' (($topColor -eq 'D1D5DB') -and ($monoStats.Size256.Near51 -lt 200)) "top=$topColor near51=$($monoStats.Size256.Near51)"

# ---------------------------------------------------------------- 11. hidden dirs + malformed marker
$hiddenFx = Join-Path $script:Session 'HiddenFx'
$hiddenRoot = New-FixtureFolder (Join-Path $hiddenFx 'Root')
$hiddenDir = New-FixtureFolder (Join-Path $hiddenRoot 'HiddenTarget')
$null = New-FixtureFolder (Join-Path $hiddenDir 'Nested')
$visibleDir = New-FixtureFolder (Join-Path $hiddenRoot 'Visible')
$hi = Get-Item -LiteralPath $hiddenDir -Force
$hi.Attributes = $hi.Attributes -bor [System.IO.FileAttributes]::Hidden
$hiddenState = Join-Path $script:Session 'state-hidden'
$r = Run-Cli @('apply', $hiddenRoot, '--theme', 'style', '--state', $hiddenState, '--recursive', '--dry-run', '--json')
$hidOk = $false
if ($r.Code -eq 0) {
    try {
        $res = @(($r.Stdout | ConvertFrom-Json).results)
        $hidOk = ($res.Count -eq 1 -and $res[0].status -eq 'would-apply' -and $res[0].folder -like '*Visible')
    }
    catch { }
}
Check 'apply --recursive dry-run excludes hidden dirs and subtrees' $hidOk "exit=$($r.Code)"
$r = Run-Cli @('apply', $hiddenRoot, '--theme', 'style', '--state', $hiddenState, '--recursive', '--json')
$hidReal = ($r.Code -eq 0) -and (Test-Path (Join-Path $visibleDir 'desktop.ini')) -and
    (-not (Test-Path (Join-Path $hiddenDir 'desktop.ini'))) -and
    (-not (Test-Path (Join-Path (Join-Path $hiddenDir 'Nested') 'desktop.ini')))
Check 'apply excludes hidden dirs on real run, siblings still apply' $hidReal "exit=$($r.Code)"

$malRoot = Join-Path $script:Session 'MalformedFx'
$malGood = New-FixtureFolder (Join-Path $malRoot 'Good')
$malBroken = New-FixtureFolder (Join-Path $malRoot 'Broken')
Set-Content -LiteralPath (Join-Path $malBroken '.iconkit.json') -Value '{' -Encoding UTF8
$malState = Join-Path $script:Session 'state-malformed'
$r = Run-Cli @('apply', $malRoot, '--theme', 'style', '--state', $malState, '--json')
$malOk = $false; $malErr = -1
if ($r.Code -ne 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $malErr = $j.errorCount
        $st = @{}
        foreach ($x in $j.results) { $st[[IO.Path]::GetFileName($x.folder)] = $x.status }
        $malOk = ($malErr -eq 1 -and $st['Good'] -eq 'applied' -and $st['Broken'] -eq 'error')
    }
    catch { }
}
Check 'malformed marker errors only its folder, batch continues' $malOk "exit=$($r.Code) errorCount=$malErr"
Check 'malformed marker file left untouched' ((Get-Content -LiteralPath (Join-Path $malBroken '.iconkit.json') -Raw).Trim() -eq '{')

$schemaRoot = Join-Path $script:Session 'MarkerSchemaFx'
$mkGood = New-FixtureFolder (Join-Path $schemaRoot 'Good')
$mkEmpty = New-FixtureFolder (Join-Path $schemaRoot 'EmptyObj')
$mkNoCustom = New-FixtureFolder (Join-Path $schemaRoot 'NoCustom')
$mkCustom = New-FixtureFolder (Join-Path $schemaRoot 'CustomOk')
Set-Content -LiteralPath (Join-Path $mkEmpty '.iconkit.json') -Value '{}' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $mkNoCustom '.iconkit.json') -Value '{"schemaVersion":1,"appliedBy":"IconKit"}' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $mkCustom '.iconkit.json') -Value '{"schemaVersion":1,"appliedBy":"User","custom":true}' -Encoding UTF8
$schemaMarkerSha = Get-FileSha (Join-Path $mkCustom '.iconkit.json')
$schemaState = Join-Path $script:Session 'state-schema'
function Get-StatusMap {
    param($Response)
    $st = @{}
    foreach ($x in $Response.results) { $st[[IO.Path]::GetFileName($x.folder)] = $x.status }
    return $st
}
$r = Run-Cli @('apply', $schemaRoot, '--theme', 'style', '--state', $schemaState, '--dry-run', '--json')
$schDry = $false; $schDryErr = -1
if ($r.Code -ne 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $schDryErr = $j.errorCount
        $st = Get-StatusMap $j
        $schDry = ($schDryErr -eq 2 -and $st['Good'] -eq 'would-apply' -and $st['CustomOk'] -eq 'skipped-custom' -and
            $st['EmptyObj'] -eq 'error' -and $st['NoCustom'] -eq 'error')
    }
    catch { }
}
Check 'schema-less markers fail closed on dry-run too' $schDry "exit=$($r.Code) errorCount=$schDryErr"
$r = Run-Cli @('apply', $schemaRoot, '--theme', 'style', '--state', $schemaState, '--json')
$schOk = $false; $schErr = -1
if ($r.Code -ne 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $schErr = $j.errorCount
        $st = Get-StatusMap $j
        $schOk = ($schErr -eq 2 -and $st['Good'] -eq 'applied' -and $st['CustomOk'] -eq 'skipped-custom' -and
            $st['EmptyObj'] -eq 'error' -and $st['NoCustom'] -eq 'error')
    }
    catch { }
}
Check 'schema-less markers error per-folder, batch continues' $schOk "exit=$($r.Code) errorCount=$schErr"
Check 'schema-less marker files and custom folder untouched' (
    ((Get-Content -LiteralPath (Join-Path $mkEmpty '.iconkit.json') -Raw).Trim() -eq '{}') -and
    ((Get-FileSha (Join-Path $mkCustom '.iconkit.json')) -eq $schemaMarkerSha) -and
    (-not (Test-Path (Join-Path $mkEmpty 'desktop.ini'))) -and
    (-not (Test-Path (Join-Path $mkNoCustom 'desktop.ini'))) -and
    (-not (Test-Path (Join-Path $mkCustom 'desktop.ini'))))

# ---------------------------------------------------------------- 12. theme validate / preview
$moThemeFile = Join-Path $sourceRoot 'resources\themes\material-outlined.json'
$moJson = Get-Content -LiteralPath $moThemeFile -Raw | ConvertFrom-Json
$requiredExts = @('.md', '.txt', '.pdf', '.jpg', '.png', '.mp3', '.m4a', '.wav', '.mp4', '.zip')
$actualExts = @($moJson.extensions.PSObject.Properties.Name)
$extSetMatch = (($actualExts | Sort-Object) -join ',') -eq (($requiredExts | Sort-Object) -join ',')
Check 'file-type catalog ships exactly the ten accepted extensions' $extSetMatch "actual=$($actualExts -join ',')"

$moSrcFile = Join-Path $sourceRoot 'resources\themes\material-outlined\sources.json'
$moSrc = Get-Content -LiteralPath $moSrcFile -Raw | ConvertFrom-Json
$moDir = Split-Path -Parent $moSrcFile
$srcBad = @()
foreach ($i in $moSrc.icons) {
    $f = Join-Path $moDir $i.file
    if (-not (Test-Path -LiteralPath $f)) { $srcBad += "$($i.file) missing"; continue }
    $item = Get-Item -LiteralPath $f
    if ($item.Length -ne $i.bytes) { $srcBad += "$($i.file) bytes $($item.Length) != $($i.bytes)"; continue }
    if ((Get-FileSha $f) -ne $i.sha256) { $srcBad += "$($i.file) sha mismatch" }
}
Check 'material-outlined sources.json hashes match bundled SVGs' ($srcBad.Count -eq 0) ($srcBad -join '; ')

$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$moVal = $false; $moValErr = -1; $moValCounts = $null
if ($r.Code -eq 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $moVal = ($j.ok -eq $true -and $j.counts.file -eq 10 -and $j.counts.directory -eq 2)
        $moValErr = @($j.errors).Count; $moValCounts = $j.counts
    }
    catch { }
}
Check 'material-outlined theme validates clean' $moVal "exit=$($r.Code) errors=$moValErr counts=$($moValCounts | ConvertTo-Json -Compress)"

$r = Run-Cli @('theme', 'validate', 'ui-mocha-mono', '--json')
$uiVal = $false
if ($r.Code -eq 0) { try { $uiVal = (($r.Stdout | ConvertFrom-Json).ok -eq $true) } catch { } }
Check 'folder theme still validates (same workflow)' $uiVal "exit=$($r.Code)"

$badTheme = Join-Path $script:Session 'bad-theme.json'
@{
    schemaVersion = 1; id = 'bad-theme'; kind = 'filetype'; name = 'Bad'
    extensions = @{
        '.MD'     = @{ icon = 'icons/description.svg' }
        'badkey'  = @{ icon = 'icons/text_snippet.svg' }
        '.nope'   = @{ icon = 'icons/missing.svg' }
    }
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $badTheme -Encoding UTF8
# .MD/.badkey need an asset dir: place beside a copy of one real icon dir name
$badDir = Join-Path $script:Session 'bad-theme'
New-FixtureFolder (Join-Path $badDir 'icons') | Out-Null
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\themes\material-outlined\icons\description.svg') -Destination (Join-Path $badDir 'icons\description.svg')
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\themes\material-outlined\icons\text_snippet.svg') -Destination (Join-Path $badDir 'icons\text_snippet.svg')
Move-Item -LiteralPath $badTheme -Destination (Join-Path $badDir 'bad-theme.json') -Force
$badTheme = Join-Path $badDir 'bad-theme.json'
$r = Run-Cli @('theme', 'validate', $badTheme, '--json')
$badOk = $false; $badErrCount = -1
if ($r.Code -ne 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $badErrCount = @($j.errors).Count
        $badOk = ($j.ok -eq $false -and $badErrCount -ge 3)
    }
    catch { }
}
Check 'invalid filetype theme fails validation with errors' $badOk "exit=$($r.Code) errors=$badErrCount"
$r = Run-Cli @('theme', 'preview', $badTheme, '--json')
Check 'preview refuses invalid theme' ($r.Code -eq 3) "exit=$($r.Code)"

$pvOut = Join-Path $script:Session 'preview-material-outlined'
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16,32', '--out', $pvOut, '--json')
$pvOk = $false; $pvCount = -1
if ($r.Code -eq 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $pvCount = $j.count
        $pngCount = @(Get-ChildItem -LiteralPath $pvOut -Filter '*.png' -File).Count
        $md16 = Join-Path $pvOut 'file_.md__16px.png'
        $md32 = Join-Path $pvOut 'file_.md__32px.png'
        $pngSig = $false
        if (Test-Path -LiteralPath $md16) {
            $b = [IO.File]::ReadAllBytes($md16)
            $pngSig = ($b.Length -gt 8 -and $b[0] -eq 0x89 -and $b[1] -eq 0x50)
        }
        $pvOk = ($j.ok -eq $true -and $pvCount -eq 12 -and $pngCount -eq 24 -and
            (Test-Path -LiteralPath (Join-Path $pvOut 'index.html')) -and
            (Test-Path -LiteralPath (Join-Path $pvOut 'manifest.json')) -and $pngSig)
    }
    catch { }
}
Check 'theme preview renders all entries at 16/32 px' $pvOk "exit=$($r.Code) count=$pvCount"

$pvOut2 = Join-Path $script:Session 'preview-filtered'
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--ext', '.zip', '--query', 'archive', '--out', $pvOut2, '--json')
$fOk = $false; $fCount = -1
if ($r.Code -eq 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $fCount = $j.count
        $fOk = ($fCount -eq 1 -and $j.entries[0].key -eq '.zip' -and (Test-Path -LiteralPath (Join-Path $pvOut2 'file_.zip__32px.png')))
    }
    catch { }
}
Check 'preview --ext/--query filters the catalog' $fOk "exit=$($r.Code) count=$fCount"

# --- hardening: local-path policy (inert env mocks), null/array themes, collisions
# Drive-type and reparse checks are exercised through ICONKIT_MOCK_* overrides,
# which can only make validation stricter. No UNC input is sent to the CLI.
$env:ICONKIT_MOCK_DRIVE_TYPE = 'CDRom'
$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$dtOk = ($r.Code -eq 3 -and $r.Output -match 'fixed')
Check 'theme validate fails closed on non-fixed drive type (mocked)' $dtOk "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_DRIVE_TYPE -ErrorAction SilentlyContinue

$env:ICONKIT_MOCK_DRIVE_TYPE = 'Fixed'
$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$dtPass = ($r.Code -eq 0)
Check 'drive-type mock cannot force-accept a non-fixed drive' $dtPass "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_DRIVE_TYPE -ErrorAction SilentlyContinue

$env:ICONKIT_MOCK_REPARSE_PATH = $script:Session
$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$rpOk = ($r.Code -eq 3 -and $r.Output -match 'reparse')
Check 'theme validate fails closed on reparse-point ancestor (mocked)' $rpOk "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_REPARSE_PATH -ErrorAction SilentlyContinue

$iconDirFx = Join-Path $testRoot 'resources\themes\material-outlined\icons'
$env:ICONKIT_MOCK_REPARSE_PATH = $iconDirFx
$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$rpIcon = ($r.Code -eq 3)
Check 'icons under a reparse-point ancestor fail validation (mocked)' $rpIcon "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_REPARSE_PATH -ErrorAction SilentlyContinue

$env:ICONKIT_MOCK_DRIVE_TYPE = 'Network'
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16', '--out', (Join-Path $script:Session 'preview-mock'), '--json')
$dtPrev = ($r.Code -eq 3)
Check 'theme preview fails closed on non-fixed drive (mocked)' $dtPrev "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_DRIVE_TYPE -ErrorAction SilentlyContinue

$env:ICONKIT_MOCK_REPARSE_PATH = (Join-Path $testRoot 'resources\themes\material-outlined.json')
$r = Run-Cli @('theme', 'validate', 'material-outlined', '--json')
$rpLeaf = ($r.Code -eq 3)
Check 'theme file itself flagged as reparse fails (mocked)' $rpLeaf "exit=$($r.Code)"
Remove-Item Env:ICONKIT_MOCK_REPARSE_PATH -ErrorAction SilentlyContinue

# Call-order proof, test-only in-memory instrumentation: dot-source the CLI in
# LIB_MODE (no dispatch), collect probes in $script:IconKitProbeLog (memory
# only, no file writes), and assert ancestors are probed before descendants.
$prevEap = $ErrorActionPreference
Set-StrictMode -Off
$env:ICONKIT_LIB_MODE = '1'
$env:ICONKIT_COLLECT_PROBES = '1'
. $script:Cli
$ErrorActionPreference = $prevEap
$script:IconKitProbeLog.Clear()
$null = Assert-IconKitLocalPathSafe -Path (Join-Path $testRoot 'resources\themes\material-outlined.json') -What 'Theme path'
$probes = @($script:IconKitProbeLog)
Remove-Item Env:ICONKIT_LIB_MODE -ErrorAction SilentlyContinue
Remove-Item Env:ICONKIT_COLLECT_PROBES -ErrorAction SilentlyContinue
$traceOk = $false; $probeCount = $probes.Count
if ($probeCount -gt 0) {
    $firstIdx = @{}
    for ($i = 0; $i -lt $probes.Count; $i++) {
        $k = $probes[$i].TrimEnd('\')
        if (-not $firstIdx.ContainsKey($k)) { $firstIdx[$k] = $i }
    }
    $orderOk = $true
    foreach ($k in @($firstIdx.Keys)) {
        if ($k -match '^[A-Za-z]:$') { continue }
        $parent = Split-Path -Parent $k
        if ($parent) {
            $pk = $parent.TrimEnd('\')
            if ($pk -ne $k -and $firstIdx.ContainsKey($pk) -and $firstIdx[$pk] -ge $firstIdx[$k]) { $orderOk = $false; break }
        }
    }
    $traceOk = ($orderOk -and $probes[0].TrimEnd('\') -match '^[A-Za-z]:$')
}
Check 'path probes inspect ancestors before descendants (in-memory)' $traceOk "probes=$probeCount"

$nullTheme = Join-Path $script:Session 'null-theme.json'
'null' | Set-Content -LiteralPath $nullTheme -Encoding UTF8
$r = Run-Cli @('theme', 'validate', $nullTheme, '--json')
$nullOk = ($false)
if ($r.Code -ne 0) { try { $nullOk = (@($r.Stdout | ConvertFrom-Json).errors -join ' ') -match 'null|object' } catch { $nullOk = ($r.Output -match 'null|object') } }
Check 'null theme JSON fails validation' $nullOk "exit=$($r.Code)"

$arrTheme = Join-Path $script:Session 'array-theme.json'
'[{"schemaVersion":1,"id":"arr-one","kind":"filetype","name":"A","extensions":{".md":{"icon":"icons/x.svg"}}}]' | Set-Content -LiteralPath $arrTheme -Encoding UTF8
$r = Run-Cli @('theme', 'validate', $arrTheme, '--json')
$arrOk = ($false)
if ($r.Code -ne 0) { try { $arrOk = (@($r.Stdout | ConvertFrom-Json).errors -join ' ') -match 'array' } catch { $arrOk = ($r.Output -match 'array') } }
Check 'single-element root array theme fails validation' $arrOk "exit=$($r.Code)"

$numTheme = Join-Path $script:Session 'scalar-theme.json'
'42' | Set-Content -LiteralPath $numTheme -Encoding UTF8
$r = Run-Cli @('theme', 'validate', $numTheme, '--json')
$numOk = ($false)
if ($r.Code -ne 0) { try { $numOk = (@($r.Stdout | ConvertFrom-Json).errors -join ' ') -match 'object' } catch { $numOk = ($r.Output -match 'object') } }
Check 'scalar theme JSON fails validation' $numOk "exit=$($r.Code)"

$emptyExtDir = Join-Path $script:Session 'empty-ext-theme'
New-FixtureFolder (Join-Path $emptyExtDir 'icons') | Out-Null
@{
    schemaVersion = 1; id = 'empty-ext'; kind = 'filetype'; name = 'Empty'
    extensions = @{}
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $emptyExtDir 'empty-ext.json') -Encoding UTF8
$r = Run-Cli @('theme', 'validate', (Join-Path $emptyExtDir 'empty-ext.json'), '--json')
$eeOk = ($false)
if ($r.Code -ne 0) { try { $eeOk = (@($r.Stdout | ConvertFrom-Json).errors -join ' ') -match 'at least one' } catch { $eeOk = ($r.Output -match 'at least one') } }
Check 'filetype theme with empty extensions fails validation' $eeOk "exit=$($r.Code)"

# Icon-path safety is covered by the reparse-ancestor mock above; no UNC icon
# fixture is sent through the CLI (syntactic UNC guards remain as static defense).

$colDir = Join-Path $script:Session 'collide-theme'
New-FixtureFolder (Join-Path $colDir 'icons') | Out-Null
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\themes\material-outlined\icons\description.svg') -Destination (Join-Path $colDir 'icons\description.svg')
Copy-Item -LiteralPath (Join-Path $sourceRoot 'resources\themes\material-outlined\icons\text_snippet.svg') -Destination (Join-Path $colDir 'icons\text_snippet.svg')
@{
    schemaVersion = 1; id = 'collide'; kind = 'style'; name = 'Collide'
    rules = @(
        @{ match = '*a*'; icon = 'icons/description.svg' },
        @{ match = '?a?'; icon = 'icons/text_snippet.svg' }
    )
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $colDir 'collide.json') -Encoding UTF8
$colOut = Join-Path $script:Session 'preview-collide'
$r = Run-Cli @('theme', 'preview', (Join-Path $colDir 'collide.json'), '--out', $colOut, '--json')
$colOk = $false; $colCount = -1
if ($r.Code -eq 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $colCount = $j.count
        $colOk = ($colCount -eq 2 -and
            (Test-Path -LiteralPath (Join-Path $colOut 'folder_a__16px.png')) -and
            (Test-Path -LiteralPath (Join-Path $colOut 'folder_a-1__16px.png')) -and
            @(Get-ChildItem -LiteralPath $colOut -Filter '*.png' -File).Count -eq 4)
    }
    catch { }
}
Check 'preview dedupes normalized filename collisions' $colOk "exit=$($r.Code) count=$colCount"

$mRaw = Get-Content -LiteralPath (Join-Path $pvOut 'manifest.json') -Raw
$mani = $mRaw | ConvertFrom-Json
$hygOk = ($mRaw -notmatch '\\\\' -and $mani.theme -eq 'material-outlined-files' -and
    ($null -eq $mani.PSObject.Properties['outDir']) -and
    ($null -eq $mani.entries[0].PSObject.Properties['iconPath']))
Check 'preview manifest is free of absolute local paths' $hygOk "theme=$($mani.theme)"

# Per-write guards: --out as a file must fail; a pre-planted reparse leaf on a
# PNG target must stop the write (mocked, inert).
$fileAsOut = Join-Path $script:Session 'not-a-dir'
'occupied' | Set-Content -LiteralPath $fileAsOut -Encoding UTF8
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16', '--out', $fileAsOut, '--json')
$fadOk = ($r.Code -eq 3 -and $r.Output -match 'not a directory')
Check 'preview refuses --out that is a file' $fadOk "exit=$($r.Code)"

$plantOut = Join-Path $script:Session 'preview-plant'
New-FixtureFolder $plantOut | Out-Null
$plantPng = Join-Path $plantOut 'file_.md__16px.png'
'' | Set-Content -LiteralPath $plantPng -Encoding UTF8
$env:ICONKIT_MOCK_REPARSE_PATH = $plantPng
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16', '--out', $plantOut, '--json')
Remove-Item Env:ICONKIT_MOCK_REPARSE_PATH -ErrorAction SilentlyContinue
$plantOk = ($r.Code -eq 3 -and $r.Output -match 'reparse' -and -not (Test-Path -LiteralPath (Join-Path $plantOut 'manifest.json')))
Check 'per-file write guard refuses planted reparse leaf' $plantOk "exit=$($r.Code)"

# Indeterminate attributes: an existing output file whose attributes cannot be
# verified must be rejected without writing (inert no-I/O mock).
$indetOut = Join-Path $script:Session 'preview-indeterminate'
New-FixtureFolder $indetOut | Out-Null
$indetPng = Join-Path $indetOut 'file_.md__16px.png'
'occupied' | Set-Content -LiteralPath $indetPng -Encoding UTF8
$env:ICONKIT_MOCK_ATTRS_FAIL_PATH = $indetPng
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16', '--out', $indetOut, '--json')
Remove-Item Env:ICONKIT_MOCK_ATTRS_FAIL_PATH -ErrorAction SilentlyContinue
$indetOk = ($r.Code -eq 3 -and $r.Output -match 'cannot be verified' -and
    -not (Test-Path -LiteralPath (Join-Path $indetOut 'manifest.json')) -and
    ((Get-Content -LiteralPath $indetPng -Raw).Trim()) -eq 'occupied')
Check 'per-file write guard rejects unverifiable existing target' $indetOk "exit=$($r.Code)"
$r = Run-Cli @('theme', 'preview', 'material-outlined', '--sizes', '16', '--out', (Join-Path $script:Session 'preview-hygiene'), '--json')
$jhOk = $false
if ($r.Code -eq 0) {
    try {
        $j = $r.Stdout | ConvertFrom-Json
        $jhOk = ($j.theme -eq 'material-outlined-files' -and
            ($null -eq $j.PSObject.Properties['outDir']) -and
            ($null -eq $j.entries[0].PSObject.Properties['iconPath']) -and
            ($null -eq $j.PSObject.Properties['html']))
    }
    catch { }
}
Check 'preview --json output is free of absolute local paths' $jhOk "exit=$($r.Code)"

# ---------------------------------------------------------------- summary
$failed = @($script:Results | Where-Object { $_.Status -eq 'FAIL' })
$passed = @($script:Results | Where-Object { $_.Status -eq 'PASS' })
$skipped = @($script:Results | Where-Object { $_.Status -eq 'SKIP' })
Write-Host ''
Write-Host ("RESULT: {0} passed, {1} failed, {2} skipped" -f $passed.Count, $failed.Count, $skipped.Count)
Write-Host "Session: $script:Session"
Write-Host "Visual sample (not restored): $visual"

$report = [ordered]@{
    session = $script:Session
    startedAt = (Get-Date).ToString('o')
    passed = $passed.Count
    failed = $failed.Count
    skipped = $skipped.Count
    results = $script:Results
    visualSample = $visual
    networkSkipped = $netSkip
}
$jsonPath = Join-Path $script:Session 'results.json'
($report | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $jsonPath -Encoding UTF8
Write-Host "Report: $jsonPath"
if ($failed.Count -gt 0) { exit 1 }
exit 0
