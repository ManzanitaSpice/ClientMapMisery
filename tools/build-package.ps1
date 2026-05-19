param(
    [string] $UE4SSSource,
    [switch] $SkipBuild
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
        [string] $Path,
        [Parameter(Mandatory = $true)]
        [string] $Message
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw $Message
    }
}

function Resolve-UE4SSSource {
    param([string] $RequestedPath)

    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($RequestedPath)) {
        $candidates += $RequestedPath
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UE4SS_SOURCE)) {
        $candidates += $env:UE4SS_SOURCE
    }

    $root = Get-ProjectRoot
    $candidates += @(
        (Join-Path $root "vendor\ue4ss"),
        (Join-Path $root "third_party\ue4ss"),
        (Join-Path $root "external\ue4ss")
    )

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) {
            continue
        }
        if (-not (Test-Path -LiteralPath $candidate -PathType Container)) {
            continue
        }

        $resolved = (Resolve-Path -LiteralPath $candidate).Path
        $layouts = @(
            @{
                Root = $resolved
                Dwmapi = Join-Path $resolved "dwmapi.dll"
                UE4SS = Join-Path $resolved "ue4ss"
            },
            @{
                Root = Join-Path $resolved "Binaries\Win64"
                Dwmapi = Join-Path $resolved "Binaries\Win64\dwmapi.dll"
                UE4SS = Join-Path $resolved "Binaries\Win64\ue4ss"
            }
        )

        foreach ($layout in $layouts) {
            $ue4ssDll = Join-Path $layout.UE4SS "UE4SS.dll"
            $settings = Join-Path $layout.UE4SS "UE4SS-settings.ini"
            if (
                (Test-Path -LiteralPath $layout.Dwmapi -PathType Leaf) -and
                (Test-Path -LiteralPath $ue4ssDll -PathType Leaf) -and
                (Test-Path -LiteralPath $settings -PathType Leaf)
            ) {
                return [PSCustomObject]@{
                    Root = $layout.Root
                    Dwmapi = $layout.Dwmapi
                    UE4SSDll = $ue4ssDll
                    Settings = $settings
                    UE4SSDir = $layout.UE4SS
                }
            }
        }
    }

    throw @"
[build-package] UE4SS files were not found.
Pass a portable UE4SS folder with:
  powershell -ExecutionPolicy Bypass -File tools\build-package.ps1 -UE4SSSource "C:\Path\To\UE4SS"
or set:
  `$env:UE4SS_SOURCE="C:\Path\To\UE4SS"

Expected files:
  dwmapi.dll
  ue4ss\UE4SS.dll
  ue4ss\UE4SS-settings.ini
"@
}

function Write-TextFile {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,
        [Parameter(Mandatory = $true)]
        [string] $Content
    )

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    Set-Content -LiteralPath $Path -Value $Content -Encoding ASCII
}

$root = Get-ProjectRoot
$manifestPath = Join-Path $root "manifest.json"
Assert-FileExists -Path $manifestPath -Message "[build-package] Missing manifest.json"

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$modName = [string]$manifest.name
$version = [string]$manifest.version
$gameName = if ([string]::IsNullOrWhiteSpace([string]$manifest.game)) { "MISERY" } else { [string]$manifest.game }

if ([string]::IsNullOrWhiteSpace($modName)) {
    throw "[build-package] manifest.json is missing name"
}
if ([string]::IsNullOrWhiteSpace($version)) {
    throw "[build-package] manifest.json is missing version"
}

if (-not $SkipBuild) {
    Write-Host "[build-package] Preparing base mod"
    & (Join-Path $root "tools\build.ps1") -SkipPackages
}

$distDir = Join-Path $root "dist"
$baseMod = Join-Path $distDir $modName
Assert-FileExists -Path (Join-Path $baseMod "Scripts\main.lua") -Message "[build-package] Base mod missing. Run tools\build.ps1 first."

$ue4ss = Resolve-UE4SSSource -RequestedPath $UE4SSSource

$packageName = "{0}-{1}-v{2}" -f $gameName, $modName, $version
$packageRoot = Join-Path $distDir $packageName
$zipPath = Join-Path $distDir ("{0}.zip" -f $packageName)
$win64Out = Join-Path $packageRoot "Binaries\Win64"
$ue4ssOut = Join-Path $win64Out "ue4ss"
$modsOut = Join-Path $ue4ssOut "Mods"
$modOut = Join-Path $modsOut $modName

Write-Host "[build-package] Cleaning previous package"
if (Test-Path -LiteralPath $packageRoot) {
    Remove-Item -LiteralPath $packageRoot -Recurse -Force
}
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}

Write-Host "[build-package] Creating package structure"
New-Item -ItemType Directory -Force -Path $win64Out, $ue4ssOut, $modsOut | Out-Null

Copy-Item -LiteralPath $ue4ss.Dwmapi -Destination (Join-Path $win64Out "dwmapi.dll") -Force
Copy-Item -LiteralPath $ue4ss.UE4SSDll -Destination (Join-Path $ue4ssOut "UE4SS.dll") -Force
Copy-Item -LiteralPath $ue4ss.Settings -Destination (Join-Path $ue4ssOut "UE4SS-settings.ini") -Force
Copy-Item -LiteralPath $baseMod -Destination $modOut -Recurse -Force

$readme = @"
$gameName $modName v$version

Instalacion manual sin Vortex

1. Cierra MISERY.
2. Descomprime el contenido de este ZIP dentro de la carpeta principal del juego.
3. Confirma reemplazo si Windows lo pide.
4. Inicia el juego normalmente.

Desinstalacion

1. Borra:
   Binaries\Win64\ue4ss\Mods\$modName
2. Si este era el unico mod que usaba UE4SS, tambien puedes borrar:
   Binaries\Win64\dwmapi.dll
   Binaries\Win64\ue4ss

Notas

- Este paquete no toca mods de otros usuarios.
- El instalador opcional solo copia la carpeta Binaries incluida en este ZIP.
- El desinstalador opcional borra solo el mod $modName y pregunta antes de borrar UE4SS completo.
"@
Write-TextFile -Path (Join-Path $packageRoot "README.txt") -Content $readme

$installBat = @"
@echo off
setlocal
set "SRC=%~dp0Binaries"
set "MODNAME=$modName"

if not exist "%SRC%\Win64\dwmapi.dll" (
  echo ERROR: No se encontro la carpeta Binaries junto a Install.bat.
  pause
  exit /b 1
)

set "GAME=%~1"
if "%GAME%"=="" (
  echo Arrastra la carpeta principal de MISERY sobre este BAT o escribe la ruta.
  set /p GAME=Ruta de MISERY: 
)

if "%GAME%"=="" (
  echo ERROR: No se proporciono ruta.
  pause
  exit /b 1
)

if not exist "%GAME%" (
  echo ERROR: La ruta no existe: "%GAME%"
  pause
  exit /b 1
)

echo Instalando $modName en:
echo "%GAME%"
echo.

set "TARGET_WIN64=%GAME%\Binaries\Win64"
set "TARGET_UE4SS=%TARGET_WIN64%\ue4ss"
set "TARGET_MODS=%TARGET_UE4SS%\Mods"
set "TARGET_MOD=%TARGET_MODS%\%MODNAME%"

if not exist "%TARGET_WIN64%" mkdir "%TARGET_WIN64%"
if not exist "%TARGET_UE4SS%" mkdir "%TARGET_UE4SS%"
if not exist "%TARGET_MODS%" mkdir "%TARGET_MODS%"

if not exist "%TARGET_WIN64%\dwmapi.dll" copy /y "%SRC%\Win64\dwmapi.dll" "%TARGET_WIN64%\dwmapi.dll" >nul
if not exist "%TARGET_UE4SS%\UE4SS.dll" copy /y "%SRC%\Win64\ue4ss\UE4SS.dll" "%TARGET_UE4SS%\UE4SS.dll" >nul
if not exist "%TARGET_UE4SS%\UE4SS-settings.ini" copy /y "%SRC%\Win64\ue4ss\UE4SS-settings.ini" "%TARGET_UE4SS%\UE4SS-settings.ini" >nul

robocopy "%SRC%\Win64\ue4ss\Mods\%MODNAME%" "%TARGET_MOD%" /E
if errorlevel 8 (
  echo ERROR: La copia fallo.
  pause
  exit /b 1
)

echo.
echo Instalacion terminada.
pause
"@
Write-TextFile -Path (Join-Path $packageRoot "Install.bat") -Content $installBat

$uninstallBat = @"
@echo off
setlocal

set "GAME=%~1"
if "%GAME%"=="" (
  echo Arrastra la carpeta principal de MISERY sobre este BAT o escribe la ruta.
  set /p GAME=Ruta de MISERY: 
)

if "%GAME%"=="" (
  echo ERROR: No se proporciono ruta.
  pause
  exit /b 1
)

set "MODDIR=%GAME%\Binaries\Win64\ue4ss\Mods\$modName"
set "UE4SSDIR=%GAME%\Binaries\Win64\ue4ss"
set "DWMAPI=%GAME%\Binaries\Win64\dwmapi.dll"

if exist "%MODDIR%" (
  echo Borrando mod:
  echo "%MODDIR%"
  rmdir /s /q "%MODDIR%"
) else (
  echo No se encontro el mod:
  echo "%MODDIR%"
)

echo.
choice /m "Quieres borrar UE4SS completo? Hazlo solo si era el unico mod que usaba UE4SS"
if errorlevel 2 goto done

if exist "%UE4SSDIR%" (
  rmdir /s /q "%UE4SSDIR%"
)
if exist "%DWMAPI%" (
  del /q "%DWMAPI%"
)

:done
echo.
echo Desinstalacion terminada.
pause
"@
Write-TextFile -Path (Join-Path $packageRoot "Uninstall.bat") -Content $uninstallBat

Write-Host "[build-package] Creating ZIP"
Compress-Archive -Path (Join-Path $packageRoot "*") -DestinationPath $zipPath -Force

Write-Host "[build-package] Done"
Write-Host "[build-package] Folder: $packageRoot"
Write-Host "[build-package] ZIP: $zipPath"
