#Requires -Version 5.1
<#
================================================================================
  LCOJ - KHOI PHUC KHAN CAP (2_THOAT_PHONG_THI)
================================================================================
  Dung khi:
    * May bi tat nguon / reset trong luc dang thi (khoi finally khong chay).
    * Script chinh bi treo hoac bi ket thuc bang Task Manager cua Admin.
    * Thanh taskbar / Start Menu khong quay lai sau khi thoat.

  File nay KHONG can mat khau, KHONG can quyen Admin, KHONG xoa du lieu.
  No chi tra may ve trang thai binh thuong:
    1. Tra DisableTaskMgr = 0, DisableLockWorkstation = 0 trong HKCU.
    2. Dong trinh duyet Kiosk con sot lai (msedge/chrome/firefox/coccoc...).
    3. Bat lai explorer.exe -> co Taskbar, Start Menu.
    4. Xoa profile tam cua trinh duyet thi trong %TEMP%.
    5. Xoa clipboard.

  Khoa chong trung: neu phong thi dang chay that (mutex dang giu), script se
  canh bao va KHONG dong trinh duyet, de tranh pha hong buoi thi.
================================================================================
#>

[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch { }

$policyKey     = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'
$kioskProfile  = Join-Path $env:TEMP 'lcoj_kiosk_profile'
$ffProfile     = Join-Path $env:TEMP 'lcoj_ff_profile'
$logFile       = Join-Path $env:TEMP 'lcoj_anticheat.log'

function Write-Step {
    param([string]$Text, [string]$Color = 'Gray')
    Write-Host ('  ' + $Text) -ForegroundColor $Color
}

function Write-LogLine {
    param([string]$Text)
    try {
        $line = '{0}  [RESTORE] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text
        Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

Write-Host ''
Write-Host '  ================================================================' -ForegroundColor DarkYellow
Write-Host '   LCOJ - KHOI PHUC PHONG THI (KHAN CAP)' -ForegroundColor Yellow
Write-Host '  ================================================================' -ForegroundColor DarkYellow
Write-Host ''

# --- 0. Kiem tra phong thi co dang chay khong ---------------------------------
$sessionRunning = $false
$probeMutex = $null
try {
    $probeMutex = New-Object System.Threading.Mutex($false, 'Local\LCOJ_Lockdown')
    $gotIt = $false
    try {
        $gotIt = $probeMutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $gotIt = $true
    }
    if (-not $gotIt) {
        $sessionRunning = $true
    }
} catch {
    $sessionRunning = $false
}

if ($sessionRunning -and -not $Force) {
    Write-Host '  [CANH BAO] Phong thi VAN DANG CHAY.' -ForegroundColor Red
    Write-Host ''
    Write-Host '  Hay uu tien bam nut [Thoat (Giam thi)] tren thanh giam thi va' -ForegroundColor Yellow
    Write-Host '  nhap mat khau de thoat dung cach. Neu that su can buoc phai khoi' -ForegroundColor Yellow
    Write-Host '  phuc cuong buc, chay lai file nay voi tham so -Force:' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '     powershell -ExecutionPolicy Bypass -File 2_THOAT_PHONG_THI.ps1 -Force' -ForegroundColor White
    Write-Host ''
    if ($probeMutex) {
        try { $probeMutex.ReleaseMutex() } catch { }
        try { $probeMutex.Dispose() } catch { }
    }
    Read-Host '  Nhan Enter de dong'
    exit 2
}

if ($probeMutex) {
    try { $probeMutex.ReleaseMutex() } catch { }
    try { $probeMutex.Dispose() } catch { }
}

# --- 1. Tra registry ----------------------------------------------------------
Write-Step '1/6  Tra DisableTaskMgr = 0 va DisableLockWorkstation = 0...'
try {
    if (Test-Path -LiteralPath $policyKey) {
        foreach ($name in @('DisableTaskMgr', 'DisableLockWorkstation')) {
            try {
                $null = Set-ItemProperty -Path $policyKey -Name $name -Value 0 -Type DWord -Force -ErrorAction Stop
                Write-LogLine ('Da tra ' + $name + ' = 0')
            } catch {
                Write-Host ('       [CANH BAO] Khong tra duoc ' + $name) -ForegroundColor DarkYellow
            }
        }
        Write-Step '     [OK] Registry da tra ve 0' 'Green'
    } else {
        Write-Step '     [OK] Khong co policy nao duoc dat (khong can tra)' 'Green'
    }
} catch {
    Write-Host ('       [CANH BAO] ' + $_.Exception.Message) -ForegroundColor DarkYellow
}

# --- 1b. Go bo firewall rule do 1_MO_PHONG_THI.bat da them --------------------
#
# 1_MO_PHONG_THI.bat (may giao vien) mo inbound TCP cho cong thi va dat ten
# quy tac LCOJ-Server-<port>. Neu may client cung chay 1_MO... (thi het nhan)
# thi rule nay nam lai. Go sach o day.
Write-Step '2/6  Go firewall rule LCOJ-Server-* ...'
$fwRemoved = 0
try {
    $fwOut = & netsh advfirewall firewall show rule name=all 2>$null | Out-String
    $names = [regex]::Matches($fwOut, 'LCOJ-Server-(\d+)') |
             ForEach-Object { $_.Value } | Select-Object -Unique
    foreach ($rn in $names) {
        try {
            & netsh advfirewall firewall delete rule name="$rn" | Out-Null
            $fwRemoved++
            Write-LogLine ('Da xoa firewall rule: ' + $rn)
        } catch {
            Write-Host ('       [CANH BAO] Khong xoa duoc rule ' + $rn) -ForegroundColor DarkYellow
        }
    }
    if ($fwRemoved -gt 0) {
        Write-Step ('     [OK] Da go ' + $fwRemoved + ' firewall rule') 'Green'
    } else {
        Write-Step '     [OK] Khong co firewall rule nao can go' 'Green'
    }
} catch {
    Write-Host ('       [CANH BAO] Khong doc duoc firewall: ' + $_.Exception.Message) -ForegroundColor DarkYellow
}

# --- 2. Dong trinh duyet Kiosk con sot ---------------------------------------
Write-Step '3/6  Dong trinh duyet Kiosk con sot lai...'
$browserNames = @('msedge', 'chrome', 'coccoc', 'firefox', 'brave', 'opera', 'vivaldi', 'operagx', 'launcher')
$closed = 0
foreach ($name in $browserNames) {
    try {
        $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
        foreach ($p in $procs) {
            try {
                $p.Kill()
                $closed++
                Write-LogLine ('Da dung ' + $p.ProcessName + ' (PID ' + $p.Id + ')')
            } catch { }
        }
    } catch { }
}
Write-Step ('     [OK] Da dong ' + $closed + ' tien trinh trinh duyet') 'Green'

# --- 4. Don tien trinh IDE con sot -------------------------------------------
#
# Phai khop voi danh sach IDE trong lcoj-lockdown.ps1 (Get-IdeCatalog), neu
# khong thi IDE hoc sinh mo luc thi se con chay sau khi thoat phong.
Write-Step '4/6  Dong cac IDE / tien trinh bien dich con sot lai...'
$ideClosed = 0
$ideProcs = @(
    'codeblocks', 'cb_console_runner', 'devcpp',
    'Code', 'clion64', 'sublime_text', 'geany', 'notepad++',
    'lazarus', 'fp', 'pycharm64', 'pycharm',
    'g++', 'gcc', 'gdb', 'mingw32-make'
)
foreach ($name in $ideProcs) {
    try {
        foreach ($p in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try { $p.Kill(); $ideClosed++ } catch { }
        }
    } catch { }
}
Write-Step ('     [OK] Da dong ' + $ideClosed + ' tien trinh IDE / bien dich') 'Green'

# --- 4. Xoa profile tam + clipboard ------------------------------------------
Write-Step '5/6  Xoa profile tam cua trinh duyet thi + clipboard...'
foreach ($p in @($kioskProfile, $ffProfile)) {
    if ($p -and (Test-Path -LiteralPath $p)) {
        try {
            Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
            Write-LogLine ('Da xoa ' + $p)
        } catch { }
    }
}
try {
    Set-Clipboard -Value $null -ErrorAction Stop
} catch {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.Clipboard]::Clear()
    } catch { }
}
Write-Step '     [OK] Da don sach' 'Green'

# --- 5. Bat lai explorer.exe / taskbar ---------------------------------------
Write-Step '6/6  Bat lai thanh Taskbar va Start Menu...'
try {
    $explorer = @(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)
    if ($explorer.Count -eq 0) {
        $null = Start-Process -FilePath 'explorer.exe' -ErrorAction SilentlyContinue
        Write-LogLine 'Da khoi dong lai explorer.exe'
        Write-Step '     [OK] Da bat lai explorer.exe' 'Green'
    } else {
        Write-Step '     [OK] explorer.exe dang chay - khong can bat lai' 'Green'
    }
} catch {
    Write-Host ('       [CANH BAO] Khong bat lai duoc explorer: ' + $_.Exception.Message) -ForegroundColor DarkYellow
}

# --- Ket thuc ----------------------------------------------------------------
Start-Sleep -Milliseconds 800
Write-Host ''
Write-Host '  ================================================================' -ForegroundColor Green
Write-Host '   [OK] MAY TINH DA VE TRANG THAI BINH THUONG' -ForegroundColor Green
Write-Host '  ================================================================' -ForegroundColor Green
Write-Host ''
Write-Step ('Nhat ky: ' + $logFile) 'DarkGray'
Write-Host ''
if (-not $Force) {
    Read-Host '  Nhan Enter de dong'
}
exit 0
