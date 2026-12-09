@echo off
rem Markdown Viewer installer (per-user, no admin rights required)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
echo.
pause
