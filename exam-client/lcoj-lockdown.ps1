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
$script:IdeList         = @()   # danh sach IDE da quet (Find-AllIdes)
$script:ActiveIdeIndex  = 0     # IDE dang duoc chon
$script:IdePath         = ''    # duong dan IDE dang dung
$script:CompileWhitelist = @()  # g++/gcc/gdb/python/java... (khong tinh vi pham)
$script:SebFile          = $null # duong dan file .seb da sinh theo IP:Port
$script:F12WasDown      = $false # trang thai phim F12 lan truoc (chong lap)
# Danh sach tien trinh BI CAM -> bi diet + tinh 1 vi pham.
#
# TUYET DOI KHONG dat o day:
#   - explorer : chi tat MOT LAN luc khoa may (buoc 3.6). Neu de o day thi
#                moi lan explorer tu khoi phuc lai se bi diet -> nhay vi pham
#                lien tuc va hoc sinh khong mo duoc file trong IDE.
#   - cmd / wt / conhost / WindowsTerminal : la CON CUA IDE (Code::Blocks
#                goi cmd de chay g++, VS Code mo terminal tich hop...).
#                Giet chung = giet trinh bien dich -> bai khong chay duoc.
#                Chungs da nam trong Get-CompileWhitelist().
#   - python / java / g++ ... : da nam trong whitelist bien dich.
$script:KillList   = @(
    'Taskmgr', 'SnippingTool', 'ScreenClippingHost', 'obs64',
    'zalo', 'telegram', 'discord', 'TeamViewer', 'AnyDesk',
    'UltraViewer_Desktop'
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

        // ------------------------------------------- phim tat TOAN CUC (F12)
        //
        // GetAsyncKeyState(0x7B) = trang thai phim F12, bat ke cua so nao
        // dang co tieu diem. Dung de bat/tat thanh giam thi tu bat ky ung
        // dung nao (ke ca trong IDE / trong trinh duyet thi).
        [DllImport("user32.dll")]
        public static extern short GetAsyncKeyState(int vKey);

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

# ====================================================== SINH CAU HINH SEB
#
# LCOJ-Contest.seb phai co startURL va URLFilterRules theo DUNG IP:Port cua
# may chu phong thi. File .seb dong goi san khong the biet truoc IP cua tung
# phong -> o day sinh file .seb moi tu file mau (co placeholder
# __LCOJ_STARTURL__).
#
# Neu khong tim thay file mau -> tra ve $null (script van chay binh thuong
# bang trinh duyet Kiosk, chi la khong co cau hinh SEB).
function New-ContestSebFile {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$SrvHost,
        [Parameter(Mandatory = $true)][int]$SrvPort
    )

    $template = $null
    foreach ($dir in @($PSScriptRoot, (Join-Path $PSScriptRoot 'exam-client'))) {
        if (-not $dir) { continue }
        $cand = Join-Path $dir 'LCOJ-Contest.seb'
        if (Test-Path -LiteralPath $cand) { $template = $cand; break }
    }
    if (-not $template) {
        Write-Log 'Khong tim thay file mau LCOJ-Contest.seb - bo qua cau hinh SEB.'
        return $null
    }

    try {
        $xml = Get-Content -LiteralPath $template -Raw -Encoding UTF8

        # --- 1. startURL ---------------------------------------------------
        $baseUrl = $Url.TrimEnd('/')
        if ($xml.Contains('__LCOJ_STARTURL__')) {
            $xml = $xml.Replace('__LCOJ_STARTURL__', $baseUrl)
        } else {
            $xml = [regex]::Replace($xml,
                '(?<=<key>startURL</key>\s*<string>)[^<]*(?=</string>)', $baseUrl, 1)
        }

        # --- 2. URLFilterRules: them rule cho dung host:port ----------------
        $safeHost = [System.Security.SecurityElement]::Escape($SrvHost)
        $hostPort = '{0}:{1}' -f $safeHost, $SrvPort

        $ruleLines = @()
        foreach ($expr in @($hostPort, $safeHost)) {
            $ruleLines += '        <dict>'
            $ruleLines += '            <key>active</key>'
            $ruleLines += '            <true/>'
            $ruleLines += '            <key>expression</key>'
            $ruleLines += ('            <string>' + $expr + '</string>')
            $ruleLines += '            <key>action</key>'
            $ruleLines += '            <integer>1</integer>'
            $ruleLines += '        </dict>'
        }
        $ruleBlock = $ruleLines -join "`r`n"

        if ($xml -match '<key>URLFilterRules</key>\s*<array>') {
            $xml = [regex]::Replace($xml, '(<key>URLFilterRules</key>\s*<array>)',
                ('${1}' + "`r`n" + $ruleBlock), 1)
        } else {
            Write-Log 'File mau SEB thieu URLFilterRules - bo qua whitelist URL.'
        }

        # --- 3. Ghi ra file tam (UTF-8 khong BOM - plist XML) --------------
        $out = Join-Path $env:TEMP 'lcoj_contest.seb'
        $noBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($out, $xml, $noBom)

        Write-Log ('Da sinh cau hinh SEB: ' + $out + ' -> ' + $baseUrl)
        return $out
    } catch {
        Write-Log ('Loi sinh cau hinh SEB: ' + $_.Exception.Message)
        return $null
    }
}

# ============================================================ CHON IDE
#
# Hien khi may co >= 2 IDE. Hoc sinh chon IDE muon dung TRUOC khi khoa may.
# Tra ve chi so (int) hoac -1 neu bam Huy / dong hop thoai.
#
# Toan bo chu ASCII - KHONG emoji - de PowerShell 5.1 / WinForms khong loi font.
function Show-IdePickerDialog {
    param([System.Collections.ArrayList]$IdeList)

    if (-not $IdeList -or $IdeList.Count -eq 0) { return -1 }

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text            = 'LCOJ - Chon IDE'
    $dlg.Size            = New-Object System.Drawing.Size(500, 400)
    $dlg.StartPosition   = 'CenterScreen'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.TopMost         = $true
    $dlg.Font            = New-Object System.Drawing.Font('Segoe UI', 10)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text     = 'Chon IDE de lam bai:'
    $lblTitle.Font     = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
    $lblTitle.Location = New-Object System.Drawing.Point(18, 14)
    $lblTitle.Size     = New-Object System.Drawing.Size(450, 26)
    $dlg.Controls.Add($lblTitle)

    $lblHint = New-Object System.Windows.Forms.Label
    $lblHint.Text      = 'May nay co nhieu IDE. Co the doi IDE bat cu luc nao bang nut [+ Doi IDE].'
    $lblHint.ForeColor = [System.Drawing.Color]::DimGray
    $lblHint.Location  = New-Object System.Drawing.Point(18, 42)
    $lblHint.Size      = New-Object System.Drawing.Size(450, 34)
    $dlg.Controls.Add($lblHint)

    $list = New-Object System.Windows.Forms.ListBox
    $list.Location      = New-Object System.Drawing.Point(18, 80)
    $list.Size          = New-Object System.Drawing.Size(450, 210)
    $list.Font          = New-Object System.Drawing.Font('Segoe UI', 10)
    $list.IntegralHeight = $false
    foreach ($it in $IdeList) {
        [void]$list.Items.Add(('{0}   [{1}]' -f $it.Name, $it.Path))
    }
    if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }
    $dlg.Controls.Add($list)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text         = 'Dung IDE nay'
    $ok.Location     = New-Object System.Drawing.Point(238, 306)
    $ok.Size         = New-Object System.Drawing.Size(140, 36)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text         = 'De sau'
    $cancel.Location     = New-Object System.Drawing.Point(388, 306)
    $cancel.Size         = New-Object System.Drawing.Size(80, 36)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)

    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel
    $dlg.Add_Shown({ $list.Focus() })

    $answer = $dlg.ShowDialog()
    $sel = $list.SelectedIndex
    $dlg.Dispose()

    if ($answer -eq [System.Windows.Forms.DialogResult]::OK -and $sel -ge 0) {
        return [int]$sel
    }
    return -1
}

# ============================================================= XU LY DIA CHI IP
#
# Chuan hoa dia chi may chu do giam thi / hoc sinh nhap.
#
# Muc tieu: URL CUOI CUNG luon co dang  http://<host>:<port>/
#
# Quy uoc:
#   - Bo khoang trang thua, bo dau / o cuoi, bo tien to http:// https://
#   - Neu KHONG nhap port          -> mac dinh 8080
#     (QEMU forward localhost:8080 -> may ao :80; thieu :8080 la loi
#      ERR_CONNECTION_REFUSED sau khi dang nhap - xem 1_MO_PHONG_THI.bat)
#   - Neu nhap port khac (vd :9090) -> GIU NGUYEN
#   - Ho tro IPv6 [::1]:8080
#   - Neu nhap "localhost" -> doi thanh 127.0.0.1 cho chac chan
#     (tranh truong hop may tat IPv6 loopback lam treo ket noi)
function Resolve-ServerAddress {
    param([string]$Raw)

    if ($null -eq $Raw) { return $null }

    $text = $Raw.Trim()
    if ($text -eq '') { return $null }

    # 1) Bo tien to scheme neu co (http://, https://, bat ky)
    $text = $text -replace '^[a-zA-Z][a-zA-Z0-9+.-]*://', ''

    # 2) Bo moi dau / o cuoi va khoang trang con lai
    $text = $text.Trim().TrimEnd('/').Trim()
    if ($text -eq '') { return $null }

    # 3) Bo phan duong dan / query neu nguoi dung dan ca URL dai
    #    vd: 192.168.1.10:8080/team/login  ->  192.168.1.10:8080
    $slash = $text.IndexOf('/')
    if ($slash -ge 0) { $text = $text.Substring(0, $slash) }

    $hostPart = $text
    $port     = 8080

    # 4) IPv6 trong ngoac vuong: [::1] hoac [::1]:8080
    if ($text -match '^\[(.+)\]\s*:\s*(\d+)$') {
        $hostPart = $Matches[1]
        $port     = [int]$Matches[2]
    } elseif ($text -match '^\[(.+)\]$') {
        $hostPart = $Matches[1]
    } elseif ($text -match '^(.+?)\s*:\s*(\d+)$') {
        # 5) IPv4 / ten mien kem port
        $hostPart = $Matches[1]
        $port     = [int]$Matches[2]
    }

    $hostPart = $hostPart.Trim()
    if ($hostPart -eq '') { return $null }

    # 6) localhost -> 127.0.0.1 (tranh IPv6 loopback khong bat)
    if ($hostPart -ieq 'localhost') { $hostPart = '127.0.0.1' }

    if ($port -lt 1 -or $port -gt 65535) { return $null }

    # 7) Voi IPv6, URL phai boc ngoac vuong
    $urlHost = $hostPart
    if ($hostPart.Contains(':')) { $urlHost = ('[{0}]' -f $hostPart) }

    return New-Object psobject -Property @{
        Host    = $hostPart
        Port    = $port
        UrlHost = $urlHost
        Url     = ('http://{0}:{1}/' -f $urlHost, $port)
    }
}

# ================================================== IDE DISCOVERY & WHITELIST
#
# Quet MOI IDE / trinh soan thao lap trinh co the cai tren may Windows, tra ve
# danh sach da sap xep theo do uu tien. Khong chi Code::Blocks va Dev-C++.
#
# Moi muc gom:
#   Key      - khoa ngan gon, dung cho tham so --Ide va log ("codeblocks")
#   Name     - ten hien thi cho hop thoai chon IDE
#   Exe      - ten file .exe de doi chieu tien trinh (ProcessName, KHONG .exe)
#   Path     - duong dan day du
#   Args     - tham so them khi khoi chay (vd VS Code: --disable-workspace-trust)
#   Priority - so nho hon = uu tien hon (hien truoc trong hop thoai)
#
# GHI CHU VE ProcessName: Get-Process tra ve TEN KHONG CO .exe
#     codeblocks.exe -> 'codeblocks'
#     Code.exe       -> 'Code'   (chu hoa!)
#     clion64.exe    -> 'clion64'
# Vi vay khi so sanh phai dung -ieq / ToLowerInvariant.

function Get-IdeCatalog {
    # Tra ve mang cac dinh nghia IDE tinh (chua quet dia).
    # Thu tu trong mang = thu tu uu tien.
    return @(
        @{ Key = 'codeblocks'; Name = 'Code::Blocks';        Exe = 'codeblocks'; Args = '' }
        @{ Key = 'devcpp';     Name = 'Dev-C++';             Exe = 'devcpp';     Args = '' }
        @{ Key = 'vscode';     Name = 'Visual Studio Code';  Exe = 'Code';       Args = '--disable-workspace-trust' }
        @{ Key = 'clion';      Name = 'CLion';               Exe = 'clion64';    Args = '' }
        @{ Key = 'sublime';    Name = 'Sublime Text';        Exe = 'sublime_text'; Args = '' }
        @{ Key = 'geany';      Name = 'Geany';               Exe = 'geany';      Args = '' }
        @{ Key = 'notepadpp';  Name = 'Notepad++';           Exe = 'notepad++';  Args = '' }
        @{ Key = 'lazarus';    Name = 'Lazarus';             Exe = 'lazarus';    Args = '' }
        @{ Key = 'fpc';        Name = 'Free Pascal IDE';     Exe = 'fp';         Args = '' }
        @{ Key = 'pycharm';    Name = 'PyCharm';             Exe = 'pycharm64';  Args = '' }
    )
}

function Get-IdeSearchPlan {
    # Tra ve danh sach duong dan TUYET DOI can kiem tra cho mot Exe.
    # Gom: duong dan quen thuoc, App Paths registry, PATH, roi quet sau.
    param(
        [string]$Key,
        [string]$ExeLeaf          # vd 'codeblocks' (khong .exe)
    )

    $pf  = [Environment]::GetFolderPath('ProgramFiles')
    $pfx = [Environment]::GetFolderPath('ProgramFilesX86')
    $lad = $env:LOCALAPPDATA
    $hits = New-Object System.Collections.Generic.List[string]

    $add = {
        param($p)
        if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) {
            if (-not $hits.Contains($p)) { [void]$hits.Add($p) }
        }
    }

    # --- duong dan quen thuoc theo tung IDE ---
    $known = @()
    switch ($Key) {
        'codeblocks' {
            $known = @("$pf\CodeBlocks\codeblocks.exe", "$pfx\CodeBlocks\codeblocks.exe",
                       "$pf\Code::Blocks\codeblocks.exe", "C:\CodeBlocks\codeblocks.exe")
        }
        'devcpp' {
            $known = @("C:\Dev-Cpp\devcpp.exe", "$pf\Dev-Cpp\devcpp.exe",
                       "$pfx\Dev-Cpp\devcpp.exe", "$pf\Dev-Cpp\Dev-Cpp\devcpp.exe",
                       "C:\Dev-Cpp\Dev-Cpp\devcpp.exe")
        }
        'vscode' {
            $known = @("$lad\Programs\Microsoft VS Code\Code.exe",
                       "$pf\Microsoft VS Code\Code.exe",
                       "$pfx\Microsoft VS Code\Code.exe",
                       "C:\Program Files\Microsoft VS Code\Code.exe")
        }
        'clion' {
            if ($pf) {
                foreach ($d in @(Get-ChildItem -LiteralPath $pf -Directory -Filter 'JetBrains' -ErrorAction SilentlyContinue)) {
                    foreach ($sub in @(Get-ChildItem -LiteralPath $d.FullName -Directory -Filter 'CLion*' -ErrorAction SilentlyContinue)) {
                        $known += (Join-Path $sub.FullName 'bin\clion64.exe')
                        $known += (Join-Path $sub.FullName 'bin\clion.exe')
                    }
                }
            }
            $known += "$lad\Programs\CLion\bin\clion64.exe"
            $known += "C:\Program Files\JetBrains\CLion\bin\clion64.exe"
        }
        'sublime' {
            if ($pf) {
                foreach ($d in @(Get-ChildItem -LiteralPath $pf -Directory -Filter 'Sublime Text*' -ErrorAction SilentlyContinue)) {
                    $known += (Join-Path $d.FullName 'sublime_text.exe')
                }
            }
            $known += "$pf\Sublime Text\sublime_text.exe"
            $known += "$pfx\Sublime Text\sublime_text.exe"
        }
        'geany' {
            $known = @("$pf\Geany\bin\geany.exe", "$pfx\Geany\bin\geany.exe")
        }
        'notepadpp' {
            $known = @("$pf\Notepad++\notepad++.exe", "$pfx\Notepad++\notepad++.exe")
        }
        'lazarus' {
            $known = @('C:\lazarus\lazarus.exe', 'C:\Lazarus\lazarus.exe')
            if (Test-Path -LiteralPath 'C:\') {
                foreach ($d in @(Get-ChildItem -LiteralPath 'C:\' -Directory -Filter 'lazarus*' -ErrorAction SilentlyContinue)) {
                    $known += (Join-Path $d.FullName 'lazarus.exe')
                }
            }
        }
        'fpc' {
            if (Test-Path -LiteralPath 'C:\FPC') {
                foreach ($d in @(Get-ChildItem -LiteralPath 'C:\FPC' -Directory -ErrorAction SilentlyContinue)) {
                    foreach ($bin in @(Get-ChildItem -LiteralPath $d.FullName -Directory -Filter 'bin' -ErrorAction SilentlyContinue)) {
                        foreach ($arch in @(Get-ChildItem -LiteralPath $bin.FullName -Directory -ErrorAction SilentlyContinue)) {
                            $known += (Join-Path $arch.FullName 'fp.exe')
                        }
                        $known += (Join-Path $bin.FullName 'fp.exe')
                    }
                }
            }
        }
        'pycharm' {
            if ($pf) {
                foreach ($d in @(Get-ChildItem -LiteralPath $pf -Directory -Filter 'JetBrains' -ErrorAction SilentlyContinue)) {
                    foreach ($sub in @(Get-ChildItem -LiteralPath $d.FullName -Directory -Filter 'PyCharm*' -ErrorAction SilentlyContinue)) {
                        $known += (Join-Path $sub.FullName 'bin\pycharm64.exe')
                    }
                }
            }
            $known += "$lad\Programs\PyCharm\bin\pycharm64.exe"
        }
    }
    foreach ($k in $known) { & $add $k }

    # --- App Paths trong registry (cai dat chuan) ---
    $exeFile = $ExeLeaf + '.exe'
    foreach ($hive in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths',
                        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths',
                        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths')) {
        $key = Join-Path $hive $exeFile
        if (Test-Path -LiteralPath $key) {
            try {
                $v = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).'(default)'
                if ($v -and $v.Trim() -ne '') { & $add ($v.Trim('"')) }
            } catch { }
        }
    }

    # --- PATH ---
    foreach ($p in @($env:PATH -split ';')) {
        if ($p -and $p.Trim() -ne '') {
            & $add (Join-Path $p.Trim() $exeFile)
        }
    }

    return $hits
}

function Find-AllIdes {
    # Quet va tra ve MOI IDE tim thay, theo thu tu uu tien cua Get-IdeCatalog.
    # Moi phan tu: Key, Name, Exe, Path, Args
    $found = New-Object System.Collections.ArrayList

    foreach ($def in (Get-IdeCatalog)) {
        try {
            $hits = @(Get-IdeSearchPlan -Key $def.Key -ExeLeaf $def.Exe)
        } catch {
            continue
        }
        if ($hits.Count -eq 0) { continue }

        # Chon ban dau tien tim thay (duong dan quen thuoc da xep uu tien)
        [void]$found.Add((New-Object psobject -Property @{
            Key  = $def.Key
            Name = $def.Name
            Exe  = $def.Exe
            Path = $hits[0]
            Args = $def.Args
        }))
    }

    # Neu khong tim thay IDE "nang" nao, van thu quet sau trong Program Files
    # cho codeblocks / devcpp (truong hop cai vao thu muc la).
    if ($found.Count -eq 0) {
        $pf  = [Environment]::GetFolderPath('ProgramFiles')
        $pfx = [Environment]::GetFolderPath('ProgramFilesX86')
        foreach ($root in @($pf, $pfx)) {
            if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
            foreach ($de in @(@{k='codeblocks';e='codeblocks.exe';n='Code::Blocks'},
                              @{k='devcpp';e='devcpp.exe';n='Dev-C++'})) {
                try {
                    $hit = Get-ChildItem -LiteralPath $root -Filter $de.e -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
                           Select-Object -First 1
                    if ($hit) {
                        [void]$found.Add((New-Object psobject -Property @{
                            Key  = $de.k
                            Name = $de.n
                            Exe  = [System.IO.Path]::GetFileNameWithoutExtension($de.e)
                            Path = $hit.FullName
                            Args = ''
                        }))
                    }
                } catch { }
            }
            if ($found.Count -gt 0) { break }
        }
    }

    return $found
}

function Find-CppIde {
    # Tuong thich nguoc: tra ve duong dan IDE uu tien dau tien (hoac $null).
    $all = @(Find-AllIdes)
    if ($all.Count -eq 0) { return $null }
    return $all[0].Path
}

# --------------------------------------------- WHITELIST TIEN TRINH BIEN DICH
#
# Cac tien trinh nay la CON cua IDE khi hoc sinh bien dich / chay thu bai.
# TUYET DOI khong duoc kill va KHONG tinh vi pham.
function Get-CompileWhitelist {
    # Tra ve mang ten tien trinh (ProcessName, KHONG .exe) duoc phep xuat hien
    # khi hoc sinh bien dich / chay thu bai trong phong thi.
    #
    # QUAN TRONG: moi dong PHAI ket thuc bang dau phay, ke ca dong cuoi.
    # Neu thieu, PowerShell NOI CHUOI lam mot:
    #     "msbuild" "python"  ->  "msbuildpython"
    # va whitelist thanh rac. Da dinh loi nay mot lan - da sua.
    return @(
        'g++', 'gcc', 'cpp', 'cc1', 'cc1plus',
        'gdb', 'as', 'ld', 'ar', 'objdump', 'strip',
        'mingw32-make', 'make', 'cmake', 'ninja', 'msbuild',
        'python', 'pythonw', 'pypy3',
        'java', 'javac', 'javaw',
        'fpc', 'ppc386', 'ppcx64',
        'lazarus',
        'conhost', 'WindowsTerminal', 'cmd', 'OpenConsole',
        'cb_console_runner', 'cb_launcher',
        'codeblocks', 'devcpp', 'Code', 'clion64', 'sublime_text',
        'geany', 'notepad++', 'fp', 'pycharm64'
    )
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

    # --- 8. IDE / trinh soan thao lap trinh --------------------------------
    #
    # KHONG chi Code::Blocks va Dev-C++. Quet MOI IDE co trong Get-IdeCatalog():
    # Code::Blocks, Dev-C++, VS Code, CLion, Sublime Text, Geany, Notepad++,
    # Lazarus, Free Pascal IDE, PyCharm.
    #
    # Thieu IDE KHONG PHAI loi chan: hoc sinh van lam bai qua trinh duyet.
    # Chi bao CANH BAO de giam thi biet ma cai them.
    $ides = @(Find-AllIdes)
    if ($ides.Count -gt 0) {
        $ideNames = ($ides | ForEach-Object { $_.Name }) -join ', '
        Write-Check -Name 'IDE / trinh soan thao' -Ok $true -Detail ('{0} IDE: {1}' -f $ides.Count, $ideNames)
        foreach ($it in $ides) {
            Write-Host ('            - {0}: {1}' -f $it.Name, $it.Path) -ForegroundColor DarkGray
        }
    } else {
        Write-Check -Name 'IDE / trinh soan thao' -Ok $false -Detail 'Khong tim thay IDE nao'
        [void]$failures.Add('Khong tim thay IDE nao tren may. Hoc sinh VAN thi duoc, nhung nen cai Code::Blocks hoac Dev-C++ truoc.')
    }

    Write-Host '  ---------------------------------------------------------------' -ForegroundColor DarkGray

    return New-Object psobject -Property @{
        Failures = $failures
        # Dung $browserInfo (ket qua cua Get-DefaultBrowserInfo o buoc 7).
        # Truoc day ghi $browser - bien nay KHONG ton tai trong scope ->
        # $null -> buoc 1289 bao "Khong co trinh duyet" va chan hoc sinh,
        # du bang kiem tra ngay tren man hinh da in [PASS] voi brave.exe.
        Browser  = $browserInfo
        Ide      = $(if ($ides.Count -gt 0) { $ides[0].Path } else { $null })
        Ides     = $ides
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

    # 1. Dong thanh giam thi (HUD) truoc tien - de no khong con TopMost
    #    de len tren cua so console khi ta hien lai.
    if ($script:Form) {
        try {
            # Cho phep dong (FormClosing se huy neu ExitAuthorized = false)
            $script:ExitAuthorized = $true
            $script:Form.Close()
            $script:Form.Dispose()
            Write-Log 'Da dong thanh giam thi (HUD)'
        } catch {
            Write-Log ('Loi dong HUD: ' + $_.Exception.Message)
        }
        $script:Form = $null
    }

    # 2. Tra lai phim tat he thong
    #
    # Script nay KHONG RegisterHotKey / KHONG SetWindowsHookEx nen khong co
    # hook nao can go. Nhung no CO THE da thay doi:
    #   - policy NoWinKeys (neu ai do bat) -> khong dung toi
    #   - DisableTaskMgr / DisableLockWorkstation -> da tra o buoc 3
    #   - phim F12 chi la GetAsyncKeyState (chi DOC, khong hook) -> khong can go
    # Ghi log de giam thi biet chac chan.
    $null = [Lcoj.Native]::GetAsyncKeyState(0)   # khong lam gi, chi xac nhan API san sang
    Write-Log 'Phim tat he thong: khong co hook nao duoc dat (F12 chi doc trang thai phim)'

    # 3. Dong trinh duyet Kiosk
    try { Close-KioskBrowser } catch { Write-Log ('Loi dong trinh duyet: ' + $_.Exception.Message) }

    # 4. Tra lai do phan giai ban dau
    if ($script:DisplayChanged -and $script:DisplayBefore) {
        try {
            $rc = [Lcoj.Native]::ApplyMode([int]$script:DisplayBefore.W, [int]$script:DisplayBefore.H, [int]$script:DisplayBefore.F)
            Write-Log ('Tra do phan giai ve {0}x{1}: ma {2}' -f $script:DisplayBefore.W, $script:DisplayBefore.H, $rc)
        } catch {
            Write-Log ('Loi tra do phan giai: ' + $_.Exception.Message)
        }
        $script:DisplayChanged = $false
    }

    # 5. Tra registry ve 0 - CHI tra nhung policy chinh ta da ghi duoc.
    #    Neu GPO chan thi chinh ta chua ghi duoc gi -> khong dung vao.
    if ($script:PolicyWritten.Count -gt 0) {
        foreach ($pn in $script:PolicyWritten) {
            Clear-PolicyValue -Name $pn
        }
        $script:PolicyWritten = @()
    }
    $script:RegWasWritten = $false

    # 6. Xoa profile tam + clipboard
    Remove-KioskProfiles
    Clear-ClipboardData

    # 7. Bat lai explorer (taskbar / start menu)
    Start-Explorer

    # 8. Hien lai cua so console
    Show-ConsoleWindow

    Write-Host ''
    Write-Host '  [OK] May tinh da duoc khoi phuc ve trang thai binh thuong.' -ForegroundColor Green
    Write-Host ('  [OK] Nhat ky vi pham: ' + $script:LogFile) -ForegroundColor DarkGray
    Write-Host ''

    Write-Log 'KHOI PHUC HOAN TAT'
}

# ============================================================ THANH GIAM THI
#
# Thanh HUD noi (TopMost) nam tren cung man hinh. Chieu cao 28px, chi dung
# chu ASCII (KHONG emoji, KHONG ky tu Unicode dac biet) vi:
#   * Windows PowerShell 5.1 + WinForms tren mot so may dat codepage khong
#     phai UTF-8 -> emoji hien thanh o vuong hoac loi font.
#   * Font mac dinh (Segoe UI 9pt) khong co glyph emoji mau.
#
# Cac nut:
#   [IDE] Sang IDE        - dua cua so IDE dang mo len tren cung + focus
#   [WEB] Sang De thi     - dua cua so trinh duyet thi len tren cung + focus
#   [+ Doi IDE]           - chi hien khi may co >= 2 IDE
#   Thoat phong thi       - mat khau giam thi
#
# Focus guard (xem vong lap ben duoi):
#   Alt+Tab / chuyen cua so duoc PHEP giua cac cua so trong whitelist
#   (trinh duyet thi, IDE, console bien dich, chinh thanh HUD).
#   Chi tinh VIPHAM khi cua so foreground NAM NGOAI whitelist.

function Start-SupervisorBar {
    param(
        [string]$Title,
        [string]$Resolution,
        [int]$MaxWidthOfScreen,
        [System.Collections.ArrayList]$IdeList,
        [int]$IdeIndex = 0
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $screenW = $MaxWidthOfScreen
    if ($screenW -le 0) { $screenW = 1024 }

    # ---- thong so thanh HUD ----
    $BAR_H      = 28
    $BTN_H      = 22
    $BTN_TOP    = 3
    $PAD        = 8

    $barWidth = $screenW          # full width: thanh luon mong va gon
    if ($barWidth -lt 640) { $barWidth = 640 }

    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = 'None'
    $form.StartPosition   = 'Manual'
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.MinimizeBox     = $false
    $form.MaximizeBox     = $false
    $form.ControlBox      = $false
    $form.Height          = $BAR_H
    $form.Width           = $barWidth
    $form.Left            = 0
    $form.Top             = 0
    $form.BackColor       = [System.Drawing.Color]::FromArgb(15, 23, 42)   # #0F172A
    $form.Opacity         = 1.0
    $form.Font            = New-Object System.Drawing.Font('Segoe UI', 9)

    # ---- nhan thong tin ben trai ----
    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Text      = ('{0}  |  {1}:{2}  |  Vi pham: 0' -f $Title, $script:ExamHost, $script:ExamPort)
    $lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $lblInfo.BackColor = [System.Drawing.Color]::Transparent
    $lblInfo.AutoSize  = $false
    $lblInfo.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $lblInfo.Location  = New-Object System.Drawing.Point($PAD, 0)
    $lblInfo.Height    = $BAR_H
    $lblInfo.Width     = 300
    $form.Controls.Add($lblInfo)

    # ---- nut phai: Thoat phong thi (dat truoc de tinh vi tri tu phai sang) ----
    $xRight = $barWidth - $PAD

    $btnExit = New-Object System.Windows.Forms.Button
    $btnExit.Text      = 'Thoat phong thi'
    $btnExit.FlatStyle = 'Flat'
    $btnExit.FlatAppearance.BorderSize = 0
    $btnExit.BackColor = [System.Drawing.Color]::FromArgb(220, 38, 38)     # #DC2626
    $btnExit.ForeColor = [System.Drawing.Color]::White
    $btnExit.Font      = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnExit.Height    = $BTN_H
    $btnExit.Width     = 104
    $btnExit.Top       = $BTN_TOP
    $xRight -= $btnExit.Width
    $btnExit.Left      = $xRight
    $btnExit.TabStop   = $false
    $form.Controls.Add($btnExit)
    $xRight -= 4

    # ---- nut [Doi IDE]: chi hien khi co >= 2 IDE ----
    $btnSwitch = $null
    if ($IdeList -and $IdeList.Count -ge 2) {
        $btnSwitch = New-Object System.Windows.Forms.Button
        $btnSwitch.Text      = '+ Doi IDE'
        $btnSwitch.FlatStyle = 'Flat'
        $btnSwitch.FlatAppearance.BorderSize = 0
        $btnSwitch.BackColor = [System.Drawing.Color]::FromArgb(51, 65, 85) # slate-700
        $btnSwitch.ForeColor = [System.Drawing.Color]::White
        $btnSwitch.Height    = $BTN_H
        $btnSwitch.Width     = 74
        $btnSwitch.Top       = $BTN_TOP
        $xRight -= $btnSwitch.Width
        $btnSwitch.Left      = $xRight
        $btnSwitch.TabStop   = $false
        $form.Controls.Add($btnSwitch)
        $xRight -= 4
    }

    # ---- nut [WEB] Sang De thi ----
    $btnWeb = New-Object System.Windows.Forms.Button
    $btnWeb.Text      = 'Sang De thi'
    $btnWeb.FlatStyle = 'Flat'
    $btnWeb.FlatAppearance.BorderSize = 0
    $btnWeb.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)      # blue-600
    $btnWeb.ForeColor = [System.Drawing.Color]::White
    $btnWeb.Height    = $BTN_H
    $btnWeb.Width     = 88
    $btnWeb.Top       = $BTN_TOP
    $xRight -= $btnWeb.Width
    $btnWeb.Left      = $xRight
    $btnWeb.TabStop   = $false
    $form.Controls.Add($btnWeb)
    $xRight -= 4

    # ---- nut [IDE] Sang IDE ----
    $btnIde = New-Object System.Windows.Forms.Button
    $btnIde.Text      = 'Sang IDE'
    $btnIde.FlatStyle = 'Flat'
    $btnIde.FlatAppearance.BorderSize = 0
    $btnIde.BackColor = [System.Drawing.Color]::FromArgb(22, 163, 74)      # green-600
    $btnIde.ForeColor = [System.Drawing.Color]::White
    $btnIde.Height    = $BTN_H
    $btnIde.Width     = 72
    $btnIde.Top       = $BTN_TOP
    $xRight -= $btnIde.Width
    $btnIde.Left      = $xRight
    $btnIde.TabStop   = $false
    $form.Controls.Add($btnIde)
    $xRight -= 6

    # nhan thong tin chiem phan con lai ben trai
    $lblInfo.Width = [Math]::Max(120, ($xRight - $PAD))

    $script:Form     = $form
    $script:BtnInfo  = $lblInfo
    $script:Timer    = New-Object System.Windows.Forms.Timer
    $script:Timer.Interval = 500

    # ------------------------------------------------------------ helper: IDE
    $script:ActiveIdeIndex = $IdeIndex
    $getActiveIde = {
        if (-not $script:IdeList -or $script:IdeList.Count -eq 0) { return $null }
        $idx = $script:ActiveIdeIndex
        if ($idx -lt 0 -or $idx -ge $script:IdeList.Count) { $idx = 0 }
        return $script:IdeList[$idx]
    }

    # Tim cua so chinh (MainWindowHandle) cua tien trinh IDE dang chay.
    $findIdeWindow = {
        param([string]$IdeExe)
        try {
            $procs = @(Get-Process -ErrorAction SilentlyContinue |
                       Where-Object { $_.ProcessName -ieq $IdeExe -and $_.MainWindowHandle -ne [IntPtr]::Zero })
            if ($procs.Count -gt 0) { return $procs[0].MainWindowHandle }
        } catch { }
        return [IntPtr]::Zero
    }

    # Chay IDE (khi chua mo hoac hoc sinh da tat).
    $launchIde = {
        $ide = & $getActiveIde
        if (-not $ide) { return }
        try {
            $args = @()
            if ($ide.Args -and $ide.Args.Trim() -ne '') {
                $args = $ide.Args.Trim() -split '\s+'
            }
            $null = Start-Process -FilePath $ide.Path -ArgumentList $args -PassThru -ErrorAction Stop
            Write-Log ('[HUD] khoi chay lai IDE: ' + $ide.Path)
        } catch {
            Write-Log ('[HUD] khong khoi chay duoc IDE: ' + $_.Exception.Message)
        }
    }

    # ---------------------------------------------------- nut [IDE] Sang IDE
    $btnIde.Add_Click({
        try {
            $ide = & $getActiveIde
            if (-not $ide) {
                Write-Log '[HUD] chua chon IDE - bo qua'
                return
            }
            $hwnd = & $findIdeWindow $ide.Exe
            if ($hwnd -eq [IntPtr]::Zero) {
                # IDE da bi tat -> khoi chay lai
                & $launchIde
                Start-Sleep -Milliseconds 900
                $hwnd = & $findIdeWindow $ide.Exe
            }
            if ($hwnd -ne [IntPtr]::Zero) {
                $null = [Lcoj.Native]::ForceForeground($hwnd)
                Write-Log ('[HUD] dua IDE len truoc: ' + $ide.Name)
            } else {
                Write-Log '[HUD] khong tim thay cua so IDE'
            }
        } catch {
            Write-Log ('[HUD] loi nut IDE: ' + $_.Exception.Message)
        }
    })

    # -------------------------------------------------- nut [WEB] Sang De thi
    $btnWeb.Add_Click({
        try {
            $hwnd = [IntPtr]::Zero
            if ($script:BrowserProcess -and -not $script:BrowserProcess.HasExited) {
                try {
                    $script:BrowserProcess.Refresh()
                    $hwnd = $script:BrowserProcess.MainWindowHandle
                } catch { }
            }
            if (($hwnd -eq [IntPtr]::Zero) -and ($script:BrowserMainHwnd -ne [IntPtr]::Zero)) {
                $hwnd = $script:BrowserMainHwnd
            }
            if ($hwnd -ne [IntPtr]::Zero) {
                $script:BrowserMainHwnd = $hwnd
                $null = [Lcoj.Native]::ForceForeground($hwnd)
                Write-Log '[HUD] dua trinh duyet thi len truoc'
            } else {
                Write-Log '[HUD] khong tim thay cua so trinh duyet thi'
            }
        } catch {
            Write-Log ('[HUD] loi nut WEB: ' + $_.Exception.Message)
        }
    })

    # --------------------------------------------------------- nut [+ Doi IDE]
    if ($btnSwitch) {
        $btnSwitch.Add_Click({
            try {
                if (-not $script:IdeList -or $script:IdeList.Count -lt 2) { return }

                $dlg = New-Object System.Windows.Forms.Form
                $dlg.Text            = 'Chon IDE'
                $dlg.Size            = New-Object System.Drawing.Size(420, 320)
                $dlg.StartPosition   = 'CenterScreen'
                $dlg.FormBorderStyle = 'FixedDialog'
                $dlg.MaximizeBox     = $false
                $dlg.MinimizeBox     = $false
                $dlg.TopMost         = $true
                $dlg.Font            = New-Object System.Drawing.Font('Segoe UI', 10)

                $lbl = New-Object System.Windows.Forms.Label
                $lbl.Text     = 'Chon IDE de chuyen sang:'
                $lbl.Location = New-Object System.Drawing.Point(16, 12)
                $lbl.Size     = New-Object System.Drawing.Size(380, 22)
                $dlg.Controls.Add($lbl)

                $list = New-Object System.Windows.Forms.ListBox
                $list.Location = New-Object System.Drawing.Point(16, 40)
                $list.Size     = New-Object System.Drawing.Size(372, 180)
                $list.Font     = New-Object System.Drawing.Font('Segoe UI', 10)
                foreach ($it in $script:IdeList) { [void]$list.Items.Add($it.Name) }
                if ($script:ActiveIdeIndex -ge 0 -and $script:ActiveIdeIndex -lt $list.Items.Count) {
                    $list.SelectedIndex = $script:ActiveIdeIndex
                }
                $dlg.Controls.Add($list)

                $ok = New-Object System.Windows.Forms.Button
                $ok.Text         = 'Chon'
                $ok.Location     = New-Object System.Drawing.Point(186, 232)
                $ok.Size         = New-Object System.Drawing.Size(96, 32)
                $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $dlg.Controls.Add($ok)

                $cancel = New-Object System.Windows.Forms.Button
                $cancel.Text         = 'Huy'
                $cancel.Location     = New-Object System.Drawing.Point(292, 232)
                $cancel.Size         = New-Object System.Drawing.Size(96, 32)
                $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
                $dlg.Controls.Add($cancel)

                $dlg.AcceptButton = $ok
                $dlg.CancelButton = $cancel
                $dlg.Add_Shown({ $list.Focus() })

                $answer = $dlg.ShowDialog($script:Form)
                $sel = $list.SelectedIndex
                $dlg.Dispose()

                if ($answer -eq [System.Windows.Forms.DialogResult]::OK -and $sel -ge 0) {
                    $script:ActiveIdeIndex = $sel
                    $ide = $script:IdeList[$sel]
                    Write-Log ('[HUD] doi IDE sang: ' + $ide.Name + ' (' + $ide.Path + ')')

                    # Mo IDE moi neu chua chay, roi dua len truoc
                    $hwnd = & $findIdeWindow $ide.Exe
                    if ($hwnd -eq [IntPtr]::Zero) { & $launchIde; Start-Sleep -Milliseconds 900 }
                    $hwnd = & $findIdeWindow $ide.Exe
                    if ($hwnd -ne [IntPtr]::Zero) {
                        $null = [Lcoj.Native]::ForceForeground($hwnd)
                    }
                }
            } catch {
                Write-Log ('[HUD] loi nut Doi IDE: ' + $_.Exception.Message)
            }
        })
    }

    # ------------------------------------------------------ nut Thoat phong thi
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

    # ================================================================ VONG LAP
    #
    # Whitelist-Aware Focus Guard:
    #   - Cua so foreground thuoc whitelist  -> KHONG tinh vi pham
    #     (trinh duyet thi, IDE, console bien dich, chinh thanh HUD)
    #   - Ngoai whitelist                    -> +1 vi pham, keo focus ve trinh duyet
    #
    # Khong con chan cung Alt+Tab: Alt+Tab giua cac cua so whitelist la HOP LE
    # (chuyen sang IDE de code, chuyen ve de xem de bai).
    $script:Timer.Add_Tick({
        try {
            # ---- doc danh sach tien trinh MOT lan moi 500ms ----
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

            # ---- 1. Diet cac tien trinh bi cam ----
            foreach ($name in $script:KillList) {
                if (-not $snapshot.ContainsKey($name)) { continue }
                foreach ($p in $snapshot[$name]) {
                    if (& $isProtected $p.Id) { continue }
                    $script:Warnings++
                    Write-Log ('Phat hien va dung {0} (PID {1})' -f $p.ProcessName, $p.Id)
                    try { $p.Kill() } catch { }
                }
            }

            # ---- 2. Diet moi trinh duyet KHAC trinh duyet thi ----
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

            # ---- 3. Focus Guard co whitelist ----
            $fgPid  = [Lcoj.Native]::ForegroundPid()
            $fgName = ''
            if ($fgPid -ne 0) {
                try {
                    $fgProc = Get-Process -Id $fgPid -ErrorAction Stop
                    $fgName = $fgProc.ProcessName
                } catch {
                    $fgName = ''
                }
            }

            if ($fgName -ne '') {
                $allowed = @($script:AllowedForeground | ForEach-Object { $_.ToLowerInvariant() })
                $leaf    = $fgName.ToLowerInvariant()
                $inList  = ($allowed -contains $leaf)

                if (-not $inList) {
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
            }

            # ---- 4. Cap nhat thanh giam thi ----
            $lblInfo.Text = ('{0}  |  {1}:{2}  |  Vi pham: {3}' -f $Title, $script:ExamHost, $script:ExamPort, $script:Warnings)
            if ($script:Warnings -gt 0) {
                $lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(251, 146, 60)
            } else {
                $lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
            }

            # ---- 5. Giu thanh HUD luon nam tren cung ----
            if (-not $form.TopMost) { $form.TopMost = $true }

            # ---- 6. F12: bat/tat thanh giam thi (phim tat TOAN CUC) ----
            #
            # GetAsyncKeyState tra ve bit 0x8000 khi phim dang duoc giu.
            # Phai kiem tra ca lan truoc ($script:F12WasDown) de moi lan bam
            # chi dao trang thai MOT lan - neu khong, giu phim se bat/tat
            # lien tuc 2 lan/giay.
            $f12Down = (([Lcoj.Native]::GetAsyncKeyState(0x7B)) -band 0x8000) -ne 0
            if ($f12Down -and -not $script:F12WasDown) {
                if ($form.Visible) {
                    $form.Hide()
                    Write-Log 'F12: an thanh giam thi'
                } else {
                    $form.Show()
                    $form.TopMost = $true
                    Write-Log 'F12: hien thanh giam thi'
                }
            }
            $script:F12WasDown = $f12Down
        } catch {
            Write-Log ('Loi trong vong lap giam sat: ' + $_.Exception.Message)
        }
    })

    Write-Host ''
    Write-Host '  Da khoa may. Thanh dieu khien nam o canh tren man hinh.' -ForegroundColor Cyan
    Write-Host '  Bam [Sang IDE] / [Sang De thi] de chuyen nhanh.' -ForegroundColor Cyan
    Write-Host '  Bam [Thoat phong thi] va nhap mat khau de ket thuc.' -ForegroundColor Cyan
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

    # Sinh cau hinh SEB theo DUNG IP:Port vua nhap (khong dung file .seb tinh).
    #
    # File .seb dong goi san chi co mot IP co dinh -> sai o moi phong thi khac.
    # O day ta thay placeholder __LCOJ_STARTURL__ va them URLFilterRules cho
    # dung host:port, ghi ra %TEMP%\lcoj_contest.seb.
    $script:SebFile = New-ContestSebFile -Url $script:ExamUrl `
        -SrvHost $script:ExamHost -SrvPort $script:ExamPort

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
    $script:IdeList = New-Object System.Collections.ArrayList
    foreach ($it in @($check.Ides)) {
        if ($it) { [void]$script:IdeList.Add($it) }
    }
    $script:ActiveIdeIndex = 0

    if (-not $browser) {
        Write-Host '  [FAIL] Khong co trinh duyet de mo phong thi.' -ForegroundColor Red
        return 3
    }

    # Neu may co >= 2 IDE: hoi hoc sinh chon IDE TRUOC khi khoa may.
    # (Neu chi co 1 IDE thi dung luon, khong hoi cho nhanh.)
    #
    # Hoi o day la dung luc: man hinh con binh thuong, chua tat explorer,
    # chua khoa Task Manager -> hop thoai chac chan hien duoc.
    if ($script:IdeList.Count -ge 2) {
        $picked = Show-IdePickerDialog -IdeList $script:IdeList
        if ($picked -ge 0) {
            $script:ActiveIdeIndex = $picked
            Write-Log ('Hoc sinh chon IDE: ' + $script:IdeList[$picked].Name)
        } else {
            Write-Log 'Hoc sinh bo qua hop thoai chon IDE - dung IDE dau tien.'
        }
    } elseif ($script:IdeList.Count -eq 1) {
        Write-Log ('Chi co 1 IDE: ' + $script:IdeList[0].Name)
    }

    # --- 3. Bat dau khoa may -------------------------------------------------
    $script:NeedRestore = $true

    # 3.1 Bao ve chinh ta + toan bo chuoi tien trinh cha (cmd.exe, conhost,
    #     wt.exe neu Windows Terminal la console mac dinh).
    $script:ProtectedPids = @(Get-AncestorProcessIds -StartPid $PID -Depth 5)

    # 3.1b WHITELIST cua so duoc phep (Focus Guard).
    #
    # Gom: trinh duyet thi + MOI IDE tim duoc + tien trinh bien dich/chay thu
    # + shell cua chinh script + thanh HUD.
    #
    # Cua so foreground nam trong danh sach nay KHONG bi tinh vi pham ->
    # Alt+Tab giua "de bai" va "IDE" la hop le, khong con nhay vi pham oan.
    $script:CompileWhitelist = @(Get-CompileWhitelist)

    $ideNames = @()
    foreach ($it in $script:IdeList) {
        if ($it.Exe) { $ideNames += $it.Exe }
    }

    $script:AllowedForeground = @($browser.Leaf) + $ideNames + $script:CompileWhitelist + @(
        'powershell', 'pwsh', 'conhost', 'notepad'
    )
    $script:AllowedForeground = @($script:AllowedForeground |
        Where-Object { $_ -and $_.Trim() -ne '' } | ForEach-Object { $_.Trim() } |
        Select-Object -Unique)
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

    # 3.8 Mo IDE
    #
    # Dung $script:IdeList (quote MOI IDE tim duoc) thay vi 1 duong dan duy nhat.
    # Mo IDE dang duoc chon ($script:ActiveIdeIndex). Cac IDE khac se duoc mo
    # khi hoc sinh bam [+ Doi IDE] tren thanh HUD.
    if ($script:IdeList.Count -gt 0) {
        $chosen = $script:IdeList[$script:ActiveIdeIndex]
        try {
            $ideArgs = @()
            if ($chosen.Args -and $chosen.Args.Trim() -ne '') {
                $ideArgs = $chosen.Args.Trim() -split '\s+'
            }
            $null = Start-Process -FilePath $chosen.Path -ArgumentList $ideArgs -PassThru -ErrorAction Stop
            $script:IdePath = $chosen.Path
            Write-Log ('Da mo IDE: ' + $chosen.Name + ' -> ' + $chosen.Path)
        } catch {
            Write-Log ('Khong mo duoc IDE ' + $chosen.Name + ': ' + $_.Exception.Message)
        }
    } else {
        Write-Log 'Khong tim thay IDE nao - hoc sinh van vao thi duoc voi trinh duyet.'
        Write-Host '  [CANH BAO] Khong tim thay IDE nao tren may.' -ForegroundColor Yellow
        Write-Host '             Hoc sinh van lam bai duoc; bao giam thi cai IDE.' -ForegroundColor Yellow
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
        Start-SupervisorBar -Title $title -Resolution $resolution -MaxWidthOfScreen $script:MaxW `
            -IdeList $script:IdeList -IdeIndex $script:ActiveIdeIndex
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
