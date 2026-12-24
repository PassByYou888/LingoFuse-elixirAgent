param(
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

if (-not $SkipBuild) {
    & (Join-Path $root 'build.ps1')
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$env:MIX_ENV = 'test'
$mix = Get-Command mix.ps1 -ErrorAction SilentlyContinue
if (-not $mix) { $mix = Get-Command mix -ErrorAction SilentlyContinue }
if (-not $mix) { throw 'mix not found' }

Set-Location $root
& $mix.Source test
exit $LASTEXITCODE