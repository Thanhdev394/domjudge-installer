# exam-client — Bộ phong tỏa phòng thi LCOJ (Zero-Compile)

Thư mục này là **toàn bộ** thứ chạy trên máy học sinh. Không có file `.exe` nào
phải biên dịch, không cần cài đặt, không cần quyền Administrator.

Trên máy thầy, thư mục này được nén thành `LCOJ-Client.zip` và đặt tại
`http://<IP_MAY_THAY>:8080/client/LCOJ-Client.zip` để học sinh tải về bằng LAN.

## Nội dung

| File | Vai trò |
| --- | --- |
| `1_VAO_PHONG_THI.bat` | **Học sinh bấm file này.** Gọi `lcoj-lockdown.ps1` |
| `lcoj-lockdown.ps1` | Toàn bộ logic: kiểm tra hệ thống, khóa máy, watchdog, thanh giám thị, khôi phục |
| `2_THOAT_PHONG_THI.bat` | **Giám thị dùng khi khẩn cấp.** Gọi `2_THOAT_PHONG_THI.ps1` |
| `2_THOAT_PHONG_THI.ps1` | Khôi phục máy khi buổi thi bị crash / mất điện / treo |
| `LCOJ-Contest.seb` | Cấu hình Safe Exam Browser (dự phòng, xem mục cuối) |

## Cách dùng trên máy học sinh

1. Giải nén `LCOJ-Client.zip` ra Desktop (hoặc thư mục bất kỳ ghi được).
2. Nhấp đúp `1_VAO_PHONG_THI.bat`.
3. Nhập **Họ tên / SBD** và **IP máy thầy** (ví dụ `192.168.1.100`).
4. Xem bảng kiểm tra hệ thống:
   * Tất cả `[PASS]` → máy tự khóa và mở phòng thi.
   * Có `[FAIL]` → đọc dòng ghi chú bên cạnh, sửa rồi bấm **Thử lại**.
5. Làm bài trong Edge Kiosk toàn màn hình + Dev-C++ / Code::Blocks.
6. Khi hết giờ, giám thị bấm nút **[Thoát (Giám thi)]** ở cạnh trên màn hình và
   nhập mật khẩu `lcoj2026`.

## Cơ chế bảo vệ

**Trước khi khóa (Pre-flight check)**

| Mục | Cách kiểm tra |
| --- | --- |
| Đa màn hình | `System.Windows.Forms.Screen::AllScreens` — phải = 1 |
| Độ phân giải | `EnumDisplaySettingsW` quét toàn bộ mode, chọn `max(W×H)` |
| Remote Desktop | `SystemInformation::TerminalServerSession` — phải = `$false` |
| Máy ảo | `Win32_ComputerSystem.Manufacturer/Model` chứa `vmware`, `virtualbox`, `qemu`, `xen`, `parallels`, `innotek`, `bochs` |
| Điều khiển từ xa | Tên tiến trình khớp `teamviewer|anydesk|ultraviewer|rustdesk|parsec|sunlogin|awesun|screenconnect` |
| LAN | `TcpClient.BeginConnect` tới `<IP>:8080`, timeout 3 giây |
| Trình duyệt | `HKCU\...\UrlAssociations\http\UserChoice\ProgId` → `HKCR\<ProgId>\shell\open\command` → fallback `msedge.exe` |
| IDE | `devcpp.exe` / `codeblocks.exe` trong `Program Files`, `Program Files (x86)`, `C:\`, `D:\` |

> **Anti-VM cố ý không kiểm tra cờ hypervisor của CPU.** Windows 11 bật
> VBS/Memory Integrity cũng bật cờ đó → sẽ báo nhầm máy thật là máy ảo.

**Trong lúc thi**

* `DisableTaskMgr = 1`, `DisableLockWorkstation = 1` trong
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System`.
* Ép độ phân giải tối đa bằng `ChangeDisplaySettingsW`.
* `explorer.exe` bị tắt (mất Taskbar / Start Menu / các cửa sổ đang mở dở).
* Clipboard bị xoá cả lúc vào và lúc ra.
* Vòng lặp 500 ms:
  * diệt `Taskmgr`, `explorer`, `SnippingTool`, `ScreenClippingHost`, `obs64`,
    `zalo`, `telegram`, `discord`, `TeamViewer`, `AnyDesk`,
    `UltraViewer_Desktop`, `wt`, `cmd`;
  * diệt mọi trình duyệt **khác** trình duyệt đang thi;
  * nếu cửa sổ đang active không nằm trong danh sách cho phép
    (trình duyệt thi / Dev-C++ / Code::Blocks / thanh giám thị) thì đếm 1 vi phạm,
    ghi log và **ép tiêu điểm quay lại** trình duyệt thi.
* Thanh giám thị (TopMost) hiện: `Họ tên | Độ phân giải | Vi phạm: N | [Thoát (Giám thị)]`.
* Log: `%TEMP%\lcoj_anticheat.log`.

**Khôi phục**

Toàn bộ phần thay đổi máy nằm trong `try { } finally { }`. Dù có lỗi bất ngờ,
`finally` vẫn:

1. Đóng trình duyệt Kiosk.
2. Trả độ phân giải về giá trị đã lưu.
3. Trả `DisableTaskMgr = 0`, `DisableLockWorkstation = 0`.
4. Xoá `%TEMP%\lcoj_kiosk_profile`, xoá clipboard.
5. Bật lại `explorer.exe`.

## Giới hạn đã biết (cần nói trước với nhà trường)

Đây là những giới hạn **không thể khắc phục khi chạy bằng tài khoản User
thường**, không phải lỗi code:

1. **Ctrl+Alt+Del không chặn được.** Tổ hợp này do Winlogon xử lý ở mức hệ
   điều hành; không phần mềm nào ở chế độ user-mode chặn được nó. Ta chỉ vô
   hiệu hoá được mục *Task Manager* trong màn hình đó (nhờ `DisableTaskMgr`),
   và `DisableLockWorkstation` chặn *Lock*.
2. **Task Manager của Admin.** Nếu một tài khoản Administrator đăng nhập và mở
   Task Manager bằng quyền Admin, policy `HKCU` của tài khoản học sinh không
   áp dụng cho tài khoản đó. Muốn chống, phải đặt policy ở `HKLM` (cần Admin).
3. **Học sinh có thể tắt nguồn / reset máy.** Khi đó `finally` không chạy. Dùng
   `2_THOAT_PHONG_THI.bat` để khôi phục. Đây là lý do file đó tồn tại.
4. **Alt+F4 vẫn đóng được cửa sổ Kiosk** (Windows cho phép). Khi cửa sổ Kiosk
   đóng, thanh giám thị vẫn còn và vi phạm được đếm + ghi log. Nếu cần chặn
   tuyệt đối, phải dùng `WH_KEYBOARD_LL` — xem cảnh báo ngay dưới.
5. **Không dùng `WH_KEYBOARD_LL` để chặn phím.** Hook bàn phím mức thấp:
   * không nhận được sự kiện khi cửa sổ đang active chạy ở mức integrity cao
     hơn (UIPI) — ví dụ bất kỳ hộp thoại UAC nào;
   * vẫn không chặn được Ctrl+Alt+Del;
   * hook có thể bị hệ thống gỡ nếu callback chậm.
   Vì vậy bộ script này **không** hứa chặn phím, chỉ giám sát và ghi log.
6. **Edge Kiosk không phải là môi trường cách ly tuyệt đối.** `--kiosk` ẩn
   thanh địa chỉ / tab / DevTools nhưng vẫn là một tiến trình Windows bình
   thường; học sinh rành máy có thể tìm cách thoát. Nếu cần chống gian lận
   nghiêm ngặt, hãy dùng Safe Exam Browser (mục dưới) và/hoặc bật AppLocker
   bằng tài khoản Admin của nhà trường.

## Safe Exam Browser (dự phòng)

`LCOJ-Contest.seb` dành cho trường đã cài Safe Exam Browser bản Windows.

**Đây là file MẪU, không phải file dùng trực tiếp.** `startURL` chứa
placeholder `__LCOJ_STARTURL__`. `lcoj-lockdown.ps1` sinh file `.seb` thật ở
`%TEMP%\lcoj_contest.seb` khi học sinh nhập địa chỉ máy chủ: nó thay
placeholder bằng `http://<IP>:<Cổng>/` đúng như đã nhập và thêm
`URLFilterRules` cho đúng `IP:Cổng` đó. **Đừng sửa `startURL` bằng tay** —
mỗi phòng thi một IP khác nhau.

| Khóa | Giá trị |
| --- | --- |
| `startURL` | `__LCOJ_STARTURL__` (placeholder, script thay lúc chạy) |
| `hashedQuitPassword` | `a5c71158e104d55034c9cf9b0f5b7099533386e03fae8bed796de07670ace907` (SHA-256 của `lcoj2026`) |
| `createNewDesktop` | `<true/>` |
| `URLFilterEnable` | `<true/>`, cho `192.168.*`, `10.*`, `172.16.*`, `localhost`, `127.0.0.1` + `IP:Cổng` thực tế |
| `permittedProcesses` | 20 mục: Code::Blocks, Dev-C++, VS Code, CLion, Sublime, Geany, Notepad++, Lazarus, FPC, PyCharm + `g++.exe`, `gcc.exe`, `gdb.exe`, `mingw32-make.exe`, `cmake.exe`, `python.exe`, `java.exe`, `javac.exe`, `fpc.exe`, `conhost.exe` |
| `allowUserToChooseApp` | `<true/>` |

Lưu ý:

* SEB so sánh hash **không phân biệt hoa thường**, nhưng ở đây ghi chữ thường
  theo đúng chuẩn.
* File `.seb` **không được chứa comment XML** — SEB từ chối parse. File này
  không có comment nào; nếu sửa, đừng thêm `<!-- ... -->`.
* Mở `.seb` từ **desktop mặc định**, đừng mở từ trong Edge Kiosk của
  `lcoj-lockdown.ps1`: `createNewDesktop` sẽ tạo thêm một desktop riêng của SEB
  và chồng lên cơ chế khóa của script.
* Nếu muốn dùng `.seb` cho một phòng cố định mà không qua
  `lcoj-lockdown.ps1`, hãy thay `__LCOJ_STARTURL__` bằng
  `http://<IP>:<Cổng>` (không có dấu `/` cuối) và thêm
  `<string><IP>:<Cổng></string>` vào `URLFilterRules`.

## Yêu cầu hệ thống máy học sinh

| Yêu cầu | Ghi chú |
| --- | --- |
| Windows 10 hoặc 11 (64-bit) | Windows PowerShell 5.1 có sẵn |
| Microsoft Edge | Có sẵn trên mọi bản Windows 10/11 |
| **Một** IDE lập trình | Phải cài **trước**. Hỗ trợ: Code::Blocks, Dev-C++, VS Code, CLion, Sublime Text, Geany, Notepad++, Lazarus, Free Pascal IDE, PyCharm. Không có IDE nào thì **vẫn vào thi được** (chỉ thiếu công cụ soạn code) |
| Tài khoản User thường | **Không** cần Admin, **không** cần cài đặt gì |
| Mạng LAN tới máy thầy | Cùng dải IP, cổng `8080` mở |
