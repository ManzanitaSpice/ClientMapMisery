@echo off
setlocal
set "SCRIPT_DIR=%~dp0"
start "ClientMapOverlay" /min powershell -NoProfile -Sta -ExecutionPolicy Bypass -WindowStyle Hidden -File "%SCRIPT_DIR%ClientMapOverlay.ps1"
