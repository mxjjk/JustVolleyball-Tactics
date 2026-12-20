@echo off
setlocal
powershell.exe -NoProfile -File "%~dp0tools\install.ps1" -Game "E:\SteamLibrary\steamapps\common\just volleyball" -Restore
set "rc=%errorlevel%"
pause
exit /b %rc%
