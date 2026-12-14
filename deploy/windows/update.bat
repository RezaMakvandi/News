@echo off
setlocal
cd /d "%~dp0"

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting administrator privileges...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1"
set EXITCODE=%errorlevel%

echo.
if not "%EXITCODE%"=="0" (
  echo Update failed. Read the messages above and keep the site stopped until it is fixed.
) else (
  echo Update finished.
)
echo.
pause
exit /b %EXITCODE%
