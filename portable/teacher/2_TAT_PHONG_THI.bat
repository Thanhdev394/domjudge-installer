@echo off
REM ============================================================================
REM  LCOJ - 2_TAT_PHONG_THI.bat
REM  Tat may ao DOMjudge MOT CACH AN TOAN (ACPI shutdown qua QEMU monitor).
REM
REM  KHONG tat bang cach kill tien trinh: lam vay se hong MariaDB.
REM  Script gui lenh "system_powerdown" -> Linux chay shutdown binh thuong
REM  -> MariaDB dong sach -> may ao tat.
REM
REM  Neu may ao khong tat trong 120 giay, script se hoi co buoc ep buoc khong.
REM ============================================================================
setlocal EnableExtensions EnableDelayedExpansion

set "ROOT=%~dp0"
set "PIDFILE=%ROOT%.qemu.pid"
set "MONPORT=4444"
set "PS1=%TEMP%\lcoj_monitor.ps1"

echo.
echo  ================================================================
echo   L C O J   -   T A T   P H O N G   T H I
echo  ================================================================
echo.

REM -------------------------------------------------- may ao co dang chay?
powershell -NoLogo -NoProfile -Command "if (Get-Process -Name 'qemu-system-x86_64' -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }" >nul 2>&1
if errorlevel 1 (
    echo  May ao khong chay ^(co the da tat truoc do^).
    if exist "%PIDFILE%" del /Q "%PIDFILE%" >nul 2>&1
    echo.
    pause
    exit /b 0
)

echo  Tim thay may ao dang chay.
echo  Gui tin hieu ACPI shutdown toi cong monitor %MONPORT%...
echo.

REM ---------------------------------------- tao script PowerShell gui lenh
REM
REM  SUA LAN 2026-12: thieu qmp_capabilities.
REM
REM  Giao thuc QMP (QEMU Monitor Protocol) la JSON tren tung dong. Sau khi
REM  mo socket, QEMU gui banner {"QMP":{...}}. MOI lenh deu bi tu choi cho
REM  den khi ta gui {"execute":"qmp_capabilities"}. Loi cu: gui thang
REM  "system_powerdown" (khong phai JSON) nen QMP tra loi
REM      {"error": {"class": "CommandNotFound"}}
REM  va may ao KHONG BAO GIO tat -> phai doi 120s roi taskkill /F (mat du
REM  lieu, lan sau boot phai recovery ext4/MariaDB -> cham va co the loi).
REM
REM  Dung Bounded TLS 1.2 + ASCII, gui tung lenh JSON, kiem tra phan hoi.
if exist "%PS1%" del /Q "%PS1%" >nul 2>&1
>"%PS1%" echo $ErrorActionPreference = 'Stop'
>>"%PS1%" echo $client = $null
>>"%PS1%" echo $writer = $null
>>"%PS1%" echo $reader = $null
>>"%PS1%" echo try {
>>"%PS1%" echo     $client = New-Object System.Net.Sockets.TcpClient
>>"%PS1%" echo     $client.Connect('127.0.0.1', %MONPORT%)
>>"%PS1%" echo     $stream = $client.GetStream()
>>"%PS1%" echo     $reader = New-Object System.IO.StreamReader($stream)
>>"%PS1%" echo     $writer = New-Object System.IO.StreamWriter($stream)
>>"%PS1%" echo     $writer.AutoFlush = $true
>>"%PS1%" echo     Start-Sleep -Milliseconds 300
>>"%PS1%" echo     $banner = $reader.ReadLine()
>>"%PS1%" echo     Write-Host ('  QMP banner: ' + $banner)
>>"%PS1%" echo     $writer.WriteLine('{"execute":"qmp_capabilities"}')
>>"%PS1%" echo     Start-Sleep -Milliseconds 300
>>"%PS1%" echo     $cap = $reader.ReadLine()
>>"%PS1%" echo     Write-Host ('  QMP capabilities: ' + $cap)
>>"%PS1%" echo     $writer.WriteLine('{"execute":"system_powerdown"}')
>>"%PS1%" echo     Start-Sleep -Milliseconds 500
>>"%PS1%" echo     $rsp = $reader.ReadLine()
>>"%PS1%" echo     Write-Host ('  QMP powerdown: ' + $rsp)
>>"%PS1%" echo     if ($rsp -and $rsp.Contains('"error"')) {
>>"%PS1%" echo         Write-Host '  [LOI] QMP tu choi system_powerdown.'
>>"%PS1%" echo         exit 1
>>"%PS1%" echo     }
>>"%PS1%" echo     Write-Host '  [OK] Da gui system_powerdown (ACPI).'
>>"%PS1%" echo } catch {
>>"%PS1%" echo     Write-Host ('  [LOI] ' + $_.Exception.Message)
>>"%PS1%" echo     exit 1
>>"%PS1%" echo } finally {
>>"%PS1%" echo     if ($writer) { try { $writer.Close() } catch {} }
>>"%PS1%" echo     if ($reader) { try { $reader.Close() } catch {} }
>>"%PS1%" echo     if ($client) { try { $client.Close() } catch {} }
>>"%PS1%" echo }
>>"%PS1%" echo exit 0

powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
set "SEND_RC=%ERRORLEVEL%"
del /Q "%PS1%" >nul 2>&1

if not "%SEND_RC%"=="0" goto :khong_gui_duoc

REM -------------------------------------------------- doi may ao tat han
echo.
echo  Dang doi may ao tat han (toi da 60 giay)...
set /A DEM=0

:doi_tat
set /A DEM+=1
powershell -NoLogo -NoProfile -Command "if (Get-Process -Name 'qemu-system-x86_64' -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }" >nul 2>&1
if errorlevel 1 goto :da_tat
REM  3 giay x 20 vong = 60 giay (yeu cau: doi toi da 60s truoc taskkill).
if %DEM% GEQ 20 goto :het_gio
timeout /t 3 /nobreak >nul
goto :doi_tat

goto :eof

REM ======================================================================
REM  Cac nhan duoi day phai nam sau luong chinh (co "exit" hoac goto :eof).
REM ======================================================================

:da_tat
if exist "%PIDFILE%" del /Q "%PIDFILE%" >nul 2>&1
echo.
echo  ================================================================
echo   [OK] PHONG THI DA TAT AN TOAN
echo  ================================================================
echo.
echo   Du lieu bai thi va database duoc dong sach.
echo   Co the rut dien / tat may tinh.
echo.
pause
exit /b 0

:het_gio
echo.
echo  [CANH BAO] May ao van chay sau 60 giay.
echo.
echo  Co the Linux dang cham nen shutdown lau hon binh thuong.
echo  Hay doi them, hoac chon ep tat neu can gap.
echo.
choice /C YN /N /M "  Doi them 120 giay nua (N) hay Ep tat (Y)? "
if errorlevel 2 goto :doi_them
goto :ep_tat

:doi_them
set /A DEM=0
goto :doi_tat

:khong_gui_duoc
echo.
echo  [CANH BAO] Khong gui duoc lenh qua monitor.
echo             May ao co the duoc mo tu phien ban cu (khong bat monitor).
echo.
echo  Ban co muon EP TAT may ao khong? ^(co the lam hong database^)
echo  Chi nen chon Y neu may ao bi treo hoan toan.
echo.
choice /C YN /N /M "  Ep tat (Y) hay Huy (N)? "
if errorlevel 2 goto :huy
goto :ep_tat

:ep_tat
echo.
echo  Dang ep tat tien trinh QEMU...
taskkill /IM qemu-system-x86_64.exe /F >nul 2>&1
timeout /t 3 /nobreak >nul
if exist "%PIDFILE%" del /Q "%PIDFILE%" >nul 2>&1
echo.
echo  [CANH BAO] Da ep tat. Database co the bi hong neu dang ghi du lieu.
echo.
echo  Truoc khi thi lai, nen kiem tra:
echo    1. Mo phong thi lai ^(1_MO_PHONG_THI.bat^).
echo    2. Neu DOMjudge khong len duoc: khoi dong may ao co hien thi
echo       (them "-display sdl" vao lenh QEMU), dang nhap root, chay:
echo          mariadb-check --auto-repair --all-databases
echo.
pause
exit /b 1

:huy
echo.
echo  Da huy. May ao van dang chay.
echo.
pause
exit /b 0
