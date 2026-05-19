param(
    [Parameter(Mandatory = $true)]
    [string] $GamePath
)

$ErrorActionPreference = "Stop"

function Get-ProjectRoot {
    $scriptPath = $PSCommandPath
    if ([string]::IsNullOrWhiteSpace($scriptPath)) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    return (Resolve-Path (Join-Path (Split-Path -Parent $scriptPath) "..")).Path
}

$root = Get-ProjectRoot
$buildScript = Join-Path $root "tools\build.ps1"
$manifestPath = Join-Path $root "manifest.json"

if (-not (Test-Path -LiteralPath $GamePath -PathType Container)) {
    throw "[install-dev] GamePath does not exist: $GamePath"
}
if (-not (Test-Path -LiteralPath $buildScript -PathType Leaf)) {
    throw "[install-dev] build script missing: $buildScript"
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$modName = [string]$manifest.name

function Enable-ModInModsTxt {
    param(
        [Parameter(Mandatory = $true)]
        [string] $ModsPath,
        [Parameter(Mandatory = $true)]
        [string] $ModName
    )

    $modsTxtPath = Join-Path $ModsPath "mods.txt"
    $desiredLine = "$ModName : 1"
    $lines = @()

    if (Test-Path -LiteralPath $modsTxtPath -PathType Leaf) {
        $lines = @(Get-Content -LiteralPath $modsTxtPath)
    }

    $updated = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*$([regex]::Escape($ModName))\s*:") {
            $lines[$i] = $desiredLine
            $updated = $true
        }
    }

    if (-not $updated) {
        $insertIndex = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^\s*;\s*Built-in keybinds") {
                $insertIndex = $i
                break
            }
        }

        if ($insertIndex -gt 0) {
            $before = @($lines[0..($insertIndex - 1)])
            $after = @($lines[$insertIndex..($lines.Count - 1)])
            $lines = $before + @($desiredLine, "") + $after
        } else {
            $lines += $desiredLine
        }
    }

    Set-Content -LiteralPath $modsTxtPath -Value $lines -Encoding ASCII
    Write-Host "[install-dev] Updated mods.txt"
}

Write-Host "[install-dev] Building"
& $buildScript -SkipPackages

$win64Path = Join-Path $GamePath "MISERY\Binaries\Win64"
if (-not (Test-Path -LiteralPath $win64Path -PathType Container)) {
    throw "[install-dev] MISERY Win64 folder not found: $win64Path"
}

$candidateModsPaths = @(
    (Join-Path $win64Path "ue4ss\Mods"),
    (Join-Path $win64Path "Mods")
)

$existingModsPaths = @()
foreach ($candidate in $candidateModsPaths) {
    if (Test-Path -LiteralPath $candidate -PathType Container) {
        $existingModsPaths += (Resolve-Path -LiteralPath $candidate).Path
    }
}

if ($existingModsPaths.Count -eq 0) {
    throw "[install-dev] UE4SS Mods folder not found. Checked: $($candidateModsPaths -join ', '). UE4SS does not appear to be installed for this MISERY path."
}

$distModPath = Join-Path $root ("dist\{0}" -f $modName)

if (-not (Test-Path -LiteralPath $distModPath -PathType Container)) {
    throw "[install-dev] Built mod folder missing: $distModPath"
}

foreach ($modsPath in $existingModsPaths) {
    $targetPath = Join-Path $modsPath $modName
    Write-Host "[install-dev] Installing $modName to $modsPath"
    if (Test-Path -LiteralPath $targetPath) {
        Remove-Item -LiteralPath $targetPath -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $targetPath | Out-Null
    Copy-Item -Path (Join-Path $distModPath "*") -Destination $targetPath -Recurse -Force
    Enable-ModInModsTxt -ModsPath $modsPath -ModName $modName

    $diagnostic = @(
        "ClientMap install diagnostic",
        "InstalledAt=$(Get-Date -Format o)",
        "ModsPath=$modsPath",
        "ExpectedMain=$targetPath\Scripts\main.lua",
        "ExpectedBootLog=$targetPath\ClientMap_boot.log",
        "ModsTxt=$(Join-Path $modsPath 'mods.txt')",
        "ModsTxtRequiredLine=$modName : 1"
    )
    Set-Content -LiteralPath (Join-Path $targetPath "INSTALL_CHECK.txt") -Value $diagnostic -Encoding ASCII
}

Write-Host "[install-dev] Done"
Write-Host "[install-dev] Installed to:"
foreach ($modsPath in $existingModsPaths) {
    Write-Host "[install-dev]   $(Join-Path $modsPath $modName)"
}
