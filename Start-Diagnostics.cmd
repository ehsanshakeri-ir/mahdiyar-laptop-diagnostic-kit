@echo off
setlocal
title Mahdiyar Laptop Diagnostic Kit

fltmc >nul 2>&1
if not "%errorlevel%"=="0" (
  echo Requesting administrator access...
  powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

cd /d "%~dp0"
echo.
echo Mahdiyar Laptop Diagnostic Kit
echo --------------------------------
echo The report will be saved in the Reports folder.
echo No personal files, passwords, browser history, or BitLocker recovery keys are collected.
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-MahdiyarDiagnostics.ps1"
set "exitcode=%errorlevel%"

echo.
if not "%exitcode%"=="0" (
  echo The diagnostic script ended with error code %exitcode%.
  echo Review the newest folder under Reports.
) else (
  echo Completed successfully.
)
echo.
pause
exit /b %exitcode%
