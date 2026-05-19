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
$installerDoc = Join-Path $root "docs\INSTALL_INSTALLER.txt"
$installerScript = Join-Path $root "installer\install-clientmap.ps1"
$outDir = Join-Path $distDir "installer"
$staging = Join-Path $root "build\package-installer"
$stagedMod = Join-Path $staging $modName
$zipPath = Join-Path $outDir ("{0}-v{1}-installer.zip" -f $modName, $version)

Assert-PathExists -Path $baseMod -Message "[package-installer] Base mod folder missing. Run tools/build.ps1 first."
Assert-PathExists -Path $modsTxt -Message "[package-installer] dist\mods.txt missing. Run tools/build.ps1 first."
Assert-PathExists -Path $installerDoc -Message "[package-installer] Missing docs\INSTALL_INSTALLER.txt"
Assert-PathExists -Path $installerScript -Message "[package-installer] Missing installer\install-clientmap.ps1"

if (Test-Path -LiteralPath $staging) {
    Remove-Item -LiteralPath $staging -Recurse -Force
}
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
New-Item -ItemType Directory -Force -Path $staging | Out-Null

Copy-Item -LiteralPath $baseMod -Destination $stagedMod -Recurse -Force
Copy-Item -LiteralPath $installerDoc -Destination (Join-Path $stagedMod "INSTALL_INSTALLER.txt") -Force
Copy-Item -LiteralPath $installerScript -Destination (Join-Path $staging "install-clientmap.ps1") -Force
Copy-Item -LiteralPath $modsTxt -Destination (Join-Path $staging "mods.txt") -Force

Compress-Archive -Path $stagedMod, (Join-Path $staging "install-clientmap.ps1"), (Join-Path $staging "mods.txt") -DestinationPath $zipPath -Force

Write-Host "[package-installer] Done: $zipPath"
