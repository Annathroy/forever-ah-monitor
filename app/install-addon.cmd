@echo off
setlocal
call "%~dp0start.cmd" --install-addon %*
set "FOREVER_AH_EXIT=%errorlevel%"
echo.
pause
exit /b %FOREVER_AH_EXIT%
