# LCOJ — Hướng dẫn mang DOMjudge đi thi offline (không cần Internet)

Gói này được tạo bởi `export-offline.ps1`. Nó chứa **toàn bộ image Docker**
cần thiết, nên máy thi **không cần mạng** vẫn chạy được.

---

## 1. Máy chuẩn bị (có Internet)

```powershell
powershell -ExecutionPolicy Bypass -File .\export-offline.ps1 -IncludeUi
```

Kết quả trong `lcoj-offline-package/`:

| File | Nội dung |
| ---- | -------- |
| `lcoj-domjudge-offline.tar` | 3 image: `mariadb:10.11`, `domjudge/domserver:latest`, `domjudge/judgehost:latest` |
| `docker-compose.yml` | cấu hình 3 service |
| `docker-compose.init.yml` | cấu hình để khôi phục giao diện gốc (dự phòng) |
| `setup.ps1` | script cài đặt ban đầu |
| `import-offline.ps1` | script nạp image + chạy tại phòng thi |
| `custom-ui/` | giao diện LCOJ (nếu dùng `-IncludeUi`) |
| `README-OFFLINE.md` | file này |

Dung lượng khoảng **1.5 – 2.5 GB`. Chép cả thư mục sang USB.

> Muốn nhỏ hơn: thêm `-Compress` để ra `.tar.gz` (giảm còn khoảng một nửa,
> nhưng máy thi phải giải nén — script import tự xử lý, chỉ tốn thêm thời gian).

---

## 2. Máy thi (KHÔNG có Internet)

### 2.1. Cài Docker Desktop

Cài `Docker Desktop` từ USB (file cài đặt `.exe`) và **bật "Use the WSL 2 based
engine"**. Khởi động lại máy, mở Docker Desktop, chờ đến khi báo *Engine running*.

### 2.2. Nạp image và chạy

Mở **PowerShell** ngay tại thư mục gói và chạy:

```powershell
powershell -ExecutionPolicy Bypass -File .\import-offline.ps1
```

Script sẽ: `docker load` → kiểm tra giao diện → `docker compose up -d` → in ra
mật khẩu admin.

### 2.3. Nếu muốn làm thủ công

```powershell
docker load -i .\lcoj-domjudge-offline.tar
docker images                                  # phải thấy 3 image
docker compose up -d
docker exec lcoj-domserver cat /opt/domjudge/domserver/etc/initial_admin_password.secret
```

Mở trình duyệt: <http://localhost:8080> — đăng nhập `admin` + mật khẩu vừa in.

---

## 3. Kiểm tra trước khi cho thí sinh thi

1. **Đăng nhập được** bằng `admin` tại `http://localhost:8080`.
2. Vào **Jury → Judgehosts**: `judgedaemon-0` phải hiện màu xanh.
   Nếu không:
   ```powershell
   docker logs lcoj-judgehost        # xem lỗi, thường là cgroup
   ```
3. **Nộp thử** một bài ở trang của team và thấy kết quả trong vòng ~30 giây.
4. **Tắt mạng máy thi** rồi thử nộp lại — phải vẫn chấm được (mọi thứ chạy local).
5. Tắt/mở lại máy, chạy `docker compose up -d` — dữ liệu và mật khẩu phải còn.

---

## 4. Những điểm cần biết khi thi

| Vấn đề | Cách xử lý |
| ------ | ---------- |
| Mật khẩu admin | Lưu trong volume `lcoj-domserver-etc`, không đổi giữa các lần `up/down`. Xem lại: `docker exec lcoj-domserver cat /opt/domjudge/domserver/etc/initial_admin_password.secret` |
| Quên mật khẩu admin | `docker exec lcoj-domserver dj_console domjudge:reset-user-password admin <mat-khau-moi>` |
| Dữ liệu contest | Nằm trong volume `lcoj-mariadb-data` — **đừng** chạy `docker compose down -v` |
| Backup trước khi thi | `docker exec lcoj-mariadb sh -c "mariadb-dump -uroot -proot_pass domjudge" > backup.sql` |
| Đổi giao diện tại chỗ | Sửa `custom-ui/templates/*.twig` hoặc `custom-ui/public/css/custom/*.css` rồi **F5** (compose đang để `APP_ENV=dev`, không cache) |
| Muốn nhanh hơn khi thi | Đổi `APP_ENV: dev` → `APP_ENV: prod` trong `docker-compose.yml` rồi `docker compose up -d` |
| Cổng 8080 bị chiếm | Sửa `"8080:80"` trong `docker-compose.yml` thành ví dụ `"80:80"` |
| Chạy nhiều judgehost | Thêm service mới, đổi `DAEMON_ID: 1`, `hostname: judgedaemon-1` |

---

## 5. Tắt máy an toàn

```powershell
docker compose down          # tắt container, GIỮ dữ liệu
```

Không dùng `docker compose down -v` (xoá volume = mất database).
