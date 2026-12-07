@echo off
rem Meo khinh doi - double-click de chay. Tham so: --demo, --png out.png
if "%~1"=="" (
  start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0cat.ps1"
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0cat.ps1" %*
)
