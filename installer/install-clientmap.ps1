param()

$ErrorActionPreference = "Stop"

function Write-Installer {
    param([string] $Message)
    Write-Host "[installer] $Message"
}

function Wait-BeforeExit {
    Write-Host ""
    Read-Host "Press Enter to close"
}

function Get-SteamInstallPathsFromRegistry {
    $paths = @()
    $registryKeys = @(
        "HKCU:\Software\Valve\Steam",
        "HKLM:\SOFTWARE\Valve\Steam",
        "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam"
    )

    foreach ($key in $registryKeys) {
        try {
            if (Test-Path -LiteralPath $key) {
                $props = Get-ItemProperty -LiteralPath $key
                foreach ($propertyName in @("SteamPath", "InstallPath")) {
                    $value = $props.$propertyName
                    if (-not [string]::IsNullOrWhiteSpace($value)) {
                        $normalized = $value -replace "/", "\"
                        if (Test-Path -LiteralPath $normalized -PathType Container) {
                            $paths += (Resolve-Path -LiteralPath $normalized).Path
                        }
                    }
                }
            }
        } catch {
            Write-Installer "Could not read registry key $key"
        }
    }

    return $paths | Select-Object -Unique
}

function Get-SteamLibraryPaths {
    param([string[]] $SteamPaths)

    $libraries = @()
    foreach ($steamPath in $SteamPaths) {
        if (Test-Path -LiteralPath $steamPath -PathType Container) {
            $libraries += $steamPath
        }

        $libraryFile = Join-Path $steamPath "steamapps\libraryfolders.vdf"
        if (-not (Test-Path -LiteralPath $libraryFile -PathType Leaf)) {
            continue
        }

        try {
            $content = Get-Content -LiteralPath $libraryFile -Raw
            $matches = [regex]::Matches($content, '"path"\s+"([^"]+)"')
            foreach ($match in $matches) {
                $path = $match.Groups[1].Value -replace "\\\\", "\"
                if (Test-Path -LiteralPath $path -PathType Container) {
                    $libraries += (Resolve-Path -LiteralPath $path).Path
                }
            }
        } catch {
            Write-Installer "Could not parse Steam library file: $libraryFile"
        }
    }

    return $libraries | Select-Object -Unique
}

function Find-MiseryPath {
    param([string[]] $Libraries)

    foreach ($library in $Libraries) {
        $candidate = Join-Path $library "steamapps\common\MISERY"
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Validate-MiseryPath {
    param([string] $GamePath)

    if ([string]::IsNullOrWhiteSpace($GamePath)) {
        throw "No MISERY path was provided."
    }

    if (-not (Test-Path -LiteralPath $GamePath -PathType Container)) {
        throw "MISERY path does not exist: $GamePath"
    }

    $win64Path = Join-Path $GamePath "MISERY\Binaries\Win64"
    if (-not (Test-Path -LiteralPath $win64Path -PathType Container)) {
        throw "Expected MISERY binaries folder not found: $win64Path"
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
        throw "UE4SS no parece instalado. Instala UE4SS para MISERY primero o usa Vortex."
    }

    return $existingModsPaths
}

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
    Write-Installer "Updated mods.txt"
}

try {
    $scriptDir = Split-Path -Parent $PSCommandPath
    if ([string]::IsNullOrWhiteSpace($scriptDir)) {
        $scriptDir = (Get-Location).Path
    }

    $sourceMod = Join-Path $scriptDir "ClientMap"
    if (-not (Test-Path -LiteralPath $sourceMod -PathType Container)) {
        throw "ClientMap folder not found next to install-clientmap.ps1. Extract the ZIP first."
    }

    Write-Installer "Searching Steam"
    $steamPaths = @(Get-SteamInstallPathsFromRegistry)

    Write-Installer "Searching MISERY"
    $libraryPaths = @(Get-SteamLibraryPaths -SteamPaths $steamPaths)
    $gamePath = Find-MiseryPath -Libraries $libraryPaths

    if ([string]::IsNullOrWhiteSpace($gamePath)) {
        Write-Installer "MISERY was not found automatically."
        $gamePath = Read-Host "Enter your MISERY folder path"
    } else {
        Write-Installer "Found MISERY: $gamePath"
    }

    $modsPaths = @(Validate-MiseryPath -GamePath $gamePath)

    foreach ($modsPath in $modsPaths) {
        $targetMod = Join-Path $modsPath "ClientMap"
        Write-Installer "Installing ClientMap to $modsPath"
        if (Test-Path -LiteralPath $targetMod) {
            Remove-Item -LiteralPath $targetMod -Recurse -Force
        }

        New-Item -ItemType Directory -Force -Path $targetMod | Out-Null
        Copy-Item -Path (Join-Path $sourceMod "*") -Destination $targetMod -Recurse -Force
        Enable-ModInModsTxt -ModsPath $modsPath -ModName "ClientMap"

        $diagnostic = @(
            "ClientMap install diagnostic",
            "InstalledAt=$(Get-Date -Format o)",
            "ModsPath=$modsPath",
            "ExpectedMain=$targetMod\Scripts\main.lua",
            "ExpectedBootLog=$targetMod\ClientMap_boot.log",
            "ModsTxt=$(Join-Path $modsPath 'mods.txt')",
            "ModsTxtRequiredLine=ClientMap : 1"
        )
        Set-Content -LiteralPath (Join-Path $targetMod "INSTALL_CHECK.txt") -Value $diagnostic -Encoding ASCII
    }

    Write-Installer "Done"
    foreach ($modsPath in $modsPaths) {
        Write-Installer "Installed to: $(Join-Path $modsPath 'ClientMap')"
    }
    Write-Installer "Open MISERY and look for [ClientMap] Loaded in UE4SS logs."
} catch {
    Write-Host ""
    Write-Host "[installer] ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "[installer] ClientMap was not installed." -ForegroundColor Yellow
} finally {
    Wait-BeforeExit
}
