@echo off
rem WinMigrate launcher: asks for administrator rights, then starts the PowerShell GUI.
setlocal
cd /d "%~dp0"

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Asking for administrator rights...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0WinMigrate.ps1" %*
if %errorlevel% neq 0 pause
