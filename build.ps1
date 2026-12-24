param(
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$env:MIX_ENV = 'dev'

$runtimeDir = $null
if ($env:LF_BINARY -and (Test-Path -LiteralPath (Join-Path $env:LF_BINARY 'LingoFuse64.dll'))) {
    $runtimeDir = (Resolve-Path -LiteralPath $env:LF_BINARY).Path
} else {
    foreach ($entry in ($env:PATH -split ';')) {
        if ($entry -and (Test-Path -LiteralPath (Join-Path $entry 'LingoFuse64.dll'))) {
            $runtimeDir = $entry
            break
        }
    }
}
if (-not $runtimeDir) {
    throw 'LingoFuse64.dll not found; add it to PATH or set LF_BINARY'
}
$env:PATH = "$runtimeDir;$env:PATH"

$mix = Get-Command mix.ps1 -ErrorAction SilentlyContinue
if (-not $mix) { $mix = Get-Command mix -ErrorAction SilentlyContinue }
if (-not $mix) { throw 'mix not found; install Elixir 1.15+ and add it to PATH' }

Set-Location $root
if ($Clean -and (Test-Path -LiteralPath (Join-Path $root '_build'))) {
    Remove-Item -LiteralPath (Join-Path $root '_build') -Recurse -Force -ErrorAction SilentlyContinue
}
if ($Clean -and (Test-Path -LiteralPath (Join-Path $root 'temp'))) {
    Remove-Item -LiteralPath (Join-Path $root 'temp') -Recurse -Force -ErrorAction SilentlyContinue
}

& $mix.Source compile
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $mix.Source escript.build
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$escript = Join-Path $root 'z_agenthub_probe'
if (-not (Test-Path -LiteralPath $escript)) {
    throw 'escript build produced no z_agenthub_probe'
}
New-Item -ItemType Directory -Force -Path (Join-Path $root 'bin') | Out-Null
Copy-Item -LiteralPath $escript -Destination (Join-Path $root 'bin\z_agenthub_probe') -Force
$size = (Get-Item -LiteralPath (Join-Path $root 'bin\z_agenthub_probe')).Length
Write-Host ("[OK] bin/z_agenthub_probe {0:N0} bytes" -f $size)
Write-Host 'Build complete.'
exit 0