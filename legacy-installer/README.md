# legacy-installer — bản cài DOMjudge cũ (không dùng Docker)

Thư mục này giữ lại nguyên trạng script cài đặt **DOMjudge theo kiểu thủ công**
của repo cũ. Script này:

* Cài trên **Ubuntu / Debian server trần** (không có Docker).
* Dùng `apt` để cài Apache2, PHP, MySQL, gcc/g++/Java/GHC/FPC…
* Tải và biên dịch DOMjudge từ source (`RELEASE=domjudge-8.2.2`).
* Cấu hình `apache2`, tạo user `domjudge-run`, tạo chroot, viết 2 systemd unit
  (`judgehost.service`, `judgehost_cgroups.service`).

## Cách dùng

```bash
sudo bash install.sh
```

Script chạy dài, tự `apt install`, tự build DOMjudge và **kết thúc bằng
`exit 1`** (dòng cuối file) — đây là chủ ý của bản gốc để tránh chạy tiếp các
bước sau trong pipeline; bỏ qua mã lỗi này khi kiểm tra kết quả.

Trước khi chạy, nên sửa các biến ở đầu file cho phù hợp môi trường:

| Biến | Ý nghĩa |
| ---- | ------- |
| `USERNAME` | User Linux sở hữu thư mục cài đặt (mặc định `domjudge`) |
| `USER_PASSWORD` | Mật khẩu user đó |
| `MYSQL_PWD` | Mật khẩu root MySQL |
| `PHPMYADMIN_PWD` | Mật khẩu phpMyAdmin |
| `RELEASE` | Phiên bản DOMjudge tải về |

## Vì sao không dùng nữa?

| | `legacy-installer/install.sh` | Bản Docker ở thư mục gốc |
| --- | --- | --- |
| Môi trường | Ubuntu server trần | Windows / Linux / macOS có Docker |
| Cài đặt | `apt` + build source (~30–60 phút) | `setup.ps1` (~5–10 phút) |
| Gỡ / cài lại | Phải sửa tay từng gói | `docker compose down -v` rồi `up` |
| Tuỳ biến giao diện | Sửa trực tiếp trong `/home/domjudge` | Bind-mount `./custom-ui/` |
| Mang đi thi offline | Phải cài lại từ đầu | `docker save` → `docker load` |
| Nhiều phiên bản song song | Không | Mỗi stack một bộ container riêng |

→ Dùng bản Docker ở thư mục gốc repo; chỉ quay lại script này khi có yêu cầu
đặc biệt về cài trực tiếp lên máy chủ Linux.

> ⚠️ File này chứa mật khẩu mẫu công khai. **Đổi toàn bộ** trước khi dùng thật.
