# LCOJ — Phòng thi lập trình C++ Portable cho Windows

Giải pháp **Zero-Install, hoàn toàn offline** để tổ chức thi lập trình C++ trong
phòng máy 100% Windows, máy học sinh dùng **tài khoản User thường (không có
quyền Administrator)**.

Không cần cài Docker. Không cần Internet. Không cần biên dịch gì.

| Thành phần | Chạy ở đâu | Cần gì |
| --- | --- | --- |
| Máy chủ DOMjudge (máy ảo Debian 12) | Máy thầy | QEMU portable + `lcoj-domjudge.qcow2` |
| Bộ phong tỏa phòng thi (PowerShell) | Máy học sinh | Windows 10/11 + Edge + Dev-C++/Code::Blocks |

---

## 1. Tải bộ cài

Vào **Actions** → **build portable windows** → **Run workflow**, đợi khoảng
30–60 phút, rồi tải artifact **LCOJ-Portable-Windows**.

```
LCOJ-Portable-Windows.zip
├── 1_MO_PHONG_THI.bat           ← máy thầy: mở phòng thi
├── 2_TAT_PHONG_THI.bat          ← máy thầy: tắt phòng thi an toàn
├── HUONG_DAN_GIAO_VIEN.txt      ← đọc file này trước
├── lcoj-domjudge.qcow2          ← máy ảo DOMjudge (dữ liệu bài thi)
├── qemu/                        ← QEMU portable cho Windows x64
└── exam-client/                 ← bộ cài cho máy học sinh
    ├── 1_VAO_PHONG_THI.bat
    ├── lcoj-lockdown.ps1
    ├── 2_THOAT_PHONG_THI.bat
    ├── LCOJ-Contest.seb
    └── README.md
```

---

## 2. Dùng trong 4 bước

```text
1. Giải nén ra ổ cứng, ví dụ  C:\LCOJ\
      (đường dẫn ngắn, không dấu)

2. Máy thầy: nhấp đúp  1_MO_PHONG_THI.bat
      → đợi "PHONG THI DA SAN SANG" (~20-60 giây)
      → trình duyệt tự mở http://localhost:8080/

3. Máy thầy: chạy  ipconfig  để lấy IPv4, ví dụ 192.168.1.100
   Máy học sinh: mở trình duyệt, tải
      http://192.168.1.100:8080/client/LCOJ-Client.zip
      → giải nén → nhấp đúp  1_VAO_PHONG_THI.bat
      → nhập Họ tên/SBD + IP máy thầy

4. Hết giờ:
      → máy học sinh: nút [Thoát (Giám thị)] + mật khẩu  lcoj2026
      → máy thầy: nhấp đúp  2_TAT_PHONG_THI.bat  (đợi "DA TAT AN TOAN")
```

> **Không tắt máy thầy bằng nút nguồn khi phòng thi đang chạy.** Luôn dùng
> `2_TAT_PHONG_THI.bat` để MariaDB đóng sạch.

---

## 3. Bộ phong tỏa phòng thi làm gì

**Trước khi khóa** — bảng kiểm tra `[PASS]/[FAIL]`:

| Mục | Cách kiểm tra |
| --- | --- |
| Đa màn hình | `System.Windows.Forms.Screen::AllScreens` phải = 1 |
| Độ phân giải | `EnumDisplaySettingsW` quét toàn bộ mode → `ChangeDisplaySettingsW` ép `max(W×H)` |
| Remote Desktop | `SystemInformation::TerminalServerSession` phải = `$false` |
| Máy ảo | `Win32_ComputerSystem.Manufacturer/Model` chứa `vmware`, `virtualbox`, `qemu`, `xen`, `parallels`, `innotek`, `bochs` |
| Điều khiển từ xa | tên tiến trình khớp `teamviewer\|anydesk\|ultraviewer\|rustdesk\|parsec\|sunlogin\|awesun\|screenconnect` |
| LAN | `TcpClient` tới `<IP>:8080`, timeout 3 s |
| Trình duyệt | `HKCU\...\UrlAssociations\http\UserChoice\ProgId` → `HKCR\<ProgId>\shell\open\command`, fallback `msedge.exe` |
| IDE | `devcpp.exe` / `codeblocks.exe` trong `Program Files`, `Program Files (x86)`, `C:\`, `D:\` |

**Trong lúc thi**

* `DisableTaskMgr = 1`, `DisableLockWorkstation = 1` trong
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System`
* Ép độ phân giải tối đa; tắt `explorer.exe` (mất Taskbar / Start Menu)
* Xoá clipboard; mở IDE + trình duyệt Kiosk với profile tạm cách ly
* Watchdog 500 ms: diệt `Taskmgr`, `explorer`, `SnippingTool`,
  `ScreenClippingHost`, `obs64`, `zalo`, `telegram`, `discord`, `TeamViewer`,
  `AnyDesk`, `UltraViewer_Desktop`, `wt`, `cmd` và mọi trình duyệt khác
  trình duyệt đang thi
* Nếu cửa sổ active không nằm trong danh sách cho phép → đếm vi phạm, ghi log,
  **ép tiêu điểm quay lại** trình duyệt thi
* Thanh giám thị `TopMost`: `Họ tên | Độ phân giải | Vi phạm: N | [Thoát (Giám thị)]`

**An toàn tuyệt đối:** toàn bộ thay đổi nằm trong `try { } finally { }`. Dù có
lỗi bất ngờ, `finally` vẫn trả registry về `0`, khôi phục độ phân giải, đóng
Kiosk và bật lại `explorer.exe`. Không bao giờ để màn hình đen.

---

## 4. Giới hạn đã biết (đọc trước khi triển khai)

Đây là giới hạn **không thể khắc phục khi chạy bằng tài khoản User thường** —
không phải lỗi của bộ script:

1. **Ctrl+Alt+Del không chặn được.** Tổ hợp này do Winlogon xử lý ở mức hệ
   điều hành. Ta chỉ vô hiệu hoá mục *Task Manager* trong màn hình đó.
2. **Task Manager của Admin** không bị ảnh hưởng bởi policy `HKCU` của học sinh.
   Muốn chặn phải đặt policy ở `HKLM` (cần Admin).
3. **Tắt nguồn / reset** làm `finally` không chạy → dùng `2_THOAT_PHONG_THI.bat`.
4. **Alt+F4 vẫn đóng được cửa sổ Kiosk**; thanh giám thị vẫn đếm vi phạm + ghi log.
5. **Không dùng keyboard hook.** `WH_KEYBOARD_LL` không nhận sự kiện khi có
   cửa sổ quyền cao hơn đang mở (UIPI), không chặn được Ctrl+Alt+Del, và có
   thể bị hệ thống gỡ. Script **không hứa chặn phím** — chỉ giám sát + ghi log.
6. **Edge Kiosk không phải môi trường cách ly tuyệt đối.** Cần chống gian lận
   nghiêm ngặt thì dùng thêm Safe Exam Browser (`LCOJ-Contest.seb`) hoặc bật
   AppLocker bằng tài khoản Admin của nhà trường.
7. **Không có `/dev/kvm` trên GitHub Actions** → máy ảo chạy bằng TCG trong lúc
   build; trên máy thầy, `1_MO_PHONG_THI.bat` tự dùng WHPX nếu có (nhanh hơn
   nhiều khi chấm bài), nếu không thì lui về TCG.

---

## 5. Cấu trúc repo

```
.
├── .github/workflows/
│   ├── build-base-domjudge.yml      # build MỘT LẦN: base image + DOMjudge
│   └── build-portable-windows.yml   # mỗi lần phát hành: base + LCOJ + đóng gói
├── exam-client/                     # → nén thành LCOJ-Client.zip cho học sinh
│   ├── 1_VAO_PHONG_THI.bat
│   ├── lcoj-lockdown.ps1            # toàn bộ logic phong tỏa
│   ├── 2_THOAT_PHONG_THI.bat
│   ├── 2_THOAT_PHONG_THI.ps1
│   ├── LCOJ-Contest.seb
│   └── README.md
├── portable/
│   ├── build-vm/
│   │   ├── guest-install.sh         # chạy trong VM THẬT (systemd): cài DOMjudge
│   │   └── lcoj-customize.sh        # virt-customize: thêm LCOJ vào base image
│   └── teacher/
│       ├── 1_MO_PHONG_THI.bat
│       ├── 2_TAT_PHONG_THI.bat
│       └── HUONG_DAN_GIAO_VIEN.txt
├── custom-ui/                       # giao diện LCOJ (nhúng vào DOMjudge)
├── tools/                           # script kiểm tra, chạy trong CI
│   ├── check-yaml.py
│   ├── check-powershell.py
│   ├── check-batch.py
│   ├── check-seb.py
│   └── check-encoding.py
├── docker-legacy/                   # cách cũ (Docker Desktop + WSL2) — không còn là đường chính
└── legacy-installer/                # cách cũ hơn nữa (cài tay trên Linux)
```

---

## 6. Kiểm tra trước khi tin dùng

Workflow chạy các bước kiểm tra **trước** khi build máy ảo, nên nếu có lỗi cú
pháp thì biết ngay trong 2 phút đầu:

| Kiểm tra | Công cụ |
| --- | --- |
| YAML workflow | PyYAML + kiểm tra key trùng, `runs-on`, `needs`, step rỗng |
| PowerShell | `[Parser]::ParseFile` (PSScriptAnalyzer) + `tree-sitter-powershell` |
| Khối C# trong `Add-Type` | `tools/check-powershell.py` (cấm `$"..."`, `?.`, `out var` — C# 5) |
| Batch | `tools/check-batch.py` (CRLF, caret cuối dòng, `goto` tới nhãn không tồn tại) |
| Bash | `shellcheck -S warning` + `bash -n` |
| Safe Exam Browser | `tools/check-seb.py` (plist, hash SHA-256, không comment XML) |
| Encoding | `tools/check-encoding.py` (`.bat/.ps1/.txt` CRLF, `.txt` có BOM, `.sh` LF) |
| Gói zip cuối | kiểm tra QEMU có `.dll` + `share/`, image > 500 MB, không có tiền tố `staging/` |

Chạy lại toàn bộ ở máy local:

```bash
python3 tools/check-yaml.py
python3 tools/check-batch.py exam-client/*.bat portable/teacher/*.bat
python3 tools/check-seb.py
python3 tools/check-encoding.py
shellcheck -S warning portable/build-vm/*.sh
```

---

## 7. Giao diện LCOJ (`custom-ui/`)

Không đổi so với trước. Khi build máy ảo:

* `custom-ui/public/` → `/usr/share/domjudge/webapp/public/`
  (DOMjudge tự nạp mọi file trong `css/custom/` và `js/custom/`)
* `custom-ui/templates/` → `/usr/share/domjudge/webapp/templates/`
  **chỉ khi** thư mục có ít nhất một file `.twig`; nếu chỉ có README thì giữ
  nguyên template gốc cho an toàn

Xem `custom-ui/public/README.md` và `custom-ui/templates/README.md`.
