@echo off
REM ============================================================================
REM  LCOJ - 1_VAO_PHONG_THI.bat
REM  Mo phong thi: khoa may + mo trinh duyet Kiosk + thanh giam thi noi.
REM
REM  Chi can NHAP DUP (double-click). Khong can quyen Administrator.
REM  Khong can cai dat. Khong can Internet (chi can mang LAN toi may thay).
REM ============================================================================
setlocal EnableExtensions

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%lcoj-lockdown.ps1"

if not exist "%PS_SCRIPT%" (
    echo.
    echo  [LOI] Khong tim thay lcoj-lockdown.ps1 trong cung thu muc.
    echo        Hay giai nen lai goi LCOJ-Client.zip day du.
    echo.
    pause
    exit /b 1
)

REM Kiem tra Windows PowerShell 5.1 (co san tren moi ban Windows 10/11)
if not exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
    echo.
    echo  [LOI] Khong tim thay Windows PowerShell. Windows 10/11 phai co san.
    echo.
    pause
    exit /b 1
)

REM Chay PowerShell, bo qua ExecutionPolicy cho rieng tien trinh nay (-Scope khong dung,
REM vi may co the bi dat AllSigned o pham vi Machine). -NoProfile de khong bi anh huong
REM boi profile cua may.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" ^
    -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass ^
    -File "%PS_SCRIPT%"

set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo  Da thoat phong thi.
) else if "%RC%"=="1" (
    echo  Da huy, khong vao phong thi.
) else if "%RC%"=="2" (
    echo  [LOI] Da co mot phien phong thi dang chay.
) else if "%RC%"=="3" (
    echo  [LOI] Kiem tra he thong khong dat. Lien he giam thi.
) else (
    echo  [LOI] Ma loi %RC%. Lien he giam thi.
)

echo.
echo  Nhat ky vi pham: %TEMP%\lcoj_anticheat.log
echo.
pause
exit /b %RC%
