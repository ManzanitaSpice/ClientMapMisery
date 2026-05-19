param()

$ErrorActionPreference = "Stop"

function Get-ProjectRoot {
    $scriptPath = $PSCommandPath
    if ([string]::IsNullOrWhiteSpace($scriptPath)) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    return (Resolve-Path (Join-Path (Split-Path -Parent $scriptPath) "..")).Path
}

function Assert-PathExists {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,
        [Parameter(Mandatory = $true)]
        [string] $Message
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw $Message
    }
}

$root = Get-ProjectRoot
$manifest = Get-Content -LiteralPath (Join-Path $root "manifest.json") -Raw | ConvertFrom-Json
$modName = [string]$manifest.name
$version = [string]$manifest.version

$distDir = Join-Path $root "dist"
$baseMod = Join-Path $distDir $modName
$modsTxt = Join-Path $distDir "mods.txt"
$outDir = Join-Path $distDir "vortex"
$staging = Join-Path $root "build\package-vortex"
$zipPath = Join-Path $outDir ("{0}-v{1}-vortex.zip" -f $modName, $version)

Assert-PathExists -Path $baseMod -Message "[package-vortex] Base mod folder missing. Run tools/build.ps1 first."
Assert-PathExists -Path $modsTxt -Message "[package-vortex] dist\mods.txt missing. Run tools/build.ps1 first."

if (Test-Path -LiteralPath $staging) {
    Remove-Item -LiteralPath $staging -Recurse -Force
}
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
New-Item -ItemType Directory -Force -Path $staging | Out-Null

Copy-Item -LiteralPath $baseMod -Destination (Join-Path $staging $modName) -Recurse -Force
Copy-Item -LiteralPath $modsTxt -Destination (Join-Path $staging "mods.txt") -Force
Compress-Archive -Path (Join-Path $staging $modName), (Join-Path $staging "mods.txt") -DestinationPath $zipPath -Force

Write-Host "[package-vortex] Done: $zipPath"
