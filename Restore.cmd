@echo off
setlocal DisableDelayedExpansion
set "JV_TOOL=%~dp0tools\install.ps1"
if not "%~1"=="" set "JV_GAME_DIR=%~1"
if not defined JV_GAME_DIR set /p "JV_GAME_DIR=Paste the Just Volleyball folder from Steam: "
if not defined JV_GAME_DIR exit /b 1
powershell.exe -NoProfile -Command "& $env:JV_TOOL -Game ($env:JV_GAME_DIR.Trim().Trim([char]34)) -Restore"
set "rc=%errorlevel%"
pause
exit /b %rc%
