@echo off
REM ============================================================================
REM  LCOJ - 1_MO_PHONG_THI.bat
REM  Bat may ao DOMjudge (an hoan toan), doi web san sang roi mo trinh duyet.
REM
REM  Chi can NHAP DUP. Khong can cai QEMU, khong can quyen Administrator.
REM
REM  Cong: localhost:8080 -> may ao :80
REM  Monitor: 127.0.0.1:4444 (de 2_TAT_PHONG_THI.bat gui ACPI shutdown)
REM
REM  ---------------------------------------------------------------------------
REM  SUA LAN 2026-12: cua so hien ra roi TAT PHUP sau vai mili giay.
REM
REM  Nguyen nhan: `goto` nam TRONG khoi ngoac long nhieu cap, vi du
REM      if exist "%PIDFILE%" (
REM          if defined OLDPID (
REM              if not errorlevel 1 (
REM                  [lenh nhay toi nhan]     <- SAI (nam trong khoi ngoac)
REM              )
REM          )
REM      )
REM  Khi CMD gap `goto` ben trong khoi ngoac, no phai thoat khoi toan bo
REM  khoi nhoang da duoc phan tich truoc do; ngu canh `setlocal` bi mat va
REM  script ket thuc BAT NGO -> khong bao gio toi `pause` -> cua so dong ngay.
REM
REM  Da sua: MOI `goto` nam o cap ngoai cung. Bat ky khoi ngoac nao can
REM  "thoat som" thi chi dat BIEN, roi kiem tra bien do SAU khi khoi dong.
REM ============================================================================
setlocal EnableExtensions EnableDelayedExpansion

REM  cd /d "%~dp0": UAC (RunAs) dat working directory ve C:\Windows\System32.
REM  Khong cd thi QEMU khong tim thay file .qcow2 va chet im lang.
REM  Phai co ca o day LAN trong nhanh :fw_only ben duoi.
cd /d "%~dp0"

set "ROOT=%~dp0"
set "QEMU_DIR=%ROOT%qemu"
set "QEMU_EXE=%QEMU_DIR%\qemu-system-x86_64.exe"
set "IMAGE=%ROOT%lcoj-domjudge.qcow2"
set "PIDFILE=%ROOT%.qemu.pid"
set "LOGFILE=%ROOT%qemu-console.log"
set "STARTLOG=%ROOT%lcoj-start.log"
set "ACCELFILE=%ROOT%.qemu-accel.txt"
set "PORT=8080"
set "MONPORT=4444"
set "RAM_MB=3072"
set "EXITCODE=1"

REM ============================================================================
REM  NHANH --fw-only: chi mo Firewall roi thoat.
REM
REM  Duoc goi qua Start-Process -Verb RunAs tu buoc [3b] khi may chua co
REM  quyen Admin. O day process DA elevated nen netsh tao rule duoc.
REM
REM  profile=any  : popup Firewall cua Windows thuong chi mo cho mang
REM                 Private; mang phong may/Wi-Fi hay bi xep Public -> hoc
REM                 sinh van bi chan. any = mo cho ca Public.
REM  remoteip=LocalSubnet : chi cho phep dang IP trong cung LAN, khong mo
REM                 ra Internet.
REM ============================================================================
if /i "%~1"=="--fw-only" goto :fw_only

>"%STARTLOG%" echo LCOJ 1_MO_PHONG_THI - log chan doan
>>"%STARTLOG%" echo Thoi gian : %DATE% %TIME%
>>"%STARTLOG%" echo Thu muc   : %ROOT%

echo.
echo  ================================================================
echo   L C O J   -   M O   P H O N G   T H I
echo  ================================================================
echo.

REM ==========================================================================
REM  1. KIEM TRA FILE BAT BUOC
REM ==========================================================================
set "THIEU="
if not exist "%QEMU_EXE%" set "THIEU=%THIEU% qemu-system-x86_64.exe"
if not exist "%IMAGE%"    set "THIEU=%THIEU% lcoj-domjudge.qcow2"
if not exist "%QEMU_DIR%\share" set "THIEU=%THIEU% qemu\share"

if not "%THIEU%"=="" goto :loi_thieu_file

REM ==========================================================================
REM  2. MAY AO DANG CHAY SAN?
REM     Dat co trong khoi, kiem tra SAU khoi (khong nhay trong khoi).
REM ==========================================================================
set "OLD_RUNNING=0"
set "OLDPID="

for /f "usebackq delims=" %%P in (`powershell -NoLogo -NoProfile -Command "$p = Get-Process -Name 'qemu-system-x86_64' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($p) { $p.Id }" 2^>nul`) do (
    set "OLDPID=%%P"
    set "OLD_RUNNING=1"
)

if "%OLD_RUNNING%"=="1" (
    >"%PIDFILE%" echo !OLDPID!
)

if "%OLD_RUNNING%"=="1" goto :may_dang_chay

if exist "%PIDFILE%" del /Q "%PIDFILE%" >nul 2>&1

REM ==========================================================================
REM  3. CONG 8080 BI CHIEM?
REM ==========================================================================
set "PORT_BUSY=0"
REM  CHI khop trang thai LISTENING. Neu chi findstr ":%PORT%" thi mot ket
REM  noi OUTBOUND cua trinh duyet toi mot cong 8080 nao do cung khop ->
REM  script tuong nham may thay dang bi chiem cong va dung vo co.
netstat -ano | %SystemRoot%\System32\findstr.exe /R /C:":%PORT% .*LISTENING" >nul
if not errorlevel 1 set "PORT_BUSY=1"

if "%PORT_BUSY%"=="1" goto :loi_cong_biem

REM ==========================================================================
REM  3b. WINDOWS FIREWALL: MO CONG %PORT% CHO MANG LAN
REM
REM  Vi sao can: may giao vien thuong bat Windows Defender Firewall o che do
REM  "Public" (mang truong hoc hay bi nhan la Public). Khi do moi ket noi
REM  vao tu may hoc sinh deu bi CHAN, du QEMU dang listen.
REM  Trieu chung: may giao vien vao http://localhost:%PORT%/ duoc, nhung hoc
REM  sinh vao http://<IP>:%PORT%/ thi khong ket noi duoc.
REM
REM  netsh can quyen Admin. Script nay co the chay KHONG co Admin -> khi do
REM  netsh that bai. TA KHONG DUOC CHAN GIAO VIEN: chi canh bao ro rang va
REM  tiep tuc (fail-open).
REM
REM  LUU Y CU PHAP: KHONG duoc dung dau ^ noi dong BEN TRONG khoi ( ... ),
REM  vi CMD xu ly dau ^ khac nhau o trong/ngoai khoi. De an toan, ta goi
REM  netsh tren MOT dong va dung bien cho ket qua.
REM ==========================================================================
echo.
echo  [3b] Cau hinh Windows Firewall cho cong %PORT% ...

set "FW_EXIST=0"
netsh advfirewall firewall show rule name="LCOJ-8080" >nul 2>&1
if not errorlevel 1 set "FW_EXIST=1"

if "%FW_EXIST%"=="1" goto :fw_xong

REM --- Chua co rule: thu tao truc tiep (co the da la Admin) -------------
set "FW_ADD=0"
netsh advfirewall firewall add rule name="LCOJ-8080" dir=in action=allow protocol=TCP localport=%PORT% profile=any remoteip=LocalSubnet description="LCOJ phong thi" >nul 2>&1
if not errorlevel 1 set "FW_ADD=1"

if "%FW_ADD%"=="1" goto :fw_xong

REM --- Van chua duoc: tu xin quyen Admin MOT LAN, chi cho buoc nay ------
echo.
echo  [3b] Can quyen Admin mot lan de mo Firewall cho cong %PORT%.
echo       Windows se hien hop thoai UAC - hay bam "Yes".
>>"%STARTLOG%" echo [3b] Dang xin quyen Admin qua UAC (--fw-only) ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath '%~f0' -ArgumentList '--fw-only' -Verb RunAs -Wait -ErrorAction Stop } catch { exit 1 }" >nul 2>&1

REM Kiem tra lai sau khi tien trinh elevated chay xong.
netsh advfirewall firewall show rule name="LCOJ-8080" >nul 2>&1
if not errorlevel 1 set "FW_ADD=1"

:fw_xong
set "FW_OK=0"
if "%FW_EXIST%"=="1" set "FW_OK=1"
if "%FW_ADD%"=="1" set "FW_OK=1"

if "%FW_OK%"=="1" goto :fw_bao_ok

echo       [CANH BAO] Van chua mo duoc Firewall.
echo                  May hoc sinh se KHONG ket noi duoc vao IP may thay.
echo                  Cach xu ly:
echo                    1. Chuot phai 1_MO_PHONG_THI.bat  -^>  Run as administrator
echo                       (chi lan dau; cac lan sau khong can)
echo                    2. Hoac mo tay: Windows Security - Firewall - Advanced
echo                       settings - Inbound Rules - New Rule - Port - TCP %PORT%
>>"%STARTLOG%" echo [3b] Firewall rule LCOJ-8080 : THAT BAI (ke ca sau UAC)
goto :fw_het

:fw_bao_ok
echo       [OK] Da mo cong %PORT% cho mang LAN.
>>"%STARTLOG%" echo [3b] Firewall rule LCOJ-8080 : OK

:fw_het
echo.

REM ==========================================================================
REM  4. CHON TANG TOC
REM ==========================================================================
set "ACCEL=tcg"
set "QEMU_ACCEL=-accel tcg,thread=multi"
REM -cpu max: cho QEMU dung toi da tap lenh (TCG khong co accel phan cung).
REM svm=off: tat co AMD-V (may that Intel khong co -> QEMU canh bao 4 dong).
REM  KHONG dung "-cpu max,svm=off": svm la prop rieng cua CPU AMD,
REM  QEMU co the tu choi -> thoat ngay. TCG chi can CPU mac dinh.
set "QEMU_CPU=-cpu max"

if exist "%ACCELFILE%" del /Q "%ACCELFILE%" >nul 2>&1
REM -display none la BAT BUOC: khong co no QEMU nap SDL3.dll, ma goi
REM QEMU portable KHONG co SDL3.dll -> dialog "Failed loading SDL3
REM library" chan ngang va file do tang toc bi rong (0 KB).
REM -machine none: chi hoi tang toc, khong can khoi tao may ao.
"%QEMU_EXE%" -machine none -display none -accel help >"%ACCELFILE%" 2>nul
set "PROBE_RC=!errorlevel!"

REM ---------------------------------------------------------------------
REM  CHAN DOAN: neu QEMU khong chay duoc thi bao NGAY va RO RANG.
REM  Truoc day probe that bai trong IM LANG -> den lenh chay that moi
REM  phat hien, va nguoi dung chi thay "khong lam gi" -> kho debug.
REM
REM  Ma loi Windows hay gap (hex -> errorlevel la so AM, nen phai so
REM  sanh bang chuoi, KHONG dung "if errorlevel" vi no chi kiem tra >= 1):
REM    0xC0000142  STATUS_DLL_INIT_FAILED   - mot DLL nap duoc nhung
REM                                           DllMain that bai. Thuong do
REM                                           Windows Defender cach ly file
REM                                           .dll, hoac thieu VC++ Redist.
REM    0xC0000135  STATUS_DLL_NOT_FOUND    - thieu han mot DLL
REM    0xC0000005  STATUS_ACCESS_VIOLATION - xung dot phan mem diet virus
REM ---------------------------------------------------------------------
if not "!PROBE_RC!"=="0" goto :probe_that_bai
if not exist "%ACCELFILE%" goto :probe_that_bai

set "HAS_WHPX=0"
if exist "%ACCELFILE%" (
    findstr /I /C:"whpx" "%ACCELFILE%" >nul 2>&1
    if not errorlevel 1 set "HAS_WHPX=1"
)

if "%HAS_WHPX%"=="1" (
    set "ACCEL=whpx"
    set "QEMU_ACCEL=-accel whpx"
    REM -cpu host: may ao dung DUNG tap lenh cua CPU that.
    REM Truoc day de QEMU tu chon CPU ao -> no quang cao co "svm"
    REM (AMD Virtualization) du host khong bat, sinh ra 4 dong canh bao:
    REM   warning: host doesn't support requested feature: ...ECX.svm [bit 2]
    REM Cac dong do VO HAI nhung lam giao vien lo lang. -cpu host bo het.
    set "QEMU_CPU=-cpu host"
    echo  Tang toc: WHPX ^(Windows Hypervisor Platform^) - nhanh.
) else (
    echo  Tang toc: TCG ^(phan mem^) - cham hon WHPX nhung khong can cai them gi.
    echo  Ghi chu: may cham se chop bai lau hon. Neu can nhanh, nho quan tri
    echo         vien bat "Windows Hypervisor Platform" trong Windows Features.
)

>>"%STARTLOG%" echo ACCEL: %ACCEL%
>>"%STARTLOG%" echo QEMU_ACCEL: %QEMU_ACCEL%
>>"%STARTLOG%" echo QEMU_CPU: %QEMU_CPU%

REM ==========================================================================
REM  5. KHOI DONG
REM ==========================================================================
echo.
echo  Dang bat may ao (an). Vui long doi 20-60 giay...
echo  Log may ao: %LOGFILE%
echo.

if exist "%LOGFILE%" del /Q "%LOGFILE%" >nul 2>&1

call :chay_qemu "%QEMU_ACCEL%" "%QEMU_CPU%"
set "QEMU_RC=!errorlevel!"

if "!QEMU_RC!"=="0" goto :lay_pid

if /I "%ACCEL%"=="whpx" goto :whpx_that_bai
goto :tthat_bai

:probe_that_bai
echo.
echo  ================================================================
echo   [LOI] KHONG CHAY DUOC QEMU tren may nay.
echo  ================================================================
echo.
echo   File : %QEMU_EXE%
echo   Ma loi : !PROBE_RC!
if "!PROBE_RC!"=="-1073741502" (
    echo   Dich nghia: 0xC0000142 STATUS_DLL_INIT_FAILED
    echo               Mot thu vien .dll da nap duoc nhung khoi tao that bai.
)
if "!PROBE_RC!"=="-1073741515" (
    echo   Dich nghia: 0xC0000135 STATUS_DLL_NOT_FOUND
    echo               Thieu mot thu vien .dll ma QEMU can.
)
if "!PROBE_RC!"=="-1073741819" (
    echo   Dich nghia: 0xC0000005 STATUS_ACCESS_VIOLATION
    echo               Xung dot voi phan mem bao mat / diet virus.
)
echo.
echo   Cach xu ly (thu lan luot):
echo     0. KIEM TRA NGAY: trong thu muc qemu\ co file SDL3.dll khong?
echo        - Neu CO file SDL2.dll nhung KHONG co SDL3.dll: goi QEMU bi thieu
echo          file. Loi nay da biet tu 4 du an khac (VICE, WinQEMU, EdgeTX).
echo          Tai SDL3.dll 64-bit tai:
echo            https://github.com/libsdl-org/SDL/releases/tag/release-3.4.22
echo          roi chep SDL3.dll vao thu muc qemu\ (canh qemu-system-x86_64.exe).
echo     1. Windows Defender co the da CACH LY mot file .dll trong qemu\.
echo        Mo Windows Security - Protection history - xem muc "Quarantined".
echo        Neu thay file QEMU: chon Restore, roi them qemu\ vao Exclusions.
echo     2. Giai nen LAI goi zip vao thu muc NGAN, KHONG DAU, vi du D:\LCOJ\HOST
echo        (duong dan dai hoac co dau tieng Viet cung gay loi nap DLL).
echo     3. Cai Microsoft Visual C++ Redistributable 2015-2022 (x64):
echo        https://aka.ms/vs/17/release/vc_redist.x64.exe
echo     4. Tam tat phan mem diet virus ben thu 3 roi chay lai.
echo.
echo   File chan doan: %STARTLOG%
goto :ket_thuc

:whpx_that_bai
echo.
echo  [CANH BAO] WHPX khong khoi dong duoc. Thu lai voi TCG...
set "ACCEL=tcg"
set "QEMU_ACCEL=-accel tcg,thread=multi"
REM  KHONG dung "-cpu max,svm=off": svm la prop rieng cua CPU AMD,
REM  QEMU co the tu choi -> thoat ngay. TCG chi can CPU mac dinh.
set "QEMU_CPU=-cpu max"
timeout /t 2 /nobreak >nul
call :chay_qemu "%QEMU_ACCEL%" "%QEMU_CPU%"
set "QEMU_RC=!errorlevel!"

if "!QEMU_RC!"=="0" goto :lay_pid

:tthat_bai
echo.
echo  [LOI] Khong khoi dong duoc QEMU.
echo.
if exist "%LOGFILE%" (
    echo  ---- 20 dong cuoi cua qemu-console.log ----
    powershell -NoLogo -NoProfile -Command "Get-Content -LiteralPath '%LOGFILE%' -Tail 20 -ErrorAction SilentlyContinue"
    echo  -------------------------------------------
    echo.
)
echo  Goi y:
echo    - Kiem tra con du RAM trong ^(can khoang 3.5 GB^).
echo    - Tat cac ung dung nang ^(Chrome nhieu tab, Zalo, ...^).
echo    - Thu chay lai bang quyen Administrator ^(chuot phai - Run as admin^).
echo    - Xem file chan doan: %STARTLOG%
goto :ket_thuc

REM ==========================================================================
REM  Chuong trinh con: khoi dong QEMU, kiem tra no con song.
REM  %1 = -accel ...   %2 = -cpu ... (co the rong)
REM ==========================================================================
:chay_qemu
REM `start ""` : doi so trong ngoac kep DAU TIEN la TITLE, nen phai co "".
REM
REM KHONG dung `/B`. `/B` chay QEMU trong CHINH console nay, dung chung
REM stdin. QEMU 11.x co monitor tren stdio nen no an het phim go vao;
REM khi do `pause` o cuoi script khong bao gio tra ve, phai bam Ctrl+C va
REM hien ra "Terminate batch job (Y/N)?". Bo `/B` thi QEMU co console rieng
REM va `pause` hoat dong binh thuong.
>>"%STARTLOG%" echo ---- LENH QEMU ----
>>"%STARTLOG%" echo EXE  : %QEMU_EXE%
REM Dem so DLL trong qemu\ - neu 0 thi goi bi thieu file
set "DLL_COUNT=0"
for %%F in ("%QEMU_DIR%\*.dll") do set /A DLL_COUNT+=1
>>"%STARTLOG%" echo DLL trong qemu\: !DLL_COUNT!
>>"%STARTLOG%" echo ARGS : %~1 %~2 -smp 4 -m %RAM_MB%
>>"%STARTLOG%" echo QMP  : tcp:127.0.0.1:%MONPORT%,server,nowait
>>"%STARTLOG%" echo ---- HET ----
REM ------------------------------------------------------------------
REM  MOT CONG QMP DUY NHAT (%MONPORT%) cho 2_TAT_PHONG_THI.bat.
REM  LOI CU (ban 38): -monitor tcp:127.0.0.1:4444 VA
REM      -qmp tcp:127.0.0.1:4444 cung tro ve MOT cong.
REM  => QEMU khong bind duoc cong thu hai, thoat NGAY khi khoi dong.
REM     Trieu chung: START_RC=0 (lenh `start` thanh cong) nhung sau 8
REM     giay khong con qemu-system-x86_64.exe -> "[LOI] Khong khoi dong
REM     duoc QEMU". Da xac nhan bang lcoj-start.log tren may that.
REM  -monitor da bo: khong con tac dung (dieu khien qua QMP), va chinh
REM  no la thu chiem cong 4444.
REM ------------------------------------------------------------------
start "" /MIN "%QEMU_EXE%" ^
    -name "LCOJ-DOMjudge" ^
    -machine q35 ^
    %~1 %~2 ^
    -smp 4 ^
    -m %RAM_MB% ^
    -drive "file=%IMAGE%,if=virtio,format=qcow2,cache=writeback" ^
    -netdev user,id=net0,hostfwd=tcp:0.0.0.0:%PORT%-:8080 ^
    -device virtio-net-pci,netdev=net0 ^
    -display none ^
    -serial "file:%LOGFILE%" ^
    -qmp tcp:127.0.0.1:%MONPORT%,server,nowait ^
    -rtc base=utc,clock=host

REM ---------------------------------------------------------------------
REM  KHONG dung "if errorlevel 1": Windows tra ma loi la SO AM
REM  (0xC0000142 = -1073741502), va "-1073741502 >= 1" la SAI nen lenh
REM  nay khong bao gio kich hoat. Phai so sanh CHUOI voi "0".
REM ---------------------------------------------------------------------
set "START_RC=!errorlevel!"
>>"%STARTLOG%" echo START_RC: !START_RC!
if not "!START_RC!"=="0" (
    >>"%STARTLOG%" echo [LOI] start khong khoi dong duoc QEMU
    exit /b 1
)

REM Cho 4 giay de bo qua truong hop QEMU thoat ngay lap tuc khi khoi tao,
REM sau do kiem tra tien trinh qemu-system-x86_64 hoac cong QMP/HTTP trong toi da 10 giay.
timeout /t 4 /nobreak >nul
powershell -NoLogo -NoProfile -Command ^
  "$ok = $false; for ($i = 0; $i -lt 10; $i++) { $p = Get-Process -Name 'qemu-system-x86_64' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($p) { $ok = $true; break }; try { $c = New-Object System.Net.Sockets.TcpClient; $c.Connect('127.0.0.1', %MONPORT%); $c.Close(); $ok = $true; break } catch {}; try { $r = Invoke-WebRequest -Uri 'http://127.0.0.1:%PORT%/login' -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop; $ok = $true; break } catch {}; Start-Sleep -Seconds 1 }; if ($ok) { exit 0 } else { exit 1 }" >nul 2>&1
if errorlevel 1 (
    >>"%STARTLOG%" echo [LOI] sau khi khoi dong khong thay qemu-system-x86_64 va cong %MONPORT%/%PORT% khong phan hoi
    >>"%STARTLOG%" echo        QEMU da thoat ngay khi khoi dong.
    REM ---- Bang chung de biet QEMU chet vi gi ----
    if exist "%LOGFILE%" (
        >>"%STARTLOG%" echo ---- 20 dong cuoi qemu-console.log ----
        powershell -NoLogo -NoProfile -Command ^
          "Get-Content -LiteralPath '%LOGFILE%' -Tail 20 -ErrorAction SilentlyContinue | Out-File -LiteralPath '%STARTLOG%' -Append -Encoding utf8" 2>nul
        >>"%STARTLOG%" echo ---- HET console ----
    ) else (
        >>"%STARTLOG%" echo        (khong co qemu-console.log - QEMU chua kip mo file)
    )
    REM In ra man hinh cho giao vien thay ngay
    if exist "%LOGFILE%" (
        echo.
        echo  ---- 20 dong cuoi qemu-console.log ----
        powershell -NoLogo -NoProfile -Command ^
          "Get-Content -LiteralPath '%LOGFILE%' -Tail 20 -ErrorAction SilentlyContinue" 2>nul
        echo  -------------------------------------------
    )
    exit /b 1
)
>>"%STARTLOG%" echo [OK] QEMU dang hoat dong.
exit /b 0

REM ==========================================================================
REM  CAC NHAN DUOI DAY
REM ==========================================================================

:lay_pid
set "QPID="
for /f "usebackq delims=" %%A in (`powershell -NoLogo -NoProfile -Command "$p = Get-Process -Name 'qemu-system-x86_64' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($p) { $p.Id }" 2^>nul`) do (
    set "QPID=%%A"
)

if defined QPID (
    >"%PIDFILE%" echo !QPID!
    echo  May ao da khoi dong ^(PID !QPID!^).
) else (
    echo  [CANH BAO] Khong lay duoc PID, nhung 2_TAT_PHONG_THI.bat van tim
    echo             duoc may ao theo ten tien trinh.
)

:mo_trinh_duyet
echo.
echo  Dang doi DOMjudge san sang (toi da 210 giay)...
REM  Cho /login tra dung 200. KHONG chap nhan 404/500: trang loi khong
REM  phai la phong thi san sang.
set /A DEM=0

:doi_web
set /A DEM+=1
powershell -NoLogo -NoProfile -Command ^
  "try { $r = Invoke-WebRequest -Uri 'http://127.0.0.1:%PORT%/login' -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop; if ($r.StatusCode -eq 200) { exit 0 } else { exit 1 } } catch { exit 1 }"
if not errorlevel 1 goto :web_san_sang

if %DEM% GEQ 70 goto :web_het_gio
timeout /t 3 /nobreak >nul
goto :doi_web

:web_san_sang
set "EXITCODE=0"
echo.
echo.
echo  ================================================================
echo   [OK] PHONG THI DA SAN SANG
echo  ================================================================
echo.
echo   Trang quan tri : http://localhost:%PORT%/
echo   Tai khoan      : admin / lcoj2026
echo   IP may nay     : chay "ipconfig" de xem IPv4 (vi du 192.168.1.100)
echo   Hoc sinh tai   : http://^<IP_MAY_THAY^>:%PORT%/client/LCOJ-Client.zip
echo.
echo   Tat phong thi  : chay file 2_TAT_PHONG_THI.bat
echo.
start "" "http://localhost:%PORT%/"
echo   ^(Da mo trinh duyet. Co the dong cua so nay, may ao van chay.^)
goto :ket_thuc

:web_het_gio
echo.
echo.
echo  [CANH BAO] http://127.0.0.1:%PORT%/login CHUA tra 200 sau 210 giay.
echo.
echo  Cac buoc kiem tra:
echo    1. Xem file qemu-console.log ^(loi boot cua may ao^).
echo    2. Chay 2_TAT_PHONG_THI.bat de tat han may ao roi thu lai.
echo    3. Dam bao con khoang 3.5 GB RAM trong.
echo    4. Lan dau chay co the cham hon vi Windows Defender quet file image.
echo.
if exist "%LOGFILE%" (
    echo  ---- 20 dong cuoi cua qemu-console.log ----
    powershell -NoLogo -NoProfile -Command "Get-Content -LiteralPath '%LOGFILE%' -Tail 20 -ErrorAction SilentlyContinue"
    echo  -------------------------------------------
    echo.
)
start "" "http://localhost:%PORT%/"
goto :ket_thuc

:loi_thieu_file
echo  [LOI] Thieu file hoac thu muc:%THIEU%
echo.
echo        Thu muc hien tai: %ROOT%
echo        Hay giai nen lai goi LCOJ-Portable-Windows.zip day du
echo        vao cung mot thu muc, roi chay lai file nay.
goto :ket_thuc

:may_dang_chay
echo  [CANH BAO] May ao dang chay san ^(PID %OLDPID%^).
echo              Neu trinh duyet chua mo, doi them vai giay.
echo.
goto :mo_trinh_duyet

:loi_cong_biem
echo  [LOI] Cong %PORT% dang bi mot ung dung khac chiem:
netstat -ano | %SystemRoot%\System32\findstr.exe /R /C:":%PORT% .*LISTENING"
echo.
echo        Hay tat ung dung do ^(thuong la mot may ao khac^) roi chay lai.
goto :ket_thuc

REM ==========================================================================
REM  DIEM THOAT DUY NHAT - LUON `pause` de cua so khong tat phup.
REM ==========================================================================
:ket_thuc
echo.
echo  ================================================================
if "%EXITCODE%"=="0" (
    echo   Hoan tat.
) else (
    echo   [LOI] Script dung voi ma %EXITCODE%.
)
echo  ================================================================
echo   File chan doan: %STARTLOG%
echo.
pause
exit /b %EXITCODE%

REM ============================================================================
REM  NHANH --fw-only (den day chi khi duoc goi qua UAC tu buoc [3b])
REM
REM  LUU Y: cd /d "%~dp0" PHAI co lai o day. UAC dua working directory ve
REM  C:\Windows\System32; %~dp0 van dung nhung khong duoc tin.
REM ============================================================================
:fw_only
cd /d "%~dp0"
echo.
echo  [3b] Dang mo Firewall cho cong 8080 (quyen Admin da co)...
netsh advfirewall firewall delete rule name="LCOJ-8080" >nul 2>&1
netsh advfirewall firewall add rule name="LCOJ-8080" dir=in action=allow protocol=TCP localport=8080 profile=any remoteip=LocalSubnet description="LCOJ phong thi" >nul 2>&1
if errorlevel 1 (
    echo  [LOI] netsh that bai.
    timeout /t 3 >nul
    exit /b 1
)
echo  [OK] Da mo cong 8080 cho mang LAN.
timeout /t 2 >nul
exit /b 0
