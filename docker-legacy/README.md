# docker-legacy — Cách cũ: DOMjudge trên Windows bằng Docker + WSL2

> **Đây không còn là đường cài đặt chính.**
> Từ phiên bản portable, giải pháp chính là máy ảo DOMjudge chạy bằng QEMU
> portable, không cần cài đặt gì. Xem `../README.md` và
> `../portable/teacher/HUONG_DAN_GIAO_VIEN.txt`.

## Vì sao chuyển sang hướng portable

| Docker + WSL2 | QEMU portable (hiện tại) |
| --- | --- |
| Phải cài Docker Desktop hoặc Docker Engine trong WSL2 | Chỉ giải nén, chạy `.bat` |
| Docker Desktop cần license cho tổ chức lớn / cơ quan nhà nước | Không có ràng buộc license |
| Phải `wsl --update` **trước** khi mất Internet | Không cần Internet ở bất kỳ bước nào |
| `docker` không có trên PATH của Windows | Không cần dòng lệnh |
| Cần bật virtualization + systemd trong WSL | Chạy được cả khi không có WHPX (TCG) |
| Judgehost cần `cgroup: host` + `privileged` — dễ lỗi | Cgroup v2 thật bên trong máy ảo |

## Nội dung thư mục này

| File | Mô tả |
| --- | --- |
| `docker-compose.yml` | MariaDB + domserver + judgehost |
| `docker-compose.init.yml` | Lần chạy đầu: `dj_setup_database install` |
| `setup.ps1` | Bootstrap 3 pha trên Windows |
| `export-offline.ps1` | Đóng gói image + volume thành `.tar` để mang đi offline |
| `import-offline.ps1` | Nạp lại gói offline trên máy đích |
| `README-OFFLINE.md` | Hướng dẫn quy trình offline đầy đủ |

## Giá trị cấu hình đáng tham khảo

Các giá trị này vẫn được dùng trong máy ảo hiện tại:

| Mục | Giá trị |
| --- | --- |
| Database | `domjudge` / user `domjudge` |
| Mật khẩu admin web | `lcoj2026` |
| Múi giờ | `Asia/Ho_Chi_Minh` |
| Cổng web trên máy thầy | `8080` → bên trong máy ảo là `80` |
| Giao diện | `../custom-ui/` |

## Nếu vẫn muốn dùng Docker

```powershell
# Cần Docker Desktop (hoặc Docker Engine trong WSL2) đã cài sẵn
powershell -ExecutionPolicy Bypass -File .\setup.ps1
docker compose up -d
```

Sau đó mở `http://localhost:8080`.

Lưu ý: `setup.ps1` chép `custom-ui/` từ container ra ngoài ở lần chạy đầu tiên,
nên `custom-ui/` phải chứa đầy đủ template trước khi `docker compose up`.
