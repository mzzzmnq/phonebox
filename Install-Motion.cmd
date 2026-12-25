@echo off
setlocal
pushd "%~dp0" || exit /b 1
set "ps=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "ps=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%ps%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0stable\Install-Motion.ps1" %*
set "result=%errorlevel%"
popd
if not "%result%"=="0" echo PhoneBox Motion installation failed. See the message above.
if "%~1"=="" pause
exit /b %result%
