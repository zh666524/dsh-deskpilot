@echo off
setlocal
cd /d "%~dp0.."

set "NODE=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin\node.exe"
set "PNPM=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\pnpm\bin\pnpm.mjs"

if not exist "%NODE%" (
  echo [ERROR] node not found: %NODE%
  pause
  exit /b 1
)

echo ============================================================
echo   DeskPilot publish  -  dsh-deskpilot@1.0.0
echo ============================================================
echo.

echo [1/2] Checking npm login...
"%NODE%" "%PNPM%" whoami --registry https://registry.npmjs.org/ >nul 2>&1
if errorlevel 1 (
  echo       Not logged in. A browser page will open: sign in and press Approve.
  echo.
  "%NODE%" "%PNPM%" login --registry https://registry.npmjs.org/
  if errorlevel 1 (
    echo.
    echo       Login failed or timed out. Double-click this file again.
    pause
    exit /b 1
  )
) else (
  echo       Already logged in.
)

echo.
echo [2/2] Publishing to npm...
echo       If it asks for an OTP, type the 6-digit code from your authenticator app.
echo.
"%NODE%" "%PNPM%" publish --access public --no-git-checks --registry https://registry.npmjs.org/
if errorlevel 1 (
  echo.
  echo       Publish failed. Send the messages above to the assistant.
  pause
  exit /b 1
)

echo.
echo ============================================================
echo   Done.
echo   Package page: https://www.npmjs.com/package/dsh-deskpilot
echo   Back in the chat, tell the assistant: published
echo ============================================================
echo.
pause