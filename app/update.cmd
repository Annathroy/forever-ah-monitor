@echo off
setlocal
call "%~dp0start.cmd" --update
set "FOREVER_AH_EXIT=%errorlevel%"
if "%FOREVER_AH_EXIT%"=="42" exit /b 42
pause
exit /b %FOREVER_AH_EXIT%
