@echo off
setlocal
set "FOREVER_AH_PYTHON=%~dp0runtime\python.exe"
if not exist "%FOREVER_AH_PYTHON%" goto missing_runtime
if not exist "%~dp0app.py" goto missing_app
"%FOREVER_AH_PYTHON%" -X utf8 "%~dp0app.py" %*
set "FOREVER_AH_EXIT=%errorlevel%"
goto finish

:missing_runtime
echo The local Python runtime is missing. Restore the complete app folder.
set "FOREVER_AH_EXIT=1"
goto finish

:missing_app
echo app.py is missing. Restore the complete app folder.
set "FOREVER_AH_EXIT=1"

:finish
if "%FOREVER_AH_EXIT%"=="42" exit /b 42
if not "%FOREVER_AH_EXIT%"=="0" if "%~1"=="" pause
exit /b %FOREVER_AH_EXIT%
