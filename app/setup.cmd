@echo off
setlocal
call "%~dp0start.cmd" --setup %*
set "FOREVER_AH_EXIT=%errorlevel%"
echo.
if "%FOREVER_AH_EXIT%"=="0" echo Setup finished. Run start.cmd to monitor the Auction House.
pause
exit /b %FOREVER_AH_EXIT%
