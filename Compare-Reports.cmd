@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Compare-Reports.ps1"
set "exitcode=%errorlevel%"
if not "%exitcode%"=="0" (
  echo.
  echo Comparison failed with error code %exitcode%.
  pause
)
exit /b %exitcode%
