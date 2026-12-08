@echo off
REM ============================================================================
REM  LCOJ - 1_MO_PHONG_THI.bat
REM  Bat may ao DOMjudge (an hoan toan), doi web san sang roi mo trinh duyet.
REM
REM  Chi can NHAP DUP. Khong can cai QEMU, khong can quyen Administrator.
REM
REM  Tang toc:
REM    - Neu Windows co "Windows Hypervisor Platform" (WHPX) -> dung WHPX (nhanh).
REM    - Neu khong -> tu dong dung TCG (phan mem). Cham hon nhung van chay.
REM
REM  Cong: localhost:8080  ->  may ao :80
REM  Monitor: 127.0.0.1:4444  (de 2_TAT_PHONG_THI.bat gui ACPI shutdown)
REM ============================================================================
setlocal EnableExtensions EnableDelayedExpansion

set "ROOT=%~dp0"
set "QEMU_DIR=%ROOT%qemu"
set "QEMU_EXE=%QEMU_DIR%\qemu-system-x86_64.exe"
set "IMAGE=%ROOT%lcoj-domjudge.qcow2"
set "PIDFILE=%ROOT%.qemu.pid"
set "LOGFILE=%ROOT%qemu-console.log"
set "ACCELFILE=%ROOT%.qemu-accel.txt"
set "PORT=8080"
set "MONPORT=4444"
set "RAM_MB=3072"

echo.
echo  ================================================================
echo   L C O J   -   M O   P H O N G   T H I
echo  ================================================================
echo.

REM ---------------------------------------------------------------- kiem tra
if not exist "%QEMU_EXE%" (
    echo  [LOI] Khong tim thay qemu-system-x86_64.exe
    echo        Duong dan mong doi: %QEMU_EXE%
    echo        Hay giai nen lai goi LCOJ-Portable-Windows.zip day du.
    echo.
    pause
    exit /b 1
)

if not exist "%IMAGE%" (
    echo  [LOI] Khong tim thay lcoj-domjudge.qcow2
    echo        Duong dan mong doi: %IMAGE%
    echo.
    pause
    exit /b 1
)

REM May ao dang chay chua?
if exist "%PIDFILE%" (
    set "OLDPID="
    set /p OLDPID=<"%PIDFILE%"
    if defined OLDPID (
        tasklist /FI "PID eq !OLDPID!" 2>nul | find /I "!OLDPID!" >nul
        if not errorlevel 1 (
            echo  [CANH BAO] May ao dang chay san (PID !OLDPID!).
            echo              Neu trinh duyet chua mo, doi them vai giay.
            goto :mo_trinh_duyet
        )
    )
    del /Q "%PIDFILE%" >nul 2>&1
)

REM Cong 8080 / 4444 dang bi chiem boi ung dung khac?
netstat -ano | findstr /R /C:":%PORT% .*LISTENING" >nul
if not errorlevel 1 (
    echo  [LOI] Cong %PORT% dang bi mot ung dung khac chiem.
    netstat -ano | findstr /R /C:":%PORT% .*LISTENING"
    echo.
    echo        Hay tat ung dung do (thuong la mot may ao khac) roi chay lai.
    echo.
    pause
    exit /b 1
)

REM ---------------------------------------------------- chon tang toc (accel)
set "ACCEL=tcg"
set "QEMU_ACCEL=-accel tcg,thread=multi"
set "QEMU_CPU=-cpu max"

"%QEMU_EXE%" -accel help >"%ACCELFILE%" 2>nul
findstr /I /C:"whpx" "%ACCELFILE%" >nul 2>&1
if not errorlevel 1 (
    set "ACCEL=whpx"
    set "QEMU_ACCEL=-accel whpx"
    set "QEMU_CPU="
)

if "%ACCEL%"=="whpx" (
    echo  Tang toc: WHPX ^(Windows Hypervisor Platform^) - nhanh.
) else (
    echo  Tang toc: TCG ^(phan mem^) - cham hon WHPX nhung khong can cai them gi.
    echo  Ghi chu: may cham se chop bai lau hon. Neu can nhanh, nho quan tri
    echo         vien bat "Windows Hypervisor Platform" trong Windows Features.
)

REM ---------------------------------------------------------------- khoi dong
echo.
echo  Dang bat may ao (an). Vui long doi 20-60 giay...
echo  Log: %LOGFILE%
echo.

if exist "%LOGFILE%" del /Q "%LOGFILE%" >nul 2>&1

call :chay_qemu "%QEMU_ACCEL%" "%QEMU_CPU%"
if not errorlevel 1 goto :lay_pid

REM Neu WHPX khoi dong that bai, tu dong lui ve TCG
if /I not "%ACCEL%"=="whpx" goto :that_bai

echo.
echo  [CANH BAO] WHPX khong khoi dong duoc, tu dong chuyen sang TCG...
set "ACCEL=tcg"
set "QEMU_ACCEL=-accel tcg,thread=multi"
set "QEMU_CPU=-cpu max"
timeout /t 2 /nobreak >nul
call :chay_qemu "%QEMU_ACCEL%" "%QEMU_CPU%"
if not errorlevel 1 goto :lay_pid

:that_bai
echo.
echo  [LOI] Khong khoi dong duoc QEMU.
echo        Xem file log: %LOGFILE%
echo.
echo  Goi y:
echo    - Kiem tra con du RAM trong (can khoang 3.5 GB).
echo    - Tat cac ung dung nang (Chrome nhieu tab, Zalo, ...).
echo    - Thu chay lai bang quyen Administrator (chuot phai - Run as admin).
echo.
pause
exit /b 1

:chay_qemu
REM %1 = -accel ...   %2 = -cpu ... (co the rong)
start "" /B "%QEMU_EXE%" ^
    -name "LCOJ-DOMjudge" ^
    -machine q35 ^
    %~1 %~2 ^
    -smp 4 ^
    -m %RAM_MB% ^
    -drive file="%IMAGE%",if=virtio,format=qcow2,cache=writeback ^
    -netdev user,id=net0,hostfwd=tcp::%PORT%-:80 ^
    -device virtio-net-pci,netdev=net0 ^
    -monitor tcp:127.0.0.1:%MONPORT%,server,nowait ^
    -display none ^
    -serial file:"%LOGFILE%" ^
    -rtc base=localtime

if errorlevel 1 exit /b 1

REM Cho 5 giay roi kiem tra tien trinh con song khong (QEMU thoat ngay = loi)
timeout /t 5 /nobreak >nul
tasklist /FI "IMAGENAME eq qemu-system-x86_64.exe" 2>nul | find /I "qemu-system-x86_64.exe" >nul
if errorlevel 1 exit /b 1
exit /b 0

REM ======================================================================
REM  Cac nhan duoi day PHAI nam sau "exit /b 0" o tren, neu khong luong
REM  chinh se chay tiep vao chuong trinh con (:chay_qemu) va hong.
REM ======================================================================

REM ---------------------------------------------------------------- lay PID
:lay_pid
set "QPID="
for /f "usebackq tokens=2 delims=," %%A in (`tasklist /FI "IMAGENAME eq qemu-system-x86_64.exe" /FO CSV /NH 2^>nul`) do (
    set "QPID=%%~A"
)
if defined QPID (
    >"%PIDFILE%" echo !QPID!
    echo  May ao da khoi dong (PID !QPID!).
) else (
    echo  [CANH BAO] Khong lay duoc PID, nhung 2_TAT_PHONG_THI.bat van tim
    echo             duoc may ao theo ten tien trinh.
)

REM ---------------------------------------------------------------- doi web
:mo_trinh_duyet
echo.
echo  Dang doi DOMjudge san sang (toi da 210 giay)...
set /A DEM=0

:doi_web
set /A DEM+=1
powershell -NoLogo -NoProfile -Command ^
  "try { $r = Invoke-WebRequest -Uri 'http://localhost:%PORT%/' -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop; if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 500) { exit 0 } else { exit 1 } } catch { exit 1 }"
if not errorlevel 1 goto :web_san_sang

if %DEM% GEQ 70 goto :web_het_gio
timeout /t 3 /nobreak >nul
goto :doi_web

:web_san_sang
echo.
echo.
echo  ================================================================
echo   [OK] PHONG THI DA SAN SANG
echo  ================================================================
echo.
echo   Trang quan tri : http://localhost:%PORT%/
echo   Tai khoan      : admin / lcoj2026
echo   IP may nay     : chay "ipconfig" de xem IPv4 (vi du 192.168.1.100)
echo   Hoc sinh tai   : http://^<IP_MAY_THAY^>:8080/client/LCOJ-Client.zip
echo.
echo   Tat phong thi  : chay file 2_TAT_PHONG_THI.bat
echo.
start "" "http://localhost:%PORT%/"
echo   ^(Da mo trinh duyet. Co the dong cua so nay, may ao van chay.^)
echo.
pause
exit /b 0

:web_het_gio
echo.
echo.
echo  [CANH BAO] Chua truy cap duoc http://localhost:%PORT%/ sau 210 giay.
echo.
echo  Cac buoc kiem tra:
echo    1. Xem file %LOGFILE% (loi boot cua may ao).
echo    2. Chay 2_TAT_PHONG_THI.bat de tat han may ao roi thu lai.
echo    3. Dam bao con khoang 3.5 GB RAM trong.
echo    4. Lan dau chay co the cham hon vi Windows Defender quet file image.
echo.
pause
start "" "http://localhost:%PORT%/"
echo.
pause
exit /b 1
