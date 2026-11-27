@echo off
chcp 65001 >nul
title DeskPilot - 开启 npm 双因素认证
cd /d "%~dp0.."

set "NODE_DIR=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin"
set "NODE=%NODE_DIR%\node.exe"
set "PNPM=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\pnpm\bin\pnpm.mjs"
set "PATH=%NODE_DIR%;%PATH%"

echo ============================================================
echo   开启 npm 双因素认证（2FA）
echo   二维码和密钥只显示在本窗口，不会上传到任何地方。
echo ============================================================
echo.

echo [1/2] 检查登录状态...
"%NODE%" "%PNPM%" dlx npm@11 whoami --registry https://registry.npmjs.org/
if errorlevel 1 (
  echo.
  echo       还没登录。先双击同一目录下的 login.cmd 完成登录，再回来双击本文件。
  echo.
  pause
  exit /b 1
)

echo.
echo [2/2] 开启 2FA（模式：auth-and-writes，发布时需输验证码）...
echo.
echo       接下来终端里会显示一个二维码和一串密钥：
echo       1. 手机验证器 App 里添加账户，扫码
echo       2. 把 App 显示的 6 位数字填进这里
echo       3. 开启完成后，在 npm 网页上把恢复码存好
echo.
"%NODE%" "%PNPM%" dlx npm@11 profile enable-2fa auth-and-writes --registry https://registry.npmjs.org/

echo.
echo ============================================================
echo   做完后回到对话里说一声，然后双击 publish.cmd 发布。
echo ============================================================
echo.
pause