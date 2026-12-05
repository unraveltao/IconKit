#Requires -Version 5.1
# Windows end-to-end test using fresh folders under the system temporary directory.
$root=Split-Path -Parent $PSScriptRoot

$ErrorActionPreference='Stop'
function Get-FileSha([string]$Path) {
    $sha=[System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes=[IO.File]::ReadAllBytes($Path)
        return (([BitConverter]::ToString($sha.ComputeHash($bytes))) -replace '-','').ToLowerInvariant()
    } finally { $sha.Dispose() }
}
$cli=Join-Path $root 'cli\iconkit.ps1'
$verify=Join-Path ([IO.Path]::GetTempPath()) ('IconKit-V02-Verification-'+[guid]::NewGuid().ToString('N').Substring(0,6))
$fixtures=Join-Path $verify 'fixtures'
$target=Join-Path $fixtures 'Downloads'
$other=Join-Path $fixtures 'Documents'
New-Item -ItemType Directory -Path $target,$other -Force | Out-Null
$state=Join-Path $verify 'state'
$png=Join-Path $verify 'sample-original.png'
Add-Type -AssemblyName System.Drawing
$w=1500; $h=1000
$bitmap=[System.Drawing.Bitmap]::new($w,$h,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
try {
    $area=[System.Drawing.Rectangle]::new(0,0,$w,$h)
    $locked=$bitmap.LockBits($area,[System.Drawing.Imaging.ImageLockMode]::WriteOnly,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try {
        $bytes=[byte[]]::new($locked.Stride*$h)
        [Random]::new(2026).NextBytes($bytes)
        [Runtime.InteropServices.Marshal]::Copy($bytes,0,$locked.Scan0,$bytes.Length)
    } finally { $bitmap.UnlockBits($locked) }
    $bitmap.Save($png,[System.Drawing.Imaging.ImageFormat]::Png)
} finally {$bitmap.Dispose()}
$size=(Get-Item -LiteralPath $png).Length
if($size -le 2MB){throw 'Fixture must exceed former limit.'}
$before=Get-FileSha $png
$attr=(Get-Item -LiteralPath $target -Force).Attributes
function Call-Kit([string[]]$argv){
  $out=& powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File $cli @argv
  if($LASTEXITCODE -ne 0){throw "IconKit exit $LASTEXITCODE : $($argv -join ' ') : $out"}
  return ($out | Out-String | ConvertFrom-Json)
}
function Require([bool]$ok,[string]$label){if(-not $ok){throw $label}; Write-Output "PASS $label"}
$cache=Join-Path $root 'resources\generated'
$cachedBefore=@(Get-ChildItem -LiteralPath $cache -Force -ErrorAction SilentlyContinue | ForEach-Object Name) -join '|'
$dry=Call-Kit @('set',$target,'--icon',$png,'--dry-run','--state',$state,'--unsafe-user-path','--json')
Require ($dry.status -eq 'dry-run') 'Large original accepted in no-write preview'
Require ((Get-Item -LiteralPath $target -Force).Attributes -eq $attr -and @(Get-ChildItem -LiteralPath $target -Force).Count -eq 0 -and -not (Test-Path -LiteralPath $state) -and ((@(Get-ChildItem -LiteralPath $cache -Force -ErrorAction SilentlyContinue | ForEach-Object Name) -join '|') -eq $cachedBefore)) 'Preview leaves target, backup and cache untouched'
$apply=Call-Kit @('set',$target,'--icon',$png,'--state',$state,'--unsafe-user-path','--json')
Require ($apply.status -eq 'applied' -and $apply.backupCreated) 'Applied and backed up via production CLI'
$icon=Join-Path $target '.iconkit.icon.ico'
$icoBefore=Get-FileSha $icon
$inspected=Call-Kit @('inspect',$icon,'--json')
$frames=[IO.File]::ReadAllBytes($icon)
$frameSizes=(0..([BitConverter]::ToUInt16($frames,4)-1) | ForEach-Object {if($frames[6+16*$_] -eq 0){256}else{[int]$frames[6+16*$_]}}) -join ','
Require ($frameSizes -eq '16,24,32,48,256') 'Actual ICO has all five sizes'
Require ((Get-Content -LiteralPath (Join-Path $target '.iconkit.json') -Raw | ConvertFrom-Json).custom -eq $true) 'Custom marker verified'
$themeFile=Join-Path $verify 'verify-theme.json'
$sample=Join-Path $root 'resources\samples\lucide-folder.svg'
@{id='verify-theme';rules=@(@{match='Downloads';icon=$sample;color='#D1D5DB'},@{match='Documents';icon=$sample;color='#D1D5DB'})} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $themeFile -Encoding UTF8
$theme=Call-Kit @('apply',$fixtures,'--theme',$themeFile,'--state',$state,'--unsafe-user-path','--json')
$custom=@($theme.results | Where-Object {$_.folder -eq $target})[0]
Require ($custom.status -eq 'skipped-custom' -and (Get-FileSha $icon) -eq $icoBefore) 'Theme leaves custom override intact'
Require (@($theme.results | Where-Object {$_.folder -eq $other -and $_.status -eq 'applied'}).Count -eq 1) 'Theme applies to other test folder'
$restore=Call-Kit @('restore',$target,$other,'--state',$state,'--unsafe-user-path','--json')
Require (@($restore.results | Where-Object {$_.status -eq 'restored'}).Count -eq 2 -and @(Get-ChildItem -LiteralPath $target -Force).Count -eq 0 -and (Get-Item -LiteralPath $target -Force).Attributes -eq $attr) 'Restored both fixtures and original folder attributes'
Require ((Get-FileSha $png) -eq $before) 'Original PNG unchanged'
Write-Output "INPUT_BYTES=$size VERIFY=$verify"
