#Requires -Version 5.1
<#
================================================================================
  LCOJ - BO PHONG TOA PHONG THI  (Zero-Compile, chay duoi quyen User thuong)
================================================================================
  Duoc goi tu 1_VAO_PHONG_THI.bat.

  Script nay KHONG can quyen Administrator, KHONG can cai dat, KHONG can
  bien dich. Phan "native" (Win32 API) duoc nap bang Add-Type.

  Quy trinh:
    1. Hoi Ho ten / SBD va IP may chu giao vien.
    2. Kiem tra he thong (man hinh, do phan giai, VM/RDP, LAN, trinh duyet, IDE).
    3. Khoa may: tat Task Manager, xoa clipboard, tat explorer, mo IDE + trinh
       duyet Kiosk, bat thanh giam thi noi (TopMost) va vong lap giam sat.
    4. Thoat: chi khi bam nut [Thoat (Giam thi)] va nhap dung mat khau.

  AN TOAN: moi thay doi tren may deu nam trong khoi try/finally. Du xay ra loi
  bat ngo, khoi finally van tra registry = 0, khoi phuc do phan giai va bat lai
  explorer.exe. Khong bao gio de man hinh den.

  HAN CHE DA BIET (khong the khac phuc neu khong co quyen Admin):
    * Ctrl+Alt+Del (SAS) do Winlogon xu ly - khong phan mem nao chan duoc.
      Ta chi vo hieu hoa Task Manager bang policy HKCU -> muc "Task Manager"
      trong man hinh do bi mo di.
    * Neu hoc sinh tat nguon / reset, khoi finally khong chay duoc. Dung file
      2_THOAT_PHONG_THI.bat de khoi phuc khan cap.
================================================================================
#>

[CmdletBinding()]
param(
    [string]$StudentName        = '',
    [string]$ServerAddress      = '',
    [switch]$SkipChecks,
    [string]$SupervisorPassword = 'lcoj2026'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding           = [System.Text.Encoding]::UTF8
} catch { }

# ------------------------------------------------------------------ duong dan
$script:LogFile        = Join-Path $env:TEMP 'lcoj_anticheat.log'
$script:KioskProfile   = Join-Path $env:TEMP 'lcoj_kiosk_profile'
$script:FirefoxProfile = Join-Path $env:TEMP 'lcoj_ff_profile'
$script:PolicyKey      = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'

# ------------------------------------------------------------------ trang thai
$script:Password        = $SupervisorPassword
$script:RegWasWritten   = $false
$script:PolicyWritten   = @()
$script:DisplayBefore   = $null
$script:DisplayChanged  = $false
$script:BrowserProcess  = $null
$script:BrowserName     = ''
$script:BrowserMainHwnd = [IntPtr]::Zero
$script:ExamUrl         = ''
$script:ExamHost        = ''
$script:ExamPort        = 8080
$script:Warnings        = 0
$script:ExitAuthorized  = $false
$script:Timer           = $null
$script:Form            = $null
$script:MaxW            = 0
$script:MaxH            = 0
$script:AllowedForeground = @()
$script:ProtectedPids   = @()
$script:KillList   = @(
    'Taskmgr', 'explorer', 'SnippingTool', 'ScreenClippingHost', 'obs64',
    'zalo', 'telegram', 'discord', 'TeamViewer', 'AnyDesk',
    'UltraViewer_Desktop', 'wt', 'cmd'
)
$script:BrowserKillList = @(
    'chrome', 'coccoc', 'firefox', 'msedge', 'brave', 'opera', 'vivaldi', 'operagx'
)
$script:NeedRestore     = $false

# =============================================================== TIEN ICH CO BAN
function Write-Log {
    param([string]$Message)
    try {
        $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Write-Banner {
    Write-Host ''
    Write-Host '  ================================================================' -ForegroundColor DarkCyan
    Write-Host '   L C O J   -   P H O N G   T H I   L A P   T R I N H   C + +' -ForegroundColor Cyan
    Write-Host '  ================================================================' -ForegroundColor DarkCyan
    Write-Host ''
}

function Write-Check {
    param(
        [string]$Name,
        [bool]$Ok,
        [string]$Detail = ''
    )
    if ($Ok) {
        $tag   = '[PASS]'
        $color = 'Green'
    } else {
        $tag   = '[FAIL]'
        $color = 'Red'
    }
    Write-Host ('  {0} {1}' -f $tag, $Name) -ForegroundColor $color -NoNewline
    if ($Detail -ne '') {
        Write-Host ('  -> ' + $Detail) -ForegroundColor DarkGray
    } else {
        Write-Host ''
    }
}

# ================================================================ WIN32 (C# 5)
# Windows PowerShell 5.1 dung trinh bien dich C# cu (C# 5) nen KHONG duoc dung
# string interpolation ($"..."), "?.", "out var", hay pattern matching.
$script:NativeSource = @'
using System;
using System.Runtime.InteropServices;
using System.Net.Sockets;

namespace Lcoj
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int   dmFields;

        // Hop nhat (union) cua POINTL dmPosition + dmDisplayOrientation
        // + dmDisplayFixedOutput = 16 bytes, dung kich thuoc union goc.
        public int   dmPositionX;
        public int   dmPositionY;
        public int   dmDisplayOrientation;
        public int   dmDisplayFixedOutput;

        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;

        public short dmLogPixels;
        public int   dmBitsPerPel;
        public int   dmPelsWidth;
        public int   dmPelsHeight;
        public int   dmDisplayFlags;
        public int   dmDisplayFrequency;
        public int   dmICMMethod;
        public int   dmICMIntent;
        public int   dmMediaType;
        public int   dmDitherType;
        public int   dmReserved1;
        public int   dmReserved2;
        public int   dmPanningWidth;
        public int   dmPanningHeight;
    }

    public static class Native
    {
        public const int DM_PELSWIDTH          = 0x00080000;
        public const int DM_PELSHEIGHT         = 0x00100000;
        public const int DM_DISPLAYFREQUENCY   = 0x00400000;
        public const int CDS_UPDATEREGISTRY    = 0x00000001;
        public const int CDS_TEST              = 0x00000002;
        public const int ENUM_CURRENT_SETTINGS = -1;

        [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        public static extern bool EnumDisplaySettingsW(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        public static extern int ChangeDisplaySettingsW(ref DEVMODE lpDevMode, int dwFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll", SetLastError = true)]
        public static extern int GetWindowThreadProcessId(IntPtr hWnd, out int lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool BringWindowToTop(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

        [DllImport("kernel32.dll")]
        public static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        // ----------------------------------------------------- do phan giai
        public static int StructSize()
        {
            return Marshal.SizeOf(typeof(DEVMODE));
        }

        public static string CaptureCurrent(out int w, out int h, out int freq)
        {
            w = 0;
            h = 0;
            freq = 0;
            DEVMODE dm = new DEVMODE();
            dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettingsW(null, ENUM_CURRENT_SETTINGS, ref dm))
            {
                return "EnumDisplaySettingsW(hien tai) that bai";
            }
            w = dm.dmPelsWidth;
            h = dm.dmPelsHeight;
            freq = dm.dmDisplayFrequency;
            return null;
        }

        public static string FindMaxMode(out int w, out int h, out int freq)
        {
            w = 0;
            h = 0;
            freq = 0;

            long bestArea = -1;
            int  bestFreq = -1;
            int  count    = 0;

            for (int i = 0; i < 1000; i++)
            {
                DEVMODE dm = new DEVMODE();
                dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
                if (!EnumDisplaySettingsW(null, i, ref dm))
                {
                    break;
                }
                count++;
                if (dm.dmBitsPerPel < 16)
                {
                    continue;
                }
                long area = (long)dm.dmPelsWidth * (long)dm.dmPelsHeight;
                if (area > bestArea || (area == bestArea && dm.dmDisplayFrequency > bestFreq))
                {
                    bestArea = area;
                    bestFreq = dm.dmDisplayFrequency;
                    w = dm.dmPelsWidth;
                    h = dm.dmPelsHeight;
                    freq = dm.dmDisplayFrequency;
                }
            }

            if (count == 0)
            {
                return "Khong liet ke duoc che do hien thi nao";
            }
            if (w <= 0 || h <= 0)
            {
                return "Khong tim duoc che do hien thi hop le";
            }
            return null;
        }

        public static int ApplyMode(int w, int h, int freq)
        {
            DEVMODE dm = new DEVMODE();
            dm.dmSize       = (short)Marshal.SizeOf(typeof(DEVMODE));
            dm.dmPelsWidth  = w;
            dm.dmPelsHeight = h;
            dm.dmFields     = DM_PELSWIDTH | DM_PELSHEIGHT;
            if (freq > 0 && freq <= 240)
            {
                dm.dmDisplayFrequency = freq;
                dm.dmFields = dm.dmFields | DM_DISPLAYFREQUENCY;
            }

            if (ChangeDisplaySettingsW(ref dm, CDS_TEST) == 0)
            {
                return ChangeDisplaySettingsW(ref dm, CDS_UPDATEREGISTRY);
            }

            // Thu lai khong kem tan so quet
            DEVMODE dm2 = new DEVMODE();
            dm2.dmSize       = (short)Marshal.SizeOf(typeof(DEVMODE));
            dm2.dmPelsWidth  = w;
            dm2.dmPelsHeight = h;
            dm2.dmFields     = DM_PELSWIDTH | DM_PELSHEIGHT;
            return ChangeDisplaySettingsW(ref dm2, CDS_UPDATEREGISTRY);
        }

        // ---------------------------------------------------------- mang LAN
        public static bool PortOpen(string host, int port, int timeoutMs)
        {
            TcpClient client = null;
            try
            {
                client = new TcpClient();
                IAsyncResult ar = client.BeginConnect(host, port, null, null);
                if (!ar.AsyncWaitHandle.WaitOne(timeoutMs, false))
                {
                    return false;
                }
                client.EndConnect(ar);
                return client.Connected;
            }
            catch
            {
                return false;
            }
            finally
            {
                if (client != null)
                {
                    try { client.Close(); } catch { }
                }
            }
        }

        // ------------------------------------------------------ cua so / focus
        public static uint ForegroundPid()
        {
            IntPtr h = GetForegroundWindow();
            if (h == IntPtr.Zero)
            {
                return 0;
            }
            int pid;
            GetWindowThreadProcessId(h, out pid);
            return (uint)pid;
        }

        public static bool ForceForeground(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero)
            {
                return false;
            }
            try
            {
                if (IsIconic(hwnd))
                {
                    ShowWindowAsync(hwnd, 9); // SW_RESTORE
                }
                if (SetForegroundWindow(hwnd))
                {
                    return true;
                }

                int dummy = 0;
                uint fgThread   = (uint)GetWindowThreadProcessId(GetForegroundWindow(), out dummy);
                uint thisThread = GetCurrentThreadId();
                bool attached   = false;

                if (fgThread != 0 && fgThread != thisThread)
                {
                    attached = AttachThreadInput(thisThread, fgThread, true);
                }

                BringWindowToTop(hwnd);
                ShowWindow(hwnd, 9);
                bool ok = SetForegroundWindow(hwnd);

                if (attached)
                {
                    AttachThreadInput(thisThread, fgThread, false);
                }
                return ok;
            }
            catch
            {
                return false;
            }
        }
    }
}
'@

function Initialize-Native {
    if (-not ('Lcoj.Native' -as [type])) {
        Add-Type -TypeDefinition $script:NativeSource -Language CSharp -ErrorAction Stop
    }
}

# ================================================================ HOP THOAI NHAP
function Show-InputDialog {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text            = 'LCOJ - Vao phong thi'
    $form.Size            = New-Object System.Drawing.Size(580, 310)
    $form.StartPosition   = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox     = $false
    $form.MinimizeBox     = $false
    $form.TopMost         = $true
    $form.Font            = New-Object System.Drawing.Font('Segoe UI', 10)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text     = 'PHONG THI LAP TRINH C++ - LCOJ'
    $lblTitle.Font     = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
    $lblTitle.Location = New-Object System.Drawing.Point(20, 15)
    $lblTitle.Size     = New-Object System.Drawing.Size(520, 30)
    $form.Controls.Add($lblTitle)

    $lblName = New-Object System.Windows.Forms.Label
    $lblName.Text     = 'Ho ten / SBD thi sinh:'
    $lblName.Location = New-Object System.Drawing.Point(20, 62)
    $lblName.Size     = New-Object System.Drawing.Size(200, 24)
    $form.Controls.Add($lblName)

    $txtName = New-Object System.Windows.Forms.TextBox
    $txtName.Location = New-Object System.Drawing.Point(235, 59)
    $txtName.Size     = New-Object System.Drawing.Size(310, 26)
    $txtName.Text     = $StudentName
    $form.Controls.Add($txtName)

    $lblIp = New-Object System.Windows.Forms.Label
    $lblIp.Text     = 'IP may chu giao vien:'
    $lblIp.Location = New-Object System.Drawing.Point(20, 102)
    $lblIp.Size     = New-Object System.Drawing.Size(200, 24)
    $form.Controls.Add($lblIp)

    $txtIp = New-Object System.Windows.Forms.TextBox
    $txtIp.Location = New-Object System.Drawing.Point(235, 99)
    $txtIp.Size     = New-Object System.Drawing.Size(310, 26)
    $txtIp.Text     = $ServerAddress
    $form.Controls.Add($txtIp)

    $lblHint = New-Object System.Windows.Forms.Label
    $lblHint.Text      = 'Vi du: 192.168.1.100   (co the nhap kem :8080)'
    $lblHint.ForeColor = [System.Drawing.Color]::DimGray
    $lblHint.Location  = New-Object System.Drawing.Point(235, 129)
    $lblHint.Size      = New-Object System.Drawing.Size(320, 22)
    $form.Controls.Add($lblHint)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text         = 'VAO PHONG THI'
    $btnOk.Location     = New-Object System.Drawing.Point(235, 185)
    $btnOk.Size         = New-Object System.Drawing.Size(150, 38)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text         = 'Huy'
    $btnCancel.Location     = New-Object System.Drawing.Point(395, 185)
    $btnCancel.Size         = New-Object System.Drawing.Size(150, 38)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($btnCancel)

    $form.AcceptButton = $btnOk
    $form.CancelButton = $btnCancel

    $form.Add_Shown({
        $txtName.Focus()
    })

    $result = $form.ShowDialog()
    if ($result -ne [System.Windows.Forms.DialogResult]::OK) {
        $form.Dispose()
        return $null
    }

    $obj = New-Object psobject -Property @{
        Name = $txtName.Text.Trim()
        Ip   = $txtIp.Text.Trim()
    }
    $form.Dispose()
    return $obj
}

# ============================================================= XU LY DIA CHI IP
function Resolve-ServerAddress {
    param([string]$Raw)

    $text = $Raw.Trim()
    if ($text -eq '') { return $null }

    if ($text -match '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        try {
            $uri = [System.Uri]$text
        } catch {
            return $null
        }
        $port = $uri.Port
        if ($port -le 0) { $port = 8080 }
        if ($uri.Host -eq '') { return $null }
        return New-Object psobject -Property @{
            Host = $uri.Host
            Port = $port
            Url  = ('http://{0}:{1}/' -f $uri.Host, $port)
        }
    }

    $port      = 8080
    $shortHost = $text

    if ($text -match ':(\d+)$') {
        $port      = [int]$Matches[1]
        $shortHost = $text.Substring(0, $text.Length - $Matches[0].Length)
    }
    $shortHost = $shortHost.Trim().TrimEnd('/')

    if ($shortHost -eq '') { return $null }
    if ($port -lt 1 -or $port -gt 65535) { return $null }

    return New-Object psobject -Property @{
        Host = $shortHost
        Port = $port
        Url  = ('http://{0}:{1}/' -f $shortHost, $port)
    }
}

# ================================================================ TIM IDE C++
function Find-CppIde {
    $candidates = @('devcpp.exe', 'codeblocks.exe')
    $roots = New-Object System.Collections.ArrayList

    foreach ($base in @(
            [Environment]::GetFolderPath('ProgramFiles'),
            [Environment]::GetFolderPath('ProgramFilesX86'))) {
        if ($base -and (Test-Path -LiteralPath $base)) { [void]$roots.Add($base) }
    }
    foreach ($drive in @('C:\', 'D:\')) {
        if (Test-Path -LiteralPath $drive) { [void]$roots.Add($drive) }
    }

    # 1) Duong dan quen thuoc - kiem tra ngay, rat nhanh
    $known = @(
        'Dev-Cpp\devcpp.exe',
        'Dev-Cpp\Dev-Cpp\devcpp.exe',
        'CodeBlocks\codeblocks.exe',
        'Code::Blocks\codeblocks.exe',
        'Program Files\CodeBlocks\codeblocks.exe',
        'Program Files (x86)\Dev-Cpp\devcpp.exe'
    )
    foreach ($root in $roots) {
        foreach ($rel in $known) {
            $p = Join-Path $root $rel
            if (Test-Path -LiteralPath $p) {
                return (Get-Item -LiteralPath $p).FullName
            }
        }
    }

    # 2) App Paths trong registry
    foreach ($exe in $candidates) {
        foreach ($hive in @(
                'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths')) {
            $key = Join-Path $hive $exe
            if (Test-Path -LiteralPath $key) {
                try {
                    $v = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).'(default)'
                    if ($v -and (Test-Path -LiteralPath $v)) { return $v }
                } catch { }
            }
        }
    }

    # 3) Quet sau 3 cap thu muc trong Program Files / Program Files (x86)
    $deepRoots = @()
    $pf  = [Environment]::GetFolderPath('ProgramFiles')
    $pfx = [Environment]::GetFolderPath('ProgramFilesX86')
    if ($pf)  { $deepRoots += $pf }
    if ($pfx) { $deepRoots += $pfx }

    foreach ($root in $deepRoots) {
        foreach ($exe in $candidates) {
            try {
                $hit = Get-ChildItem -LiteralPath $root -Filter $exe -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
                       Select-Object -First 1
                if ($hit) { return $hit.FullName }
            } catch { }
        }
    }

    return $null
}

# =========================================================== TRINH DUYET MAC DINH
function Get-DefaultBrowserInfo {
    $progId = $null
    try {
        $uc = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice' -ErrorAction Stop
        $progId = $uc.ProgId
    } catch { }

    $exe = $null
    if ($progId) {
        foreach ($psPath in @(
                "Registry::HKEY_CLASSES_ROOT\$progId\shell\open\command",
                "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\$progId\shell\open\command")) {
            try {
                $cmd = (Get-ItemProperty -LiteralPath $psPath -Name '(default)' -ErrorAction Stop).'(default)'
                if ($cmd) {
                    if ($cmd -match '^\s*"([^"]+)"') {
                        $exe = $Matches[1]
                    } elseif ($cmd -match '^\s*(\S+\.exe)') {
                        $exe = $Matches[1]
                    }
                    if ($exe) { break }
                }
            } catch { }
        }
    }

    # Fallback: Microsoft Edge co san tren moi ban Windows 10/11.
    # Uu tien ban cai dat trong Program Files (x86), sau do Program Files,
    # cuoi cung la Edge 'Stable' cua Update (Edge msv2).
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) {
        $edgeCandidates = @(
            (Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft\Edge\Application\msedge.exe'),
            (Join-Path ([Environment]::GetFolderPath('ProgramFiles'))    'Microsoft\Edge\Application\msedge.exe'),
            'C:\Program Files (x86)\Microsoft\EdgeWebView\Application\msedge.exe',
            'C:\Program Files\Microsoft\EdgeCore\msedge.exe'
        )
        $exe = $null
        foreach ($c in $edgeCandidates) {
            if ($c -and (Test-Path -LiteralPath $c)) { $exe = $c; break }
        }
    }

    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) {
        return $null
    }

    $leaf = [System.IO.Path]::GetFileNameWithoutExtension($exe).ToLowerInvariant()
    $kind = 'chromium'
    if ($leaf -eq 'firefox') { $kind = 'firefox' }
    if (@('iexplore', 'opera', 'launcher') -contains $leaf) { $kind = 'other' }

    return New-Object psobject -Property @{
        Exe      = $exe
        Leaf     = $leaf
        Kind     = $kind
        ProgId   = $progId
        Friendly = [System.IO.Path]::GetFileName($exe)
    }
}

# ======================================================== CHUOI TIEN TRINH CHA
function Get-AncestorProcessIds {
    param([int]$StartPid, [int]$Depth = 5)

    $ids     = New-Object System.Collections.ArrayList
    $current = $StartPid
    [void]$ids.Add($current)

    for ($i = 0; $i -lt $Depth; $i++) {
        try {
            $p = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=$current") -ErrorAction Stop
            if (-not $p) { break }
            $parent = [int]$p.ParentProcessId
            if ($parent -le 0) { break }
            if ($ids -contains $parent) { break }
            [void]$ids.Add($parent)
            $current = $parent
        } catch {
            Write-Log ('Khong doc duoc tien trinh cha cua PID ' + $current)
            break
        }
    }
    return $ids
}

# ============================================================ KIEM TRA HE THONG
function Invoke-SystemCheck {
    param([string]$SrvHost, [int]$SrvPort)

    $failures = New-Object System.Collections.ArrayList

    Write-Host '  Bang kiem tra he thong truoc khi vao thi:' -ForegroundColor Yellow
    Write-Host '  ---------------------------------------------------------------' -ForegroundColor DarkGray

    # --- 1. Da man hinh ------------------------------------------------------
    Add-Type -AssemblyName System.Windows.Forms
    $screens = [System.Windows.Forms.Screen]::AllScreens
    $primary = [System.Windows.Forms.Screen]::PrimaryScreen
    $multiOk = ($screens.Count -le 1)
    $screenDetail = ('{0} man hinh, chinh {1}x{2}' -f $screens.Count, $primary.Bounds.Width, $primary.Bounds.Height)
    Write-Check -Name 'Kiem tra da man hinh' -Ok $multiOk -Detail $screenDetail
    if (-not $multiOk) {
        [void]$failures.Add('Phat hien nhieu man hinh dang bat. Hay tat/ngat man hinh phu roi thu lai.')
    }

    # --- 2. Do phan giai toi da ---------------------------------------------
    $sz = [Lcoj.Native]::StructSize()
    if ($sz -ne 220) {
        Write-Check -Name 'Cau truc DEVMODE (64-bit)' -Ok $false -Detail ('dmSize = {0}, can 220' -f $sz)
        [void]$failures.Add('Loi noi bo: cau truc DEVMODE khong dung, khong the chinh do phan giai.')
        $script:MaxW = $primary.Bounds.Width
        $script:MaxH = $primary.Bounds.Height
    } else {
        $curW = 0
        $curH = 0
        $curF = 0
        $errCur = [Lcoj.Native]::CaptureCurrent([ref]$curW, [ref]$curH, [ref]$curF)

        $maxW = 0
        $maxH = 0
        $maxF = 0
        $errMax = [Lcoj.Native]::FindMaxMode([ref]$maxW, [ref]$maxH, [ref]$maxF)

        if ($errCur -or $errMax) {
            Write-Check -Name 'Do phan giai toi da' -Ok $false -Detail ('{0} {1}' -f $errCur, $errMax)
            [void]$failures.Add('Khong doc duoc danh sach che do hien thi cua card do hoa.')
            $script:MaxW = $primary.Bounds.Width
            $script:MaxH = $primary.Bounds.Height
        } else {
            $script:MaxW = $maxW
            $script:MaxH = $maxH
            $script:DisplayBefore = @{ W = $curW; H = $curH; F = $curF }
            Write-Check -Name 'Do phan giai toi da' -Ok $true -Detail ('hien tai {0}x{1}, toi da {2}x{3}@{4}Hz' -f $curW, $curH, $maxW, $maxH, $maxF)
            if ($curW -ne $maxW -or $curH -ne $maxH) {
                Write-Host ('         -> Se tu dong ep len {0}x{1} khi vao phong thi.' -f $maxW, $maxH) -ForegroundColor DarkYellow
            }
        }
    }

    # --- 3. Chong Remote Desktop --------------------------------------------
    $rdp = [System.Windows.Forms.SystemInformation]::TerminalServerSession
    $rdpDetail = 'Phien lam viec truc tiep'
    if ($rdp) { $rdpDetail = 'Dang chay trong phien Remote Desktop' }
    Write-Check -Name 'Chong dieu khien tu xa (RDP)' -Ok (-not $rdp) -Detail $rdpDetail
    if ($rdp) {
        [void]$failures.Add('May dang trong phien Remote Desktop. Hay dang nhap truc tiep tren may.')
    }

    # --- 4. Chong may ao (Anti-VM) ------------------------------------------
    $vmVendor = ''
    $vmModel  = ''
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $vmVendor = [string]$cs.Manufacturer
        $vmModel  = [string]$cs.Model
    } catch {
        $vmVendor = ''
        $vmModel  = ''
    }

    # Khong kiem tra co hypervisor cua CPU (Windows 11 bat VBS/ Core Isolation
    # cung bat co nay) -> chi soi Manufacturer / Model.
    $signatures = @('vmware', 'virtualbox', 'innotek', 'qemu', 'xen', 'parallels', 'bochs')
    $haystack   = ('{0} {1}' -f $vmVendor, $vmModel).ToLowerInvariant()
    $isVm       = $false
    foreach ($sig in $signatures) {
        if ($haystack.Contains($sig)) { $isVm = $true; break }
    }
    Write-Check -Name 'Chong may ao (VMware/VirtualBox/QEMU/Xen/Parallels)' -Ok (-not $isVm) `
        -Detail ('{0} / {1}' -f $vmVendor.Trim(), $vmModel.Trim())
    if ($isVm) {
        [void]$failures.Add('Phat hien may ao. Khong cho phep thi trong moi truong ao hoa.')
    }

    # --- 5. Phan mem dieu khien tu xa dang chay -----------------------------
    $remotePattern = '^(teamviewer|anydesk|ultraviewer|rustdesk|parsecd|sunlogin|awesun|screenconnect|gotohttp)'
    $remote = @()
    try {
        $remote = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match $remotePattern })
    } catch { }
    $remoteNames = ($remote | ForEach-Object { $_.ProcessName } | Sort-Object -Unique) -join ', '
    $remoteDetail = 'Khong co'
    if ($remote.Count -gt 0) { $remoteDetail = $remoteNames }
    Write-Check -Name 'Phan mem dieu khien tu xa dang chay' -Ok ($remote.Count -eq 0) -Detail $remoteDetail
    if ($remote.Count -gt 0) {
        [void]$failures.Add(('Dang chay phan mem dieu khien tu xa: {0}. Hay tat truoc khi thi.' -f $remoteNames))
    }

    # --- 6. Ket noi LAN toi may chu -----------------------------------------
    $lanOk = [Lcoj.Native]::PortOpen($SrvHost, $SrvPort, 3000)
    Write-Check -Name 'Ket noi toi may chu giao vien' -Ok $lanOk -Detail ('{0}:{1}' -f $SrvHost, $SrvPort)
    if (-not $lanOk) {
        [void]$failures.Add(('Khong ket noi duoc toi {0}:{1}. Kiem tra day mang, IP may thay va phong thi da mo chua.' -f $SrvHost, $SrvPort))
    }

    # --- 7. Trinh duyet mac dinh --------------------------------------------
    $browserInfo = Get-DefaultBrowserInfo
    if ($browserInfo) {
        Write-Check -Name 'Trinh duyet mac dinh' -Ok $true -Detail ('{0} ({1})' -f $browserInfo.Friendly, $browserInfo.Kind)
    } else {
        Write-Check -Name 'Trinh duyet mac dinh' -Ok $false -Detail 'Khong tim thay Microsoft Edge'
        [void]$failures.Add('Khong tim thay trinh duyet (can Microsoft Edge co san tren Windows 10/11).')
    }

    # --- 8. IDE C++ ---------------------------------------------------------
    $ide = Find-CppIde
    if ($ide) {
        Write-Check -Name 'Trinh soan thao C++' -Ok $true -Detail $ide
    } else {
        Write-Check -Name 'Trinh soan thao C++' -Ok $false -Detail 'Khong tim thay devcpp.exe / codeblocks.exe'
        [void]$failures.Add('Khong tim thay Dev-C++ hoac Code::Blocks tren may. Bao giam thi cai dat truoc.')
    }

    Write-Host '  ---------------------------------------------------------------' -ForegroundColor DarkGray

    return New-Object psobject -Property @{
        Failures = $failures
        # Dung $browserInfo (ket qua cua Get-DefaultBrowserInfo o buoc 7).
        # Truoc day ghi $browser - bien nay KHONG ton tai trong scope ->
        # $null -> buoc 1289 bao "Khong co trinh duyet" va chan hoc sinh,
        # du bang kiem tra ngay tren man hinh da in [PASS] voi brave.exe.
        Browser  = $browserInfo
        Ide      = $ide
    }
}

# ================================================================ KHOA / MO KHOA
function Set-PolicyValue {
    # Tra ve $true neu ghi duoc, $false neu khong. KHONG BAO GIO nem loi.
    #
    # LY DO (loi that tu may hoc sinh):
    #   Access to the registry key
    #   HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Policies\System
    #   is denied.
    #
    # HKCU\...\Policies la VUNG GPO. Tren may trong domain truong hoc, hoac
    # may co phan mem quan ly (Intune/SCCM/Deep Freeze), khoa nay do GPO giu
    # va tai khoan hoc sinh KHONG duoc ghi vao.
    #
    # Truoc day ham nay dung -ErrorAction Stop -> nem exception -> roi vao
    # catch toan cuc -> Hien MessageBox "Da xay ra loi" -> thoat -> KHONG MO
    # TRINH DUYET. Nghia la hoc sinh bi chan khoi phong thi chi vi 2 policy
    # phu (khoa Task Manager / khoa man hinh), du moi thu khac deu PASS.
    #
    # Chinh sach: co gang ghi; that bai thi GHI LOG va DI TIEP. Khoa man
    # hinh va Task Manager la lop bao ve PHU, khong phai dieu kien vao thi.
    param([string]$Name, [int]$Value)
    try {
        if (-not (Test-Path -LiteralPath $script:PolicyKey)) {
            $null = New-Item -Path $script:PolicyKey -Force -ErrorAction Stop
        }
        $null = Set-ItemProperty -Path $script:PolicyKey -Name $Name -Value $Value -Type DWord -Force -ErrorAction Stop
        return $true
    } catch {
        Write-Log ('[CANH BAO] Khong ghi duoc policy {0}={1}: {2}' -f $Name, $Value, $_.Exception.Message)
        return $false
    }
}

function Clear-PolicyValue {
    param([string]$Name)
    try {
        if (Test-Path -LiteralPath $script:PolicyKey) {
            $null = Set-ItemProperty -Path $script:PolicyKey -Name $Name -Value 0 -Type DWord -Force -ErrorAction Stop
        }
    } catch {
        Write-Log ('Khong tra duoc policy {0}: {1}' -f $Name, $_.Exception.Message)
    }
}

function Stop-NamedProcesses {
    param([string[]]$Names)
    foreach ($n in $Names) {
        try {
            $found = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
            foreach ($p in $found) {
                if ($script:ProtectedPids -contains $p.Id) { continue }
                try { $p.Kill() } catch { }
            }
        } catch { }
    }
}

function Clear-ClipboardData {
    # Set-Clipboard -Value $null la cach chuan, nhung tren mot so ban
    # Windows PowerShell 5.1 no nem loi rang buoc tham so -> co fallback.
    try {
        Set-Clipboard -Value $null -ErrorAction Stop
        Write-Log 'Da xoa clipboard (Set-Clipboard)'
        return
    } catch { }

    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.Clipboard]::Clear()
        Write-Log 'Da xoa clipboard (Clipboard.Clear)'
        return
    } catch { }

    try {
        $null = cmd.exe /c 'echo off | clip'
        Write-Log 'Da xoa clipboard (clip.exe)'
    } catch {
        Write-Log ('Khong xoa duoc clipboard: ' + $_.Exception.Message)
    }
}

function Start-Explorer {
    try {
        $existing = @(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)
        if ($existing.Count -eq 0) {
            Start-Process -FilePath 'explorer.exe' -ErrorAction SilentlyContinue
            Write-Log 'Da khoi dong lai explorer.exe'
        }
    } catch {
        Write-Log ('Khong khoi dong lai duoc explorer: ' + $_.Exception.Message)
    }
}

function Close-KioskBrowser {
    if ($script:BrowserProcess -and -not $script:BrowserProcess.HasExited) {
        try {
            $null = $script:BrowserProcess.CloseMainWindow()
            if (-not $script:BrowserProcess.WaitForExit(3000)) {
                $script:BrowserProcess.Kill()
            }
        } catch { }
    }
    if ($script:BrowserName -ne '') {
        try {
            $left = @(Get-Process -Name $script:BrowserName -ErrorAction SilentlyContinue)
            foreach ($p in $left) {
                if ($script:ProtectedPids -contains $p.Id) { continue }
                try { $p.Kill() } catch { }
            }
        } catch { }
    }
}

function Remove-KioskProfiles {
    foreach ($p in @($script:KioskProfile, $script:FirefoxProfile)) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            try {
                Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
            } catch { }
        }
    }
}

function Show-ConsoleWindow {
    try {
        $hwnd = [Lcoj.Native]::GetConsoleWindow()
        if ($hwnd -ne [IntPtr]::Zero) {
            [void][Lcoj.Native]::ShowWindow($hwnd, 5)  # SW_SHOW
        }
    } catch { }
}

# ==================================================================== KHOI PHUC
function Invoke-Restore {
    param([string]$Reason = '')

    Write-Log ('BAT DAU KHOI PHUC. Ly do: ' + $Reason)

    # 0. Dung watchdog truoc moi thu
    if ($script:Timer) {
        try { $script:Timer.Stop() } catch { }
    }

    # 1. Dong trinh duyet Kiosk
    try { Close-KioskBrowser } catch { Write-Log ('Loi dong trinh duyet: ' + $_.Exception.Message) }

    # 2. Tra lai do phan giai ban dau
    if ($script:DisplayChanged -and $script:DisplayBefore) {
        try {
            $rc = [Lcoj.Native]::ApplyMode([int]$script:DisplayBefore.W, [int]$script:DisplayBefore.H, [int]$script:DisplayBefore.F)
            Write-Log ('Tra do phan giai ve {0}x{1}: ma {2}' -f $script:DisplayBefore.W, $script:DisplayBefore.H, $rc)
        } catch {
            Write-Log ('Loi tra do phan giai: ' + $_.Exception.Message)
        }
        $script:DisplayChanged = $false
    }

    # 3. Tra registry ve 0 - CHI tra nhung policy chinh ta da ghi duoc.
    #    Neu GPO chan thi chinh ta chua ghi duoc gi -> khong dung vao.
    if ($script:PolicyWritten.Count -gt 0) {
        foreach ($pn in $script:PolicyWritten) {
            Clear-PolicyValue -Name $pn
        }
        $script:PolicyWritten = @()
    }
    $script:RegWasWritten = $false

    # 4. Xoa profile tam + clipboard
    Remove-KioskProfiles
    Clear-ClipboardData

    # 5. Bat lai explorer (taskbar / start menu)
    Start-Explorer

    # 6. Hien lai cua so console
    Show-ConsoleWindow

    Write-Host ''
    Write-Host '  [OK] May tinh da duoc khoi phuc ve trang thai binh thuong.' -ForegroundColor Green
    Write-Host ('  [OK] Nhat ky vi pham: ' + $script:LogFile) -ForegroundColor DarkGray
    Write-Host ''

    Write-Log 'KHOI PHUC HOAN TAT'
}

# ============================================================ THANH GIAM THI
function Start-SupervisorBar {
    param(
        [string]$Title,
        [string]$Resolution,
        [int]$MaxWidthOfScreen
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $screenW = $MaxWidthOfScreen
    if ($screenW -le 0) { $screenW = 1024 }

    $barWidth = 760
    if ($barWidth -gt $screenW) { $barWidth = $screenW }

    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = 'None'
    $form.StartPosition   = 'Manual'
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.MinimizeBox     = $false
    $form.MaximizeBox     = $false
    $form.ControlBox      = $false
    $form.Height          = 46
    $form.Width           = $barWidth
    $form.Left            = [int](($screenW - $barWidth) / 2)
    $form.Top             = 0
    $form.BackColor       = [System.Drawing.Color]::FromArgb(20, 30, 45)
    $form.Opacity         = 0.94
    $form.Font            = New-Object System.Drawing.Font('Segoe UI', 9.5)

    $infoWidth = [Math]::Max(120, ($barWidth - 250))

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Text      = ('{0}  |  {1}  |  Vi pham: 0' -f $Title, $Resolution)
    $lblInfo.ForeColor = [System.Drawing.Color]::White
    $lblInfo.AutoSize  = $false
    $lblInfo.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $lblInfo.Location  = New-Object System.Drawing.Point(12, 0)
    $lblInfo.Size      = New-Object System.Drawing.Size($infoWidth, 46)
    $form.Controls.Add($lblInfo)

    $btnExit = New-Object System.Windows.Forms.Button
    $btnExit.Text      = 'Thoat (Giam thi)'
    $btnExit.Size      = New-Object System.Drawing.Size(200, 32)
    $btnExit.Location  = New-Object System.Drawing.Point(($barWidth - 214), 7)
    $btnExit.FlatStyle = 'Flat'
    $btnExit.BackColor = [System.Drawing.Color]::FromArgb(180, 40, 40)
    $btnExit.ForeColor = [System.Drawing.Color]::White
    $btnExit.TabStop   = $false
    $form.Controls.Add($btnExit)

    $script:Form  = $form
    $script:Timer = New-Object System.Windows.Forms.Timer
    $script:Timer.Interval = 500

    $btnExit.Add_Click({
        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text            = 'Xac nhan mat khau giam thi'
        $dlg.Size            = New-Object System.Drawing.Size(410, 195)
        $dlg.StartPosition   = 'CenterScreen'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox     = $false
        $dlg.MinimizeBox     = $false
        $dlg.TopMost         = $true
        $dlg.Font            = New-Object System.Drawing.Font('Segoe UI', 10)

        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text     = 'Nhap mat khau giam thi de thoat:'
        $lbl.Location = New-Object System.Drawing.Point(18, 18)
        $lbl.Size     = New-Object System.Drawing.Size(360, 24)
        $dlg.Controls.Add($lbl)

        $txt = New-Object System.Windows.Forms.TextBox
        $txt.Location              = New-Object System.Drawing.Point(20, 50)
        $txt.Size                  = New-Object System.Drawing.Size(355, 26)
        $txt.UseSystemPasswordChar = $true
        $dlg.Controls.Add($txt)

        $ok = New-Object System.Windows.Forms.Button
        $ok.Text         = 'Dong y'
        $ok.Location     = New-Object System.Drawing.Point(155, 95)
        $ok.Size         = New-Object System.Drawing.Size(105, 34)
        $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dlg.Controls.Add($ok)

        $cancel = New-Object System.Windows.Forms.Button
        $cancel.Text         = 'Huy'
        $cancel.Location     = New-Object System.Drawing.Point(268, 95)
        $cancel.Size         = New-Object System.Drawing.Size(105, 34)
        $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $dlg.Controls.Add($cancel)

        $dlg.AcceptButton = $ok
        $dlg.CancelButton = $cancel
        $dlg.Add_Shown({ $txt.Focus() })

        $answer  = $dlg.ShowDialog($script:Form)
        $entered = $txt.Text
        $dlg.Dispose()

        if ($answer -eq [System.Windows.Forms.DialogResult]::OK) {
            if ($entered -ceq $script:Password) {
                $script:ExitAuthorized = $true
                Write-Log 'Giam thi nhap dung mat khau - thoat phong thi'
                try { $script:Timer.Stop() } catch { }
                try { $script:Form.Close() } catch { }
            } else {
                Write-Log 'Nhap SAI mat khau giam thi'
                $null = [System.Windows.Forms.MessageBox]::Show(
                    'Mat khau khong dung. Chi giam thi moi duoc thoat phong thi.',
                    'LCOJ', 'OK', 'Warning')
            }
        }
    })

    $form.Add_FormClosing({
        param($sender, $e)
        if (-not $script:ExitAuthorized) {
            $e.Cancel = $true
        }
    })

    $script:Timer.Add_Tick({
        try {
            # ---- 0. Doc danh sach tien trinh MOT lan moi 500ms -------------
            # (Get-Process -ErrorAction SilentlyContinue khong in loi ra console,
            #  nen khong can goi rieng cho tung ten -> nhe CPU hon nhieu.)
            $snapshot = @{}
            foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
                $key = $p.ProcessName
                if ($snapshot.ContainsKey($key)) {
                    $snapshot[$key].Add($p)
                } else {
                    $list = New-Object System.Collections.ArrayList
                    [void]$list.Add($p)
                    $snapshot[$key] = $list
                }
            }

            $isProtected = {
                param($procId)
                if ($script:ProtectedPids -contains $procId) { return $true }
                return $false
            }

            # ---- 1. Diet cac tien trinh bi cam -----------------------------
            foreach ($name in $script:KillList) {
                if (-not $snapshot.ContainsKey($name)) { continue }
                foreach ($p in $snapshot[$name]) {
                    if (& $isProtected $p.Id) { continue }
                    $script:Warnings++
                    Write-Log ('Phat hien va dung {0} (PID {1})' -f $p.ProcessName, $p.Id)
                    try { $p.Kill() } catch { }
                }
            }

            # ---- 2. Diet moi trinh duyet KHAC trinh duyet thi --------------
            foreach ($name in $script:BrowserKillList) {
                if ($name -eq $script:BrowserName) { continue }
                if (-not $snapshot.ContainsKey($name)) { continue }
                foreach ($p in $snapshot[$name]) {
                    if (& $isProtected $p.Id) { continue }
                    $script:Warnings++
                    Write-Log ('Phat hien va dung trinh duyet khac: {0} (PID {1})' -f $p.ProcessName, $p.Id)
                    try { $p.Kill() } catch { }
                }
            }

            # ---- 3. Ep tieu diem quay lai trinh duyet thi ------------------
            $fgPid  = [Lcoj.Native]::ForegroundPid()
            $fgName = ''
            if ($fgPid -ne 0) {
                try {
                    $fgProc = Get-Process -Id $fgPid -ErrorAction Stop
                    $fgName = $fgProc.ProcessName.ToLowerInvariant()
                } catch {
                    $fgName = ''
                }
            }
            if ($fgName -ne '' -and ($script:AllowedForeground -notcontains $fgName)) {
                $script:Warnings++
                Write-Log ('Cua so la: {0} (PID {1}) - ep tieu diem ve trinh duyet thi' -f $fgName, $fgPid)
                if ($script:BrowserProcess -and -not $script:BrowserProcess.HasExited) {
                    try {
                        $script:BrowserProcess.Refresh()
                        $h = $script:BrowserProcess.MainWindowHandle
                        if ($h -ne [IntPtr]::Zero) { $script:BrowserMainHwnd = $h }
                    } catch { }
                }
                if ($script:BrowserMainHwnd -ne [IntPtr]::Zero) {
                    $null = [Lcoj.Native]::ForceForeground($script:BrowserMainHwnd)
                }
            }

            # ---- 4. Cap nhat thanh giam thi ---------------------------------
            $lblInfo.Text = ('{0}  |  {1}  |  Vi pham: {2}' -f $Title, $Resolution, $script:Warnings)
            if ($script:Warnings -gt 0) {
                $lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(255, 200, 120)
            }
        } catch {
            Write-Log ('Loi trong vong lap giam sat: ' + $_.Exception.Message)
        }
    })

    Write-Host ''
    Write-Host '  Da khoa may. Thanh giam thi nam o canh tren man hinh.' -ForegroundColor Cyan
    Write-Host '  Bam [Thoat (Giam thi)] va nhap mat khau de ket thuc.' -ForegroundColor Cyan
    Write-Host ''
    Write-Log ('Bat dau giam sat. Thi sinh: {0} | May chu: {1}' -f $Title, $script:ExamUrl)

    $script:Timer.Start()
    $null = [System.Windows.Forms.Application]::Run($form)
}

# ======================================================================== MAIN
function Invoke-Main {

    Write-Banner

    # --- 0. Chi cho phep mot phien thi tren may ------------------------------
    $script:Mutex = New-Object System.Threading.Mutex($false, 'Local\LCOJ_Lockdown')
    $owned = $false
    try {
        $owned = $script:Mutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $owned = $true
    }
    if (-not $owned) {
        Write-Host '  [FAIL] Da co mot phien phong thi dang chay tren may nay.' -ForegroundColor Red
        Write-Host '         Hay bam [Thoat (Giam thi)] o cua so kia truoc.' -ForegroundColor Red
        return 2
    }

    Initialize-Native

    # --- 1. Thu thap thong tin ----------------------------------------------
    $studentName   = $StudentName
    $serverAddress = $ServerAddress

    if ($studentName -eq '' -or $serverAddress -eq '') {
        $info = Show-InputDialog
        if (-not $info) {
            Write-Host '  Da huy. Khong vao phong thi.' -ForegroundColor Yellow
            return 1
        }
        $studentName   = $info.Name
        $serverAddress = $info.Ip
    }

    if ($studentName.Trim() -eq '') {
        Write-Host '  [FAIL] Chua nhap Ho ten / SBD.' -ForegroundColor Red
        return 1
    }

    $server = Resolve-ServerAddress -Raw $serverAddress
    if (-not $server) {
        Write-Host '  [FAIL] Dia chi may chu khong hop le.' -ForegroundColor Red
        return 1
    }
    $script:ExamHost = $server.Host
    $script:ExamPort = $server.Port
    $script:ExamUrl  = $server.Url

    Write-Host ('  Thi sinh : {0}' -f $studentName) -ForegroundColor White
    Write-Host ('  May chu  : {0}' -f $script:ExamUrl) -ForegroundColor White
    Write-Host ''

    # --- 2. Kiem tra he thong ------------------------------------------------
    $check = Invoke-SystemCheck -SrvHost $script:ExamHost -SrvPort $script:ExamPort

    if ($check.Failures.Count -gt 0) {
        Write-Host '  Co van de can khac phuc truoc khi vao phong thi:' -ForegroundColor Red
        foreach ($f in $check.Failures) {
            Write-Host ('   - ' + $f) -ForegroundColor Red
        }
        Write-Host ''

        if ($SkipChecks) {
            Write-Host '  (Bo qua kiem tra theo yeu cau cua giam thi.)' -ForegroundColor DarkYellow
        } else {
            Add-Type -AssemblyName System.Windows.Forms
            $message = ("Kiem tra he thong phat hien {0} van de:`r`n`r`n{1}`r`n`r`nBan co muon THU LAI khong?" -f `
                $check.Failures.Count, ($check.Failures -join "`r`n"))
            $answer = [System.Windows.Forms.MessageBox]::Show(
                $message,
                'LCOJ - Khong the vao phong thi',
                [System.Windows.Forms.MessageBoxButtons]::RetryCancel,
                [System.Windows.Forms.MessageBoxIcon]::Error)
            if ($answer -eq [System.Windows.Forms.DialogResult]::Retry) {
                Write-Host '  Dang thu lai...' -ForegroundColor Yellow
                Start-Sleep -Seconds 1
                $check = Invoke-SystemCheck -SrvHost $script:ExamHost -SrvPort $script:ExamPort
                if ($check.Failures.Count -gt 0) {
                    Write-Host '  [FAIL] Van con van de. Thoat.' -ForegroundColor Red
                    return 3
                }
            } else {
                return 3
            }
        }
    }

    $browser = $check.Browser
    $idePath = $check.Ide

    if (-not $browser) {
        Write-Host '  [FAIL] Khong co trinh duyet de mo phong thi.' -ForegroundColor Red
        return 3
    }

    # --- 3. Bat dau khoa may -------------------------------------------------
    $script:NeedRestore = $true

    # 3.1 Bao ve chinh ta + toan bo chuoi tien trinh cha (cmd.exe, conhost,
    #     wt.exe neu Windows Terminal la console mac dinh).
    $script:ProtectedPids = @(Get-AncestorProcessIds -StartPid $PID -Depth 5)

    $script:AllowedForeground = @(
        $browser.Leaf, 'devcpp', 'codeblocks', 'cb_console_runner',
        'gdb', 'gcc', 'g++', 'powershell', 'conhost', 'notepad'
    )
    $script:BrowserName = $browser.Leaf

    # 3.2 An cua so console
    try {
        $hwndConsole = [Lcoj.Native]::GetConsoleWindow()
        if ($hwndConsole -ne [IntPtr]::Zero) {
            [void][Lcoj.Native]::ShowWindow($hwndConsole, 0)  # SW_HIDE
        }
    } catch { }

    # 3.3 Xoa clipboard (chong mang san code mau vao phong thi)
    Clear-ClipboardData

    # 3.4 Ghi policy khoa Task Manager / khoa man hinh
    #
    # Day la lop bao ve PHU. Neu bi GPO/domain chan thi chi canh bao,
    # TUYET DOI khong duoc chan hoc sinh vao phong thi.
    $taskMgrOk  = Set-PolicyValue -Name 'DisableTaskMgr' -Value 1
    $lockWksOk  = Set-PolicyValue -Name 'DisableLockWorkstation' -Value 1
    if ($taskMgrOk -and $lockWksOk) {
        $script:RegWasWritten = $true
        Write-Log 'Da ghi DisableTaskMgr=1, DisableLockWorkstation=1 vao HKCU'
    } else {
        # Chi tra nhung policy da ghi duoc -> tranh go nham cai dat cua GPO
        if ($taskMgrOk) { $script:PolicyWritten += @('DisableTaskMgr') }
        if ($lockWksOk) { $script:PolicyWritten += @('DisableLockWorkstation') }
        if ($script:PolicyWritten.Count -gt 0) {
            $script:RegWasWritten = $true
        }
        Write-Host ''
        Write-Host ('  [CANH BAO] Khong khoa duoc ' +
            $(if (-not $taskMgrOk) { 'Task Manager ' } else { '' }) +
            $(if (-not $lockWksOk) { 'man hinh (Win+L) ' } else { '' }) +
            'bang registry.') -ForegroundColor Yellow
        Write-Host '            May nay duoc quan ly boi GPO/domain nen khoa nay' -ForegroundColor Yellow
        Write-Host '            bi chan. VAN VAO THI BINH THUONG - giam thi chi can' -ForegroundColor Yellow
        Write-Host '            quan sat man hinh.' -ForegroundColor Yellow
        Write-Host ''
        Write-Log ('Policy bi chan: TaskMgr={0} LockWorkstation={1}' -f $taskMgrOk, $lockWksOk)
    }

    # 3.5 Dong cac ung dung khong duoc phep
    Stop-NamedProcesses -Names @(
        'chrome', 'coccoc', 'firefox', 'msedge', 'brave', 'opera', 'vivaldi',
        'zalo', 'telegram', 'discord', 'skype', 'teams', 'zoom', 'Taskmgr'
    )
    Start-Sleep -Milliseconds 600

    # 3.6 Tat explorer (an Taskbar / Start Menu / cua so tai lieu dang mo)
    Stop-NamedProcesses -Names @('explorer')
    Write-Log 'Da tat explorer.exe'
    Start-Sleep -Milliseconds 800

    # 3.7 Ep do phan giai toi da
    if ($script:MaxW -gt 0 -and $script:MaxH -gt 0 -and $script:DisplayBefore) {
        if ($script:DisplayBefore.W -ne $script:MaxW -or $script:DisplayBefore.H -ne $script:MaxH) {
            $rc = [Lcoj.Native]::ApplyMode($script:MaxW, $script:MaxH, 0)
            if ($rc -eq 0) {
                $script:DisplayChanged = $true
                Write-Log ('Da ep do phan giai {0}x{1}' -f $script:MaxW, $script:MaxH)
            } else {
                Write-Log ('Khong ep duoc do phan giai {0}x{1}, ma loi {2}' -f $script:MaxW, $script:MaxH, $rc)
                $script:MaxW = $script:DisplayBefore.W
                $script:MaxH = $script:DisplayBefore.H
            }
            Start-Sleep -Milliseconds 900
        }
    }

    # 3.8 Mo IDE C++
    if ($idePath) {
        try {
            $null = Start-Process -FilePath $idePath -PassThru -ErrorAction Stop
            $ideLeaf = [System.IO.Path]::GetFileNameWithoutExtension($idePath).ToLowerInvariant()
            if ($script:AllowedForeground -notcontains $ideLeaf) {
                $script:AllowedForeground += $ideLeaf
            }
            Write-Log ('Da mo IDE: ' + $idePath)
        } catch {
            Write-Log ('Khong mo duoc IDE: ' + $_.Exception.Message)
        }
    }

    # 3.9 Mo trinh duyet thi o che do Kiosk
    #
    # TOAN BO khoi nay PHAI an toan: day la buoc cuoi cung de hoc sinh vao
    # duoc phong thi. Moi loi o day deu dan toi catch toan cuc -> MessageBox
    # "Da xay ra loi" -> khoi phuc may -> hoc sinh BI CHAN, va luc do
    # explorer.exe da bi tat nen man hinh trong tron.
    #
    # Cac diem tung nem loi:
    #   - New-Item tao profile kiosk trong %TEMP% (TEMP read-only / ACL chan)
    #   - Start-Process brave.exe (AV chan, file hong, path dai)
    #
    # Chinh sach: thu kiosk truoc; that bai thi MO BINH THUONG (khong kiosk).
    # Khong bao gio de hoc sinh khong vao duoc thi chi vi tham so kiosk.
    $argList = ''
    $profileOk = $true
    try {
        if ($browser.Kind -eq 'firefox') {
            if (-not (Test-Path -LiteralPath $script:FirefoxProfile)) {
                $null = New-Item -ItemType Directory -Path $script:FirefoxProfile -Force -ErrorAction Stop
            }
            $argList = ('-kiosk "{0}" -profile "{1}" -no-remote' -f $script:ExamUrl, $script:FirefoxProfile)
        } else {
            if (-not (Test-Path -LiteralPath $script:KioskProfile)) {
                $null = New-Item -ItemType Directory -Path $script:KioskProfile -Force -ErrorAction Stop
            }
        }
    } catch {
        $profileOk = $false
        Write-Log ('[CANH BAO] Khong tao duoc profile kiosk: ' + $_.Exception.Message)
        Write-Host '  [CANH BAO] Khong tao duoc profile kiosk - mo trinh duyet binh thuong.' -ForegroundColor Yellow
    }

    if ($browser.Kind -ne 'firefox' -and $profileOk) {
        $parts = @(
            ('--kiosk "{0}"' -f $script:ExamUrl),
            '--window-position=0,0',
            ('--window-size={0},{1}' -f $script:MaxW, $script:MaxH),
            ('--user-data-dir="{0}"' -f $script:KioskProfile),
            '--no-first-run',
            '--no-default-browser-check',
            '--disable-extensions',
            '--disable-features=msEdgeSidebarV2',
            '--disable-session-crashed-bubble',
            '--disable-infobars'
        )
        if ($browser.Leaf -eq 'msedge') {
            $parts += '--edge-kiosk-type=fullscreen'
        }
        $argList = ($parts -join ' ')
    } elseif ($browser.Kind -ne 'firefox') {
        # Khong tao duoc profile kiosk -> mo o che do cua so thuong
        $argList = ('"{0}"' -f $script:ExamUrl)
    }

    Write-Log ('Khoi chay: {0} {1}' -f $browser.Exe, $argList)
    try {
        $script:BrowserProcess = Start-Process -FilePath $browser.Exe -ArgumentList $argList -PassThru -ErrorAction Stop
    } catch {
        # Kiosk that bai -> thu lai khong tham so (chi mo URL)
        Write-Log ('[CANH BAO] Kiosk that bai: ' + $_.Exception.Message)
        Write-Host '  [CANH BAO] Kiosk that bai - mo trinh duyet binh thuong.' -ForegroundColor Yellow
        try {
            $script:BrowserProcess = Start-Process -FilePath $browser.Exe -ArgumentList ('"{0}"' -f $script:ExamUrl) -PassThru -ErrorAction Stop
        } catch {
            Write-Log ('[LOI] Khong mo duoc trinh duyet: ' + $_.Exception.Message)
            Write-Host '  [LOI] Khong mo duoc trinh duyet.' -ForegroundColor Red
            Write-Host ('        Hay mo bang tay: {0}' -f $script:ExamUrl) -ForegroundColor Yellow
            try { Start-Process $script:ExamUrl } catch { }
            $script:BrowserProcess = $null
        }
    }
    Start-Sleep -Seconds 2
    if ($script:BrowserProcess) {
        try {
            $script:BrowserProcess.Refresh()
            $script:BrowserMainHwnd = $script:BrowserProcess.MainWindowHandle
        } catch { }
    }

    # --- 4. Thanh giam thi + vong lap giam sat -------------------------------
    $title      = $studentName
    $resolution = ('{0}x{1}' -f $script:MaxW, $script:MaxH)
    # Thanh giam thi la tien ich, KHONG phai dieu kien thi.
    # Neu no loi (thieu assembly, khong tao duoc cua so WinForms...), tuyet doi
    # khong duoc de roi vao catch toan cuc - vi catch se hien MessageBox
    # "Da xay ra loi" va KHÔI PHỤC MAY trong khi hoc sinh dang thi.
    try {
        Start-SupervisorBar -Title $title -Resolution $resolution -MaxWidthOfScreen $script:MaxW
    } catch {
        Write-Log ('[CANH BAO] Khong tao duoc thanh giam thi: ' + $_.Exception.Message)
        Write-Host '  [CANH BAO] Khong tao duoc thanh giam thi - van vao thi binh thuong.' -ForegroundColor Yellow
    }

    return 0
}

# ======================================================================== RUN
$script:Mutex   = $null
$script:ExitCode = 0

try {
    $script:ExitCode = Invoke-Main
} catch {
    $msg = $_.Exception.Message
    Write-Log ('LOI NGHIEM TRONG: ' + $msg)
    Write-Host ''
    Write-Host ('  [LOI] ' + $msg) -ForegroundColor Red
    $script:ExitCode = 9
    try {
        Show-ConsoleWindow
        Add-Type -AssemblyName System.Windows.Forms
        $null = [System.Windows.Forms.MessageBox]::Show(
            ("Da xay ra loi:`r`n`r`n{0}`r`n`r`nMay tinh se duoc khoi phuc ngay bay gio." -f $msg),
            'LCOJ - Loi', 'OK', 'Error')
    } catch { }
}
finally {
    # === AN TOAN TUYET DOI: luon khoi phuc ===
    if ($script:NeedRestore) {
        try {
            Invoke-Restore -Reason ('Ket thuc chuong trinh, ma thoat ' + $script:ExitCode)
        } catch {
            Write-Host '  [CANH BAO] Khoi phuc gap loi. Hay chay 2_THOAT_PHONG_THI.bat de khoi phuc.' -ForegroundColor Red
        }
    }

    if ($script:Mutex) {
        try { $script:Mutex.ReleaseMutex() } catch { }
        try { $script:Mutex.Dispose() } catch { }
    }
}

exit $script:ExitCode
