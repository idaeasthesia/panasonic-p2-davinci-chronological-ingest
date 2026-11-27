@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0p2_davinci_ingest_sync.ps1" %*
echo.
pause
