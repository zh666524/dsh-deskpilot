@echo off
setlocal

set "NODE=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin\node.exe"
set "PNPM=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\pnpm\bin\pnpm.mjs"

echo ============================================================
echo   DeskPilot  -  npm login only
echo ============================================================
echo.
echo   A browser page will open. Sign in, then press Approve.
echo.
"%NODE%" "%PNPM%" login --registry https://registry.npmjs.org/
echo.
echo ============================================================
echo   If the line above says "Logged in", it worked.
echo   Go back to the chat and say: logged in
echo   If it says timed out, just double-click this file again.
echo ============================================================
echo.
pause