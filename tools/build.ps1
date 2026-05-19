param(
    [switch] $SkipPackages
)

$ErrorActionPreference = "Stop"

function Get-ProjectRoot {
    $scriptPath = $PSCommandPath
    if ([string]::IsNullOrWhiteSpace($scriptPath)) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }

    if (-not [string]::IsNullOrWhiteSpace($scriptPath)) {
        return (Resolve-Path (Join-Path (Split-Path -Parent $scriptPath) "..")).Path
    }

    $current = (Get-Location).Path
    while ($current -and -not (Test-Path (Join-Path $current "manifest.json"))) {
        $parent = Split-Path -Parent $current
        if ($parent -eq $current) {
            break
        }
        $current = $parent
    }
    return $current
}

function Assert-FileExists {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "[build] Required file missing: $Path"
    }
}

function Invoke-PackageScript {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Label,
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    Write-Host "[build] Creating $Label package"
    Assert-FileExists -Path $Path
    & $Path
}

$root = Get-ProjectRoot
$manifestPath = Join-Path $root "manifest.json"
Assert-FileExists -Path $manifestPath

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$modName = [string]$manifest.name
$version = [string]$manifest.version

if ([string]::IsNullOrWhiteSpace($modName)) {
    throw "[build] manifest.json is missing name"
}
if ([string]::IsNullOrWhiteSpace($version)) {
    throw "[build] manifest.json is missing version"
}

$srcDir = Join-Path $root "src"
$docsDir = Join-Path $root "docs"
$overlayDir = Join-Path $root "overlay"
$distDir = Join-Path $root "dist"
$modOut = Join-Path $distDir $modName
$scriptsOut = Join-Path $modOut "Scripts"

$requiredScripts = @(
    "main.lua",
    "config.lua",
    "log.lua",
    "safe.lua",
    "player_probe.lua",
    "class_scanner.lua",
    "map_state.lua",
    "markers.lua",
    "storage.lua"
    "map_config.lua",
    "map_math.lua",
    "map_layers.lua",
    "structure_classifier.lua",
    "structure_storage.lua",
    "structure_scanner.lua",
    "exploration.lua",
    "fog_of_war.lua",
    "exploration_storage.lua",
    "environment_scanner.lua",
    "map_renderer.lua",
    "minimap.lua",
    "fullscreen_map.lua",
    "player_tracker.lua",
    "marker_renderer.lua",
    "input.lua",
    "update_loop.lua",
    "screen_notify.lua",
    "timer.lua",
    "render_backend.lua",
    "overlay_export.lua",
    "ui_runtime_scanner.lua",
    "hud_probe.lua",
    "umg_probe.lua",
    "widget_hooker.lua"
)

foreach ($script in $requiredScripts) {
    Assert-FileExists -Path (Join-Path $srcDir $script)
}
Assert-FileExists -Path (Join-Path $docsDir "README.md")
Assert-FileExists -Path (Join-Path $docsDir "INSTALL_MANUAL.txt")
Assert-FileExists -Path (Join-Path $docsDir "INSTALL_INSTALLER.txt")
Assert-FileExists -Path (Join-Path $overlayDir "ClientMapOverlay.ps1")
Assert-FileExists -Path (Join-Path $overlayDir "Start-ClientMapOverlay.bat")
Assert-FileExists -Path (Join-Path $overlayDir "Start-ClientMapOverlay.vbs")
Assert-FileExists -Path (Join-Path $root "installer\install-clientmap.ps1")
Assert-FileExists -Path (Join-Path $root "mods.txt")

Write-Host "[build] Cleaning dist"
if (Test-Path -LiteralPath $modOut) {
    Remove-Item -LiteralPath $modOut -Recurse -Force
}
foreach ($packageDir in @("vortex", "manual", "installer")) {
    $path = Join-Path $distDir $packageDir
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Recurse -Force
    }
}
$oldRootZip = Join-Path $distDir ("{0}-v{1}.zip" -f $modName, $version)
if (Test-Path -LiteralPath $oldRootZip) {
    Remove-Item -LiteralPath $oldRootZip -Force
}

New-Item -ItemType Directory -Force -Path $scriptsOut | Out-Null

Write-Host "[build] Copying scripts"
foreach ($script in $requiredScripts) {
    Copy-Item -LiteralPath (Join-Path $srcDir $script) -Destination (Join-Path $scriptsOut $script) -Force
}

Write-Host "[build] Creating base package"
Copy-Item -LiteralPath (Join-Path $docsDir "README.md") -Destination (Join-Path $modOut "README.md") -Force
Copy-Item -LiteralPath (Join-Path $overlayDir "ClientMapOverlay.ps1") -Destination (Join-Path $modOut "ClientMapOverlay.ps1") -Force
Copy-Item -LiteralPath (Join-Path $overlayDir "Start-ClientMapOverlay.bat") -Destination (Join-Path $modOut "Start-ClientMapOverlay.bat") -Force
Copy-Item -LiteralPath (Join-Path $overlayDir "Start-ClientMapOverlay.vbs") -Destination (Join-Path $modOut "Start-ClientMapOverlay.vbs") -Force
Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $modOut "manifest.json") -Force
New-Item -ItemType File -Force -Path (Join-Path $modOut "enabled.txt") | Out-Null
Copy-Item -LiteralPath (Join-Path $root "mods.txt") -Destination (Join-Path $distDir "mods.txt") -Force

if (-not $SkipPackages) {
    Invoke-PackageScript -Label "Vortex" -Path (Join-Path $root "tools\package-vortex.ps1")
    Invoke-PackageScript -Label "manual" -Path (Join-Path $root "tools\package-manual.ps1")
    Invoke-PackageScript -Label "installer" -Path (Join-Path $root "tools\package-installer.ps1")
} else {
    Write-Host "[build] Skipping distribution packages"
}

Write-Host "[build] Done"
Write-Host "[build] Base mod: $modOut"
if (-not $SkipPackages) {
    Write-Host "[build] Vortex zip: $(Join-Path $distDir ("vortex\{0}-v{1}-vortex.zip" -f $modName, $version))"
    Write-Host "[build] Manual zip: $(Join-Path $distDir ("manual\{0}-v{1}-manual.zip" -f $modName, $version))"
    Write-Host "[build] Installer zip: $(Join-Path $distDir ("installer\{0}-v{1}-installer.zip" -f $modName, $version))"
}
