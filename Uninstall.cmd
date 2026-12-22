@echo off
rem Stops MacShell, restores the taskbar, removes the startup entry and the saved settings.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0MacShell.ps1" -Uninstall
pause
