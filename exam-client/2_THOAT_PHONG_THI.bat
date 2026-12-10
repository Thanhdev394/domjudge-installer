@echo off
REM ============================================================================
REM  LCOJ - 2_THOAT_PHONG_THI.bat
REM  Khoi phuc may ve trang thai binh thuong (khong can mat khau, khong can Admin).
REM
REM  Dung khi:
REM    - May bi tat nguon / reset trong luc dang thi.
REM    - Script chinh bi treo, hoac bi Task Manager cua Admin ket thuc.
REM    - Sau khi thoat ma khong thay thanh Taskbar / Start Menu.
REM
REM  Cach thoat dung cach: bam nut [Thoat (Giam thi)] tren thanh giam thi
REM  roi nhap mat khau lcoj2026. File nay chi la phuong an khan cap.
REM ============================================================================
setlocal EnableExtensions

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%2_THOAT_PHONG_THI.ps1"

if not exist "%PS_SCRIPT%" (
    echo.
    echo  [LOI] Khong tim thay 2_THOAT_PHONG_THI.ps1 trong cung thu muc.
    echo.
    pause
    exit /b 1
)

if not exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
    echo.
    echo  [LOI] Khong tim thay Windows PowerShell.
    echo.
    pause
    exit /b 1
)

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" ^
    -NoLogo -NoProfile -ExecutionPolicy Bypass ^
    -File "%PS_SCRIPT%" %*

exit /b %ERRORLEVEL%
