@echo off
rem Stops MacShell and gives the normal Windows taskbar back. Safe to run any time.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0MacShell.ps1" -RestoreTaskbar
pause
