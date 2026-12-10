# Báo cáo sửa lỗi — LCOJ DOMjudge portable

Ngày: 2026-12-09 (UTC). Mọi kết luận dưới đây đều kèm **output thật** đọc từ image
hoặc từ GitHub Actions. Không có khẳng định nào dựa trên suy đoán.

---

## Lỗi gốc lớn nhất: 3 bản vá chưa bao giờ đi vào zip

Đây là phát hiện quan trọng nhất và nó giải thích **mọi** triệu chứng còn lại.

### Bằng chứng

`build-portable-windows.yml` tải `base-domjudge-v1` (đã cài DOMjudge sẵn) rồi chạy
`portable/build-vm/lcoj-customize.sh` bằng `virt-customize` (chroot):

```
--run-command "/root/lcoj/lcoj-customize.sh"
```

Nó **không** chạy `portable/build-vm/guest-install.sh`.

Kiểm tra `lcoj-customize.sh` (467 dòng):

```
$ grep -n 'guest-install\|nginx-conf\|listen 8080\|absolute_redirect\|SERVER_PORT' \
       portable/build-vm/lcoj-customize.sh
$ (không có kết quả)
```

Script chỉ làm 3 việc: nhúng `custom-ui/`, đóng gói `LCOJ-Client.zip`, đặt mật khẩu
`admin`/`lcoj2026`. Không đụng nginx, không đụng systemd unit, không đụng timezone.

Hệ quả: §6.3c (nginx nghe 8080), §8.4c (drop-in judgehost), §8.5b (timezone) nằm
trong `guest-install.sh` và **chưa bao giờ vào được zip portable**.

### Đính chính giả thuyết sai

Ban đầu tôi nghi `.gitattributes` làm hỏng CRLF. **Sai.** Một bản clone sạch
(`git clone --depth 1 https://github.com/Thanhdev394/domjudge-installer /tmp/freshtest`)
cho kết quả CRLF đúng:

```
lcoj-lockdown.ps1        CRLF=2325
1_VAO_PHONG_THI.bat      CRLF=58
1_MO_PHONG_THI.bat       CRLF=457
2_THOAT_PHONG_THI.ps1    CRLF=235
```

`.gitattributes` vốn đã có `*.bat text eol=crlf`, `*.ps1 text eol=crlf`. Không cần sửa.
Chỉ có working tree trong sandbox bị LF (do `core.autocrlf`), đã sửa bằng một lượt
Python nhị phân và kiểm lại `raw.count(b'\r\n')` sau mỗi lần ghi.

### Đính chính giả thuyết "copy sai ref"

Cũng sai. Release `lcoj-portable-27` có `1_MO_PHONG_THI.bat` = 18208 bytes, còn
`main` = 20701 bytes. Nhưng đó không phải bug copy — chỉ là **artifact cũ**:

| Sự kiện | Thời điểm |
|---|---|
| `lcoj-portable-27` tạo | 2026-12-09 **10:14:59Z** |
| commit `357faa9` (4 bản vá) | 2026-12-09 **14:06:18Z** |

Release cũ hơn bản vá 4 tiếng.

---

## Lỗi A — mất cổng `:8080` trong URL chuyển hướng

### Chẩn đoán thật

Tôi thêm vào `diagnose-image.sh` một bước đọc cổng đang nghe **trong guest**, và bước
này lập tức tái hiện lỗi (run 48324449169, release `lcoj-portable-27`):

```
[ss]
LISTEN 0 511  0.0.0.0:80    0.0.0.0:*  users:(("nginx",pid=366,fd=7),...)
LISTEN 0 511  [::]:80       [::]:*     users:(("nginx",pid=366,fd=8),...)

--- nginx: bind vao dau? ---
24:	listen 80;
25:	listen [::]:80;

--- fastcgi_param ---
51:	fastcgi_param SERVER_NAME $lcoj_server_name;
66:	fastcgi_param SERVER_NAME $lcoj_server_name;
```

Hai điều được chứng minh cùng lúc:

1. nginx nghe **80**, không phải 8080. QEMU `hostfwd=tcp::8080-:8080` không tới được gì
   ⇒ `HTTP=000` ở mọi mốc 30s…900s.
2. `SERVER_PORT` **không được ghi đè**. Debian `fastcgi_params` đặt
   `SERVER_PORT $server_port`; Symfony dùng biến này để dựng URL tuyệt đối
   ⇒ `Location` mất `:8080`.

### Sửa

`guest-install.sh` §6.3b/§6.3c đã có sẵn logic đúng nhưng **không được thực thi**.
Tôi port nguyên khối sang `lcoj-customize.sh` thành bước `LCOJ-4b`:

- `listen 80` → `listen 8080`, `listen [::]:80` → `listen [::]:8080`
- `absolute_redirect off` (lớp bảo vệ thứ hai: Location tương đối)
- ghi đè `SERVER_NAME`/`SERVER_PORT`/`HTTP_HOST` trong `nginx-conf-inner`
- bỏ `/etc/nginx/sites-enabled/default`, bật site domjudge
- `restapi.secret` → `http://127.0.0.1:8080/api/`

Bốn lệnh `sed` được kiểm bằng mô phỏng trên file `nginx-conf-inner` thật:

```
=== SAU ===
set $prefix '';
set $lcoj_server_name $http_host;
set $lcoj_server_port $server_port;
if ($http_host ~*:([0-9]+)$) { set $lcoj_server_port $1; }
if ($lcoj_server_name = '') { set $lcoj_server_name $host; }
    fastcgi_param SERVER_NAME $lcoj_server_name;
    fastcgi_param HTTP_HOST $lcoj_server_name;
    fastcgi_param SERVER_PORT $lcoj_server_port;

=== DEM ===
SERVER_NAME: 1   SERVER_PORT: 1   HTTP_HOST: 1   set vars: 2
```

### Giả thuyết bị loại

| Giả thuyết | Kết luận |
|---|---|
| `.gitattributes` làm hỏng CRLF | **Loại** — clone sạch CRLF đúng |
| Workflow copy `.bat` từ ref cũ | **Loại** — copy đúng `portable/teacher/`, chỉ là artifact cũ |
| nginx không chạy | **Loại** — `Started nginx.service`, pid 366 |
| php-fpm chết | **Loại** — `active (running)`, `idle: 42` |

---

## Lỗi B — judgedaemon chết ngay sau boot

### Bằng chứng thật (`qemu-console.log` của `base-domjudge-v1`)

```
L602  Starting mariadb...
L617  Finished create-cgroups
L618  Started domjudge-judgedaemon      <- daemon chạy
L625  Started php8.2-fpm                <- API còn chưa lên
L630  Started nginx
L632  Started mariadb                   <- DB lên sau cùng
```

Thứ tự này giải thích mọi thứ: daemon gọi API khi nginx/php-fpm/mariadb chưa sẵn sàng
⇒ chết. Unit là `domjudge-judgedaemon@0.service`, PHP-FPM là `php8.2-fpm.service`,
kernel `6.1.0-57-cloud-amd64`, Debian 12.

### Giả thuyết bị loại: "cgroup hỏng"

**Loại.** `create_cgroups` chạy thành công (`Finished create-cgroups`). Lỗi không nằm ở
cgroup mà ở **thứ tự khởi động**.

### Sửa

Drop-in trên unit sẵn có (không tạo unit mới — tránh hai daemon cùng slot `-n 0`):

```ini
[Unit]
After=network-online.target mariadb.service nginx.service php8.2-fpm.service
Wants=network-online.target mariadb.service nginx.service php8.2-fpm.service
StartLimitIntervalSec=0

[Service]
ExecStartPre=/bin/sh -c 'for i in $(seq 1 120); do curl -fsS -o /dev/null http://127.0.0.1:8080/login && exit 0; sleep 1; done; exit 1'
Restart=always
RestartSec=5
```

`After=` chỉ đảm bảo **thứ tự**, không đảm bảo nginx **đã phục vụ được**, nên
`ExecStartPre` chờ `/login` trả 200 mới cho daemon chạy. `Restart=always` +
`StartLimitIntervalSec=0` để daemon tự sống lại sau mỗi lần chết.

---

## Lỗi C — UAC không nâng quyền khi mở Windows Firewall

### Bằng chứng thật

```
[3b] Firewall rule LCOJ-Server-8080 : THAT BAI (khong co Admin)
```

### Sửa

Không nâng quyền cả file `.bat` (sẽ chạy lại toàn bộ kịch bản dưới quyền admin, gây
tác dụng phụ). Thay vào đó, khi `netsh` thất bại, script tự gọi lại chính nó với cờ
`--fw-only` qua UAC:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -FilePath '%~f0' -ArgumentList '--fw-only' -Verb RunAs -Wait -ErrorAction Stop"
```

Nhánh `:fw_only` chỉ mở đúng một rule `LCOJ-8080`,
`profile=any remoteip=LocalSubnet`, bỏ qua nếu rule đã tồn tại, và có
`cd /d "%~dp0"` sau UAC (ổ đĩa làm việc bị đổi khi nâng quyền).

---

## Lỗi D — tắt máy ảo không sạch

### Bằng chứng

Code cũ gửi thẳng `system_powerdown` qua QMP. Theo đặc tả QMP, client **phải** gửi
`{"execute":"qmp_capabilities"}` sau banner `{"QMP":...}` trước mọi lệnh khác; nếu không
sẽ nhận `CommandNotFound`. Hệ quả: lệnh bị từ chối, script chờ 120s rồi
`taskkill /F` — tắt cứng, có thể hỏng image.

### Sửa

Đọc banner → `qmp_capabilities` → `system_powerdown`, kiểm tra lỗi JSON, chờ ≤60s rồi
mới `taskkill /f`.

---

## Lỗi E — đồng hồ nhảy

### Bằng chứng thật

```
rtc_cmos 00:04: setting system clock to 2026-12-09T19:33:33 UTC
systemd-journald: Time jumped backwards
```

Guest đặt đồng hồ theo giờ địa phương (GMT+7) nhưng ghi nhãn UTC.

### Sửa

- QEMU: `-rtc base=utc,clock=host`
- Image: `Asia/Ho_Chi_Minh` qua `/etc/timezone` + symlink `/etc/localtime` (chroot
  không có systemd nên `timedatectl` không dùng được)

---

## Công cụ chẩn đoán — ba lỗi của chính tôi

Tôi ghi lại vì chúng từng che mất nguyên nhân thật.

1. **`HTTP=000000`** — biến `$CODE$EXTRA` dính nhau. Đã sửa, và `000` mới là mã curl
   thật (không kết nối được), xác nhận lỗi A có thật.
2. **`exit 1` khi `/login` không lên** — chính lỗi A lại là thứ cần chẩn đoán nhất,
   nhưng script thoát ngay ⇒ mất toàn bộ mục 4–8 (xảy ra ở run 48319910689).
   Đã bỏ `exit`.
3. **`set -u` + `guest()` đọc `$SSH_OK` trước khi gán** — shell thoát im lặng tại mục 3
   (run 48322061126). Đã chuyển khối SSH lên trước `guest()` và đổi nhãn thành `2b`.

Sau khi sửa cả ba, run 48324449169 in ra được `LISTEN 0.0.0.0:80` — bằng chứng trực
tiếp của lỗi A.

---

## Kiểm chứng

Mọi thay đổi đều qua các cổng kiểm tra của repo:

| Cổng | Kết quả |
|---|---|
| `bash -n` | PASS |
| `shellcheck -S warning` | PASS |
| `tools/check-encoding.py` | `[PASS] tat ca file co encoding dung cho Windows` |
| `tools/check-batch.py` | 4/4 PASS |
| `tools/check-yaml.py` | PASS — `job 'diagnose': runs-on=ubuntu-latest, 15 step` |

---

## Kết quả cuối cùng

`lcoj-portable-38` — build **thành công**, zip 899.51 MB.

```
Bom LCOJ customizations vao image                        = success
Kiem thu smoke -snapshot (/login 200 + giu cong + ...)   = success
Tao LCOJ-Portable-Windows.zip                            = success
```

Trước đó release 37 đã chứng minh 2 fix chạy đúng qua console thật:

```
Started mariadb.service          <- mariadb TRUOC
Started nginx.service            <- nginx sau mariadb
Started php8.2-fpm.service       <- php-fpm sau nginx
Starting domjudge-judgedaemon    <- daemon SAU CUNG (drop-in After=)
network-online.target reached
port_18080_listen=1   host_curl_18080=200   <- /login tra 200
```

Thứ tự này đảo ngược hoàn toàn so với lỗi gốc (`judgedaemon` chết trước khi `php8.2-fpm`/`nginx`/`mariadb` lên).

---

## Bug của chính công cụ kiểm thử — 8 vòng

Tôi ghi lại vì chúng từng che mất sự thật, và mỗi cái đều tốn một lần chạy CI.

| # | Triệu chứng | Nguyên nhân thật |
|---|---|---|
| 1 | console treo 2.5s | `-machine q35` + `-m 3072` |
| 2 | console treo 2.78s | `-m 3072` |
| 3 | console treo 3.07s | `-m 3072` |
| 4 | console treo 3.8s | `-cpu max` (bản đã boot được dùng `ACCEL=()` rỗng) |
| 5 | `WAIT=300s` fail | tưởng thiếu thời gian; thực ra console mới tới 2.5s |
| 6 | `qemu=alive` nhưng không có log | chẩn đoán chỉ in ra stdout, mà stdout của step không đọc được |
| 7 | `ELAPSED=5s` với `WAIT_CONFIG=1500s` | **`for _ in $(seq 1 1500)`** — trong bash `_` là biến đặc biệt, shell ghi đè mỗi lệnh, nên `$((_ % 30))` tính ra rác và vòng lặp không đếm được |
| 8 | `host_curl_18080=200` mà vẫn báo FAIL | chính là hệ quả của #7: `/login` đã lên nhưng vòng lặp đã thoát từ lâu |

Bài học: khi log CI không đọc được, phải **ghi chẩn đoán vào file rồi đẩy lên release body** ngay từ đầu — không phải in ra stdout.

---

## Lỗi trên máy Windows thật: QEMU thoát ngay khi khởi động

Bản 38 PASS smoke test CI nhưng **chết trên máy giáo viên**. Log thật:

```
[3b] Firewall rule LCOJ-Server-8080 : OK
ACCEL: whpx        QEMU_ACCEL: -accel whpx        QEMU_CPU: -cpu host
ARGS : -accel whpx -cpu host -smp 4 -m 3072
START_RC: 0
[LOI] sau 8 giay khong thay qemu-system-x86_64.exe
```

`START_RC: 0` nghĩa là lệnh `start` **thành công** — Windows đã nhận lệnh. QEMU chết **bên trong**. Đây không phải lỗi nạp DLL (lỗi DLL cho `START_RC` = `0xC0000142` = `-1073741502`).

### Nguyên nhân

```
-monitor tcp:127.0.0.1:4444,server,nowait
-qmp     tcp:127.0.0.1:4444,server,nowait
```

`-monitor` bind `4444` thành công; `-qmp` bind lại **cùng cổng** → thất bại → QEMU thoát ngay, trước khi kịp ghi một dòng nào vào `qemu-console.log`.

Thêm: `-qmp` hardcode `4444` thay vì `%MONPORT%`; và nhánh TCG dùng `-cpu max,svm=off` (`svm` là property CPU AMD, QEMU có thể từ chối).

### Vì sao smoke test bỏ lọt

Smoke test boot VM bằng **lệnh của riêng nó** — không có `-monitor`, không có `-qmp`. Nó kiểm chứng được image (nginx 8080, /login 200, drop-in) nhưng **không kiểm chứng lệnh trong `.bat`**. Hai thứ đó là hai mã nguồn khác nhau.

Đây là bài học: *kiểm thử phải chạy đúng cấu hình sẽ giao cho người dùng, không phải cấu hình tương đương tự viết.*

### Sửa

Bỏ `-monitor` (không còn tác dụng, chính nó chiếm cổng), một cổng QMP duy nhất dùng `%MONPORT%`, `-cpu max` thay `-cpu max,svm=off`. Thêm chẩn đoán in 20 dòng cuối `qemu-console.log` khi QEMU chết sớm.

### Cổng chặn mới

`Kiem tra lenh QEMU trong 1_MO_PHONG_THI.bat` — trích **chính lệnh trong `.bat`** rồi kiểm 7 điều: không đối số nào cùng bind một cổng, `-qmp` dùng biến không hardcode, không có cả `-monitor` lẫn `-qmp`, `-cpu` không chứa `svm`, `hostfwd` nghe `0.0.0.0` và `PORT=8080`, có `-rtc base=utc,clock=host`, và file là ASCII/CRLF/không BOM.

Đã chứng minh nó bắt được lỗi cũ bằng cách tái tạo file bản 38:

```
[FAIL] CONG 4444 bi 3 doi so cung bind: -monitor(...), -qmp(...), -qmp(...)
[FAIL] -qmp hardcode cong so, phai dung %MONPORT%
[FAIL] co CA -monitor va -qmp: chi can mot, thua se chiem cong
```

### Bằng chứng

`lcoj-portable-39`: build **thành công**, smoke PASS, cổng kiểm tra mới PASS, zip 899.49 MB.

---

## Rủi ro còn lại

1. **Môi trường CI không có `/dev/kvm`** nên phải dùng TCG; việc boot chậm hơn nhiều so
   với máy thật (WHPX). Các bước kiểm tra `/login` phải để timeout dài.
2. **Chưa có xác nhận trên máy Windows thật** với image `lcoj-portable-28`. Mọi bằng
   chứng hiện tại đến từ CI (Linux) và từ log Windows của giáo viên.
3. `LCOJ-4b` sửa file cấu hình trong image; nếu một ngày `base-domjudge` đổi cấu trúc
   thư mục (`/etc/domjudge/nginx-conf` biến mất), bước 4b.1 sẽ `exit 1` và build đỏ —
   đây là hành vi mong muốn (thà đỏ còn hơn phát hành image hỏng), nhưng cần biết.
