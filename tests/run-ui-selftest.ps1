#Requires -Version 5.1
# Runs the WPF UI self-test. Fixtures stay under a fresh temporary directory.
param(
    [string]$TestRoot,
    [string]$Report
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $TestRoot) {
    $TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('IconKit-UI-Test-' + [guid]::NewGuid().ToString('N'))
}
if (-not $Report) {
    $Report = Join-Path $TestRoot 'ui-selftest.json'
}
$args = @(
    '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass',
    '-File', (Join-Path $root 'ui\IconKit.UI.ps1'),
    '-SelfTest', '-TestRoot', $TestRoot, '-Report', $Report
)
& powershell.exe @args
exit $LASTEXITCODE
