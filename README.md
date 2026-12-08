# LCOJ — DOMjudge bằng Docker

Bộ cài **DOMjudge** chạy hoàn toàn bằng **Docker Compose**, tối ưu cho:

* 🖥️ **Windows + Docker Desktop (WSL2)** — cài đặt bằng một lệnh PowerShell.
* 🎨 **Tuỳ biến giao diện LCOJ** — sửa file trên Windows, container thấy ngay.
* 📦 **Mang đi thi offline** — đóng gói toàn bộ image, không cần Internet.

> Bản cài thủ công cũ (Ubuntu/Linux trần, không Docker) được giữ nguyên trong
> [`legacy-installer/`](legacy-installer/).

---

## Mục lục

1. [Yêu cầu](#1-yêu-cầu)
2. [Cài đặt nhanh](#2-cài-đặt-nhanh)
3. [Kiến trúc](#3-kiến-trúc)
4. [Cấu trúc thư mục](#4-cấu-trúc-thư-mục)
5. [Tuỳ biến giao diện LCOJ](#5-tuỳ-biến-giao-diện-lcoj)
6. [Lệnh thường dùng](#6-lệnh-thường-dùng)
7. [Đóng gói đi thi offline](#7-đóng-gói-đi-thi-offline)
8. [Xử lý sự cố](#8-xử-lý-sự-cố)
9. [Bảo mật & lưu ý khi thi](#9-bảo-mật--lưu-ý-khi-thi)

---

## 1. Yêu cầu

| Thứ cần | Ghi chú |
| ------- | ------- |
| Windows 10/11 64-bit | Bật **WSL2** (`wsl --install`) |
| [Docker Desktop](https://www.docker.com/products/docker-desktop/) | Kèm `docker compose` v2 (có sẵn) |
| RAM | Tối thiểu **8 GB**, khuyến nghị 16 GB |
| Dung lượng trống | ~**6 GB** cho image + dữ liệu |
| Internet | Chỉ cần ở lần cài đặt đầu tiên và khi đóng gói |

> Chạy trên Linux/macOS cũng được: chỉ cần thêm bind-mount
> `/sys/fs/cgroup:/sys/fs/cgroup` cho `judgehost` (đã ghi chú trong file compose).

---

## 2. Cài đặt nhanh

```powershell
git clone <repo-nay> lcoj-domjudge
cd lcoj-domjudge
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

Script `setup.ps1` tự động:

1. **Bật `mariadb` + `domserver`** ở chế độ "chưa gắn giao diện"
   (`docker-compose.init.yml`) — đợi database + web server sẵn sàng.
2. **`docker cp`** bộ giao diện gốc (`templates/`, `public/`) từ container ra
   **`./custom-ui/`** trên Windows.
3. **Bật đủ 3 service** bằng `docker-compose.yml` với bind-mount giao diện.
4. **In mật khẩu `admin`** từ `initial_admin_password.secret`.

Xong, mở <http://localhost:8080>, đăng nhập:

```
Tài khoản : admin
Mật khẩu  : (script in ra ở cuối, dạng "Mật khẩu : xxxxxxxx")
```

Các tuỳ chọn hữu ích:

| Lệnh | Ý nghĩa |
| ---- | ------- |
| `.\setup.ps1` | Cài lần đầu (an toàn, không ghi đè giao diện đã sửa) |
| `.\setup.ps1 -SkipExtract` | `custom-ui/` đã có sẵn (ví dụ clone từ Git) — chỉ bật hệ thống |
| `.\setup.ps1 -Force` | Chép lại giao diện gốc từ container (ghi đè) |
| `.\setup.ps1 -Fresh` | Xoá database + mật khẩu, cài lại từ đầu |
| `.\setup.ps1 -TimeoutMinutes 30` | Tăng thời gian chờ trên máy chậm |

---

## 3. Kiến trúc

```
┌─────────────────────────────────────────────────────────────┐
│  Docker Desktop (WSL2)                                      │
│                                                             │
│  ┌───────────────┐   ┌────────────────┐   ┌──────────────┐  │
│  │   mariadb     │◄──│   domserver    │◄──│  judgehost   │  │
│  │  mariadb:10.11│   │ domjudge/      │   │ domjudge/    │  │
│  │               │   │ domserver      │   │ judgehost    │  │
│  │ lcoj-mariadb- │   │  (nginx + php) │   │ (privileged) │  │
│  │ data          │   │       :8080 ───┼───┼──► localhost │  │
│  └───────────────┘   └────────┬───────┘   └──────────────┘  │
│                               │                             │
└───────────────────────────────┼─────────────────────────────┘
                                │  bind-mount
                    ┌───────────▼─────────────┐
                    │  ./custom-ui/           │
                    │   ├─ templates/ (*.twig)│  ← giao diện LCOJ
                    │   └─ public/  (css/js)  │
                    └─────────────────────────┘
```

| Service | Image | Vai trò | Cổng |
| ------- | ----- | ------- | ---- |
| `mariadb` | `mariadb:10.11` | Database `domjudge` | — |
| `domserver` | `domjudge/domserver:latest` | Web + API + logic | `8080 → 80` |
| `judgehost` | `domjudge/judgehost:latest` | Biên dịch & chấm bài | — |

**Biến môi trường quan trọng** (`docker-compose.yml`):

| Biến | Giá trị | Tác dụng |
| ---- | ------- | -------- |
| `CONTAINER_TIMEZONE` | `Asia/Ho_Chi_Minh` | Giờ Việt Nam |
| `APP_ENV` | `dev` | Không cache Twig/Symfony → sửa giao diện thấy ngay |
| `JUDGEDAEMON_PASSWORD` | `lcoj_judge_secret` | Khớp giữa domserver & judgehost |
| `MYSQL_*` | `domjudge` / `domjudge_pass` | Khớp với service `mariadb` |

**Volume** (dữ liệu không mất khi `down`):

| Volume | Chứa |
| ------ | ---- |
| `lcoj-mariadb-data` | Toàn bộ contest, bài nộp, user |
| `lcoj-domserver-etc` | Mật khẩu admin, API secret |
| `lcoj-domserver-var` | Cache/log của Symfony |

---

## 4. Cấu trúc thư mục

```
.
├── docker-compose.yml          # 3 service đầy đủ (dùng hằng ngày)
├── docker-compose.init.yml     # chỉ mariadb + domserver (bước 1 của setup)
├── setup.ps1                   # cài đặt / khôi phục giao diện trên Windows
├── export-offline.ps1          # đóng gói image đi thi offline
├── import-offline.ps1          # nạp image ở phòng thi
├── README-OFFLINE.md           # hướng dẫn chi tiết cho phòng thi
├── custom-ui/                  # ⭐ GIAO DIỆN LCOJ — commit thay đổi ở đây
│   ├── templates/              # → webapp/templates  (*.twig)
│   └── public/                 # → webapp/public     (css, js, ảnh)
│       └── css/custom/lcoj-theme.css   # skin LCOJ (không cần sửa .twig)
└── legacy-installer/           # bản cài tay cũ (Ubuntu, không Docker)
```

---

## 5. Tuỳ biến giao diện LCOJ

### 5.1. Cách nhanh nhất: sửa một file CSS

DOMjudge **tự động nạp** mọi file trong `public/css/custom/`. Vì vậy phần lớn
việc "đổi giao diện LCOJ" chỉ cần sửa:

```
custom-ui/public/css/custom/lcoj-theme.css
```

```css
:root {
    --lcoj-primary: #d6336c;   /* đổi màu chủ đạo */
}
```

Lưu rồi **F5** trang web — không cần build, không cần restart (nhờ `APP_ENV=dev`).

### 5.2. Cách sâu hơn: sửa template

Sau khi `setup.ps1` chạy, `custom-ui/templates/` chứa **toàn bộ** template gốc:

| Muốn đổi | File |
| -------- | ---- |
| Khung trang, `<head>`, menu | `templates/base.html.twig` |
| Trang đăng nhập | `templates/security/` |
| Scoreboard công khai | `templates/public/` |
| Trang đội thi | `templates/team/` |
| Trang ban giám khảo | `templates/jury/` |

Thêm logo vào thanh điều hướng — chèn vào `lcoj-theme.css`:

```css
.navbar-brand::before {
    content: "";
    display: inline-block;
    width: 32px; height: 32px;
    margin-right: .5rem;
    vertical-align: middle;
    background: url("/images/lcoj-logo.svg") no-repeat center / contain;
}
```

### 5.3. Quy tắc vàng

> ⚠️ **Không bao giờ để `custom-ui/templates` hoặc `custom-ui/public` rỗng
> rồi chạy `docker compose up`.** Bind-mount thư mục rỗng sẽ che mất giao diện
> trong image và trang web sẽ **trắng trơn**. Nếu lỡ xoá, chạy
> `.\setup.ps1 -Force` để chép lại bản gốc.

---

## 6. Lệnh thường dùng

```powershell
docker compose up -d                  # bật hệ thống
docker compose down                   # tắt (giữ dữ liệu)
docker compose ps                     # trạng thái container
docker compose logs -f domserver      # log web server
docker logs -f lcoj-judgehost         # log chấm bài
docker compose restart domserver      # restart web (sau khi đổi .env)

# Mật khẩu admin
docker exec lcoj-domserver cat /opt/domjudge/domserver/etc/initial_admin_password.secret

# Đặt lại mật khẩu admin
docker exec lcoj-domserver dj_console domjudge:reset-user-password admin MatKhauMoi123

# Backup database (ghi file .sql tren Windows)
docker exec lcoj-mariadb sh -c "mariadb-dump -uroot -proot_pass domjudge" > backup.sql

# Restore database: chuyen sang LF cho chuẩn, rồi đưa vào container
(Get-Content backup.sql -Raw) -replace "`r`n", "`n" | docker exec -i lcoj-mariadb sh -c "mariadb -uroot -proot_pass domjudge"
```

> Gợi ý: có thể dùng `dj_setup_database dump` / `load` có sẵn trong container
> (`docker exec lcoj-domserver dj_setup_database dump /tmp/x`), sau đó
> `docker cp` file ra ngoài — an toàn hơn khi dữ liệu lớn.

---

## 7. Đóng gói đi thi offline

Trên máy **có Internet**:

```powershell
powershell -ExecutionPolicy Bypass -File .\export-offline.ps1 -IncludeUi
```

→ tạo thư mục `lcoj-offline-package/` chứa:

```
lcoj-domjudge-offline.tar   # 3 image (~2 GB) — docker save
import-offline.ps1          # nạp image + chạy
docker-compose.yml
custom-ui/                  # giao diện LCOJ
README-OFFLINE.md           # hướng dẫn tại phòng thi
```

Chép cả thư mục sang USB. Tại phòng máy **không có mạng**:

```powershell
powershell -ExecutionPolicy Bypass -File .\import-offline.ps1
```

> `*.tar` đã bị `.gitignore` chặn nên không sợ push nhầm file nặng lên Git.
> Chi tiết & checklist trước giờ thi: xem [`README-OFFLINE.md`](README-OFFLINE.md).

---

## 8. Xử lý sự cố

| Hiện tượng | Nguyên nhân & cách xử lý |
| ---------- | ------------------------ |
| **Trang web trắng trơn** | `custom-ui/` rỗng khi `up`. Chạy `.\setup.ps1 -Force` để chép lại giao diện gốc. |
| **Không đăng nhập được `admin`** | Mật khẩu đã đổi ở lần chạy trước. Đọc lại: `docker exec lcoj-domserver cat /opt/domjudge/domserver/etc/initial_admin_password.secret`. Nếu vẫn sai: `docker exec lcoj-domserver dj_console domjudge:reset-user-password admin MatKhauMoi`. |
| **Judgehost không xanh trong Jury → Judgehosts** | Xem `docker logs lcoj-judgehost`. Nếu báo lỗi `cgroup`: cập nhật Docker Desktop mới nhất, bật WSL2 backend. |
| **Lỗi "port is already allocated"** | Cổng 8080 bị chiếm. Sửa `"8080:80"` → `"8090:80"` trong `docker-compose.yml`. |
| **Sửa giao diện mà không thấy đổi** | Kiểm tra `APP_ENV: dev` trong `docker-compose.yml`; xoá cache: `docker exec lcoj-domserver rm -rf webapp/var/cache/dev` rồi F5. |
| **Domserver khởi động mãi không xong** | Lần đầu cần vài phút để cài schema. Xem `docker compose logs -f domserver`. |
| **Mất hết dữ liệu sau `down -v`** | `-v` xoá volume. Chỉ dùng `docker compose down` (không `-v`). |

Kiểm tra nhanh toàn hệ thống:

```powershell
docker compose ps            # cả 3 phải "running"
docker exec lcoj-domserver sh -c 'curl -s -o /dev/null -w "%{http_code}" http://localhost/api'   # 200
docker logs lcoj-judgehost 2>&1 | Select-String "judgedaemon|registered"
```

---

## 9. Bảo mật & lưu ý khi thi

Repo này dùng **mật khẩu mặc định, công khai** trong `docker-compose.yml`:

```
domjudge / domjudge_pass / root_pass / lcoj_judge_secret
```

Điều đó **chấp nhận được** cho máy local / phòng thi offline (không lộ ra
Internet), nhưng **tuyệt đối không** dùng nguyên trạng để chạy trên VPS có IP
công khai. Trước khi triển khai thật, hãy:

1. Đổi `MYSQL_PASSWORD`, `MYSQL_ROOT_PASSWORD`, `JUDGEDAEMON_PASSWORD`
   (**phải đổi ở cả 3 service** cho khớp nhau).
2. Đổi `APP_ENV: dev` → `prod` (nhanh hơn, không lộ trang debug).
3. Không mở cổng `3306` của `mariadb` ra ngoài (repo cố ý không publish cổng này).
4. Đặt sau reverse proxy có HTTPS nếu cần truy cập từ xa.

Ghi nhớ:

* Ở phòng thi, **phải thử chấm một bài trước giờ thi** và **tắt mạng thử lại**
  để chắc mọi thứ chạy local.
* Backup database ngay trước khi bắt đầu.
* `docker compose down` (không `-v`) khi tắt máy — dữ liệu vẫn còn nguyên.

---

## Bản cài cũ

`legacy-installer/` chứa `install.sh` (cài DOMjudge thủ công lên Ubuntu server
trần: apt, MySQL, Apache, build từ source) — dùng khi **không** muốn Docker.
Xem [`legacy-installer/README.md`](legacy-installer/README.md).
