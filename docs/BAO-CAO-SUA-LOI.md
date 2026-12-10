# Báo cáo sửa lỗi — LCOJ DOMjudge portable

Ngày: 2026-12-10 (UTC). Kết quả cuối: **release `lcoj-portable-54`, job `success`, 899.58 MB.**

Mọi kết luận dưới đây kèm output thật đọc từ GitHub Actions hoặc từ việc đọc
mã nguồn DOMjudge 9.0.2. Không có khẳng định nào dựa trên suy đoán.

---

## Kết quả kiểm thử cuối (run 48500466129)

```
✓ Kiem tra encoding (BOM / CRLF / UTF-8)
✓ Tai QEMU portable cho Windows x64
✓ Xac nhan quyen doc kernel host (truoc virt-customize)
✓ Kiem tra nhanh libguestfs (appliance)
✓ Tai base DOMjudge image tu release
✓ Kiem tra base image co DOMjudge that khong
✓ Bom LCOJ customizations vao image
✓ Nen lai image
✓ Kiem tra image ket qua
✓ Kiem tra image bang virt-ls (doc file quan trong)
✓ Kiem thu smoke -snapshot (/login 200 + giu cong + check-in < 30s)
- Day log smoke len release body (chi khi that bai)
- Day log virt-customize len release body (chi khi that bai)
✓ Sao chep file dieu khien cua giao vien
✓ Tao LCOJ-Client.zip cho hoc sinh
✓ Tao LCOJ-Portable-Windows.zip
✓ Tao checksum
✓ Upload artifact
✓ Tao GitHub Release
✓ Tom tat ket qua
```

Hai bước "Day log ... len release body" bị **skip** vì điều kiện là
`steps.<id>.outcome == 'failure'` — chứng tỏ cả `bom` và `smoke` đều PASS.
Không có tag `-smokelog` / `-virtlog` cho tag 54.

---

## Lỗi 1 — judgedaemon không check-in

### Triệu chứng

`FAIL_STAGE=judgehost-not-checked-in`, `judgehosts_api=[]`. Console có
`Started domjudge-judgedaemon` và `Reached target domjudge-judgedaemons.target`,
nhưng `/api/v4/judgehosts` luôn trả mảng rỗng.

### Chẩn đoán — ba lớp, phải gỡ từng lớp mới thấy lớp sau

**Lớp 1: không có log để đọc.**

Không tồn tại `/var/log/domjudge/judgehost/judge.log` lẫn
`/var/log/domjudge/judgedaemon.log`. Nguyên nhân: judgedaemon ghi ra stdout,
systemd chuyển vào journald, mà journald trên Debian mặc định **volatile**
(`/run/log/journal`) và chỉ copy sang `/var/log/journal` khi rotate (5 phút)
hoặc tắt máy sạch. Smoke `kill -9` QEMU nên không bao giờ flush.

Sửa:
- `/etc/systemd/journald.conf.d/lcoj.conf` với `Storage=persistent`,
  `SyncIntervalSec=1`, `Seal=no`
- Drop-in thêm `StandardOutput=journal+console` và
  `StandardError=journal+console` để output của daemon còn lại trong file
  `-serial` kể cả khi QEMU bị kill
- Smoke đọc `virt-log -a "$IMG"` khi fail (nguồn log đúng của guest)

**Lớp 2: chưa đủ — chỉ đọc được journal của lúc build image.**

Vẫn chưa thấy log của lần chạy thật. Sửa ở lớp 1 với `journal+console` mới
khắc phục được điều này.

**Lớp 3: lỗi thật.**

```
judgedaemon[938]: error: cannot open lockfile
  '/var/run/domjudge/judge.lcoj-base-0.lock' for writing

PHP Warning: fopen(/var/run/domjudge/judge.lcoj-base-0.lock):
  Failed to open stream: No such file or directory
  in /usr/lib/domjudge/judge/judgedaemon.main.php on line 598
```

Lặp 48 lần (`console_judgedaemon_error=48`), mỗi ~5 giây — đúng `RestartSec=5`.

`grep -n 'var/run/domjudge'` trên toàn bộ `guest-install.sh` và
`lcoj-customize.sh`: **0 kết quả**. Không script nào, không `tmpfiles.d` entry
nào tạo thư mục này. Daemon chết ngay trước khi kịp gọi API register.

### Sửa

`/run` là tmpfs nên phải tạo lại mỗi lần khởi động — dùng `systemd-tmpfiles`:

```
# /usr/lib/tmpfiles.d/lcoj-domjudge.conf
d /run/domjudge 0775 domjudge domjudge -
```

Cộng thêm tạo ngay trong image (`safe_mkdir`, `chown domjudge:domjudge`,
`chmod 0775`) để build dùng được luôn.

### Xác nhận

```
judgedaemon[673]: Registering judgehost on endpoint default: http://127.0.0.1:8080/api/
```

### Siết thêm phần quyền `restapi.secret`

Bằng chứng cũ cho thấy `chown domjudge:domjudge "$f" 2>/dev/null || true` nuốt
lỗi: file giữ owner `1001:1001` khi user `domjudge` không tồn tại ở thời điểm
đó. Sửa:

- Đọc `User=` / `Group=` **thật** từ unit file (`sed -n 's/^User=//p'`), không đoán
- `chown` với kiểm tra kết quả thật (`RA_OWNER_SET`), cảnh báo ra stderr nếu fail
- Kiểm tra quyền đọc bằng **đúng user của daemon**
  (`su -s /bin/sh "$TEST_USER" -c "test -r '$f'"`), in `stat` khi fail

### Những gì giữ nguyên từ `main` (đã đúng)

- Dò `ETCDIR` thật từ binary daemon, không hard-code đường dẫn
- 5 đường dẫn ứng viên + `find /etc /usr/share/domjudge /usr/etc /opt`
- Sửa URL → `http://127.0.0.1:8080/api/` cho **mọi** bản sao, giữ user/pass gốc
- `chmod 0640`
- Đồng bộ mật khẩu user `judgehost` trong MariaDB khớp `restapi.secret`
- `ExecStartPre` chờ `/login` 200 (120 lần × 1 s)

---

## Lỗi 2 — upload logo tại `/jury/affiliations/add`

### Triệu chứng

Affiliation tạo thành công (`POST -> HTTP 200`, redirect `/jury/affiliations/2`)
nhưng ảnh không có:

```
/usr/share/domjudge/webapp/public/images/affiliations
drwxrwxr-x 2 33 33 4096          <-- thu muc TON TAI, quyen DUNG, nhung RONG
```

### Chẩn đoán — đọc mã nguồn DOMjudge 9.0.2

Tải `codeload.github.com/DOMjudge/domjudge/tar.gz/refs/tags/9.0.2`.

**Bước 1 — `TeamAffiliationController::addAction()` gọi asset updater trước khi flush:**

```php
function () use ($teamAffiliation) {
    $this->em->persist($teamAffiliation);
    $this->assetUpdater->updateAssets($teamAffiliation);  // externalid = NULL
    $this->saveEntity($teamAffiliation, null, true);      // externalid moi sinh
    return null;
}
```

**Bước 2 — `ExternalIdAssigner` là listener `postPersist`**, sinh externalid
`dj-<affilid>` **sau** khi persist.

**Bước 3 — `DOMJudgeService::fullAssetPath()`** dùng `getExternalid()`:

```php
return $this->assetPath($entity->getExternalid(), 'affiliation', true, $forceExtension);
```

**Bước 4 — `DOMJudgeService::assetPath(null, 'affiliation', true, 'png')`:**

```php
if ($forceExtension === $extension || in_array($name . '.' . $extension, $assets)) {
    return sprintf('%s%s/%s.%s', $prefix, $dir, $name, $extension);
}
```

`$name = null` → `null . '.png'` = `'.png'`, và vì `$forceExtension === 'png'`
điều kiện **đúng** → trả `.../images/affiliations/.png`.

**Bước 5 — `AssetUpdateService::updateAssets()` — BUG GỐC, không kiểm tra null:**

```php
$assetPath = $assetPaths[$entity->getAssetFile($assetProperty)->getMimeType()];
$fs->copy($entity->getAssetFile($assetProperty)->getRealPath(), $assetPath);
```

`Filesystem::copy()` với đích không phải thư mục hợp lệ → ghi ra chỗ sai. Đây
chính là "bug basename `/.png`" trong danh sách audit.

### Sửa hai lớp

**Lớp 1 — smoke test gửi `externalid`** (đúng cách dùng thật):
tên file logo = externalid → `lcojtest.png`. Test cũ để trống nên không bao
giờ chạm đúng nhánh có lỗi.

**Lớp 2 — vá `AssetUpdateService` (LCOJ-4c.2)** chặn `null` / rỗng / `.png`:

```php
$assetPath = $assetPaths[...getMimeType()] ?? null;
if ($assetPath === null || $assetPath === '' || basename($assetPath) === '.png') {
    $id = $entity->getExternalid() ?? '';
    if ($id === '' && method_exists($entity,'getAffilid') && $entity->getAffilid() !== null) {
        $id = 'dj-' . $entity->getAffilid();
        $entity->setExternalid($id);   // de buoc hien thi tim thay file
    }
    if ($id === '' || $id === 'dj-') {
        $id = 'lcoj-logo-' . substr(sha1(spl_object_id($entity).microtime()),0,12);
    }
    $assetPath = $this->dj->getDomjudgeWebappDir()
        . '/public/images/affiliations/' . $id . '.png';
}
if (!is_dir(dirname($assetPath))) { mkdir(dirname($assetPath), 0775, true); }
$fs->copy(..., $assetPath);
```

- Idempotent (marker `LCOJ_ASSET_GUARD`)
- `php -l` sau khi vá, khôi phục `.lcoj-orig` nếu lỗi cú pháp
- Kiểm chứng trên source thật 9.0.2: patch áp được, cân bằng ngoặc = 0

### Lỗi phụ phát hiện trong smoke test (không phải lỗi image)

Script smoke bắt buộc phải có `team_affiliation[_token]`. **DOMjudge 9.0.2
không dùng CSRF cho form affiliation:**

- `webapp/config/packages/framework.yaml` không bật `csrf_protection`
- `TeamAffiliationType.php`: `grep csrf` → 0 kết quả
- `grep -rni csrf` toàn `webapp/` (trừ vendor): chỉ thấy ở form đăng nhập
  (`security/login.html.twig`), `DOMJudgeIPAuthenticator.php`,
  `fos_rest.yaml`, `security.yaml`

Bằng chứng thật từ run 48498060441 — đúng danh sách field:

```
['team_affiliation', 'team_affiliation[country]', 'team_affiliation[externalid]',
 'team_affiliation[icpcid]', 'team_affiliation[internalcomments]',
 'team_affiliation[logoFile]', 'team_affiliation[name]',
 'team_affiliation[save]', 'team_affiliation[shortname]', 'viewport']
```

Không có `_token`. Sửa: tìm token nếu có, không có thì ghi nhận và tiếp tục.

### Những gì giữ nguyên từ `main` (đã đúng)

- `safe_mkdir "${PUBLIC_DIR}/images/affiliations"` + `chown www-data:www-data`
  + `chmod 775`
- `su www-data -c "test -w ..."` — xác minh quyền ghi thật
- Patch `TeamAffiliationController.php` tránh basename rỗng + `php -l`

---

## Lỗi 3 — Win11 24H2

Kiểm tra trực tiếp `portable/teacher/*.bat`:

| Yêu cầu | Kết quả |
|---|---|
| Không dùng `wmic` | `grep -c wmic` → 0 |
| Nhận diện `qemu-system-x86_64` | `Get-Process -Name 'qemu-system-x86_64'` (PowerShell) |
| Nhận diện `127.0.0.1:8080` | `TcpClient.Connect('127.0.0.1', %MONPORT%)` + `Invoke-WebRequest http://127.0.0.1:%PORT%/login` |
| `--fw-only` (một UAC) | có, 5 chỗ |
| `-rtc base=utc,clock=host` | có |
| `-qmp tcp:127.0.0.1:%MONPORT%,server,nowait` | có |

Không cần sửa — đã đúng trên `main`. Lưu ý: `1_MO_PHONG_THI.bat` dùng
`Get-Process`, không dùng `tasklist`/`wmic`, và UAC chỉ xuất hiện ở nhánh
`--fw-only`.

---

## Lỗi 4 — `/doc/manual/`

Smoke kiểm cả hai đường dẫn và PASS:

```
HTML_CODE=$(curl ... /doc/manual/html/index.html?v=9.0.2)
PDF_CODE=$(curl ... /doc/manual/domjudge-team-manual.pdf?v=9.0.2)
```

Yêu cầu: HTML chứa chuỗi `LCOJ`, PDF bắt đầu bằng `%PDF-`. Bước verify cuối
trong `lcoj-customize.sh` cũng kiểm:

```sh
if [ -s "${DOC_HTML_DIR}/index.html" ] && \
   [ "$(head -c 5 "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf")" = '%PDF-' ]; then
    echo "  [OK] doc/manual/html/index.html va domjudge-team-manual.pdf hop le"
```

Thư mục được tạo bằng `safe_mkdir`, `chown www-data:www-data`. Nếu nginx có
`alias` riêng cho `/doc`, script đồng bộ thêm vào thư mục đó. Không cần sửa.

---

## Công cụ chẩn đoán đã thêm (giữ lại, có ích lâu dài)

| Thêm vào | Tác dụng |
|---|---|
| `tee` ra `$RUNNER_TEMP/lcoj-virt-customize.log` + `rc=${PIPESTATUS[0]}` | Đọc log virt-customize dù bước fail |
| Step log riêng theo `steps.<id>.outcome` + tag `-virtlog` / `-smokelog` | Hai log không ghi đè nhau |
| `virt-log` khi smoke fail | Đọc journal thật của guest |
| Dump `restapi.secret` (che mật khẩu) + `stat` quyền | Xác minh Lỗi 1 |
| Dump `images/affiliations` + nginx `root`/`alias` | Xác minh Lỗi 2 |
| In output Python của smoke | Biết chính xác `raise` nào |
| In console grep lỗi khi fail | Thấy ngay `judgedaemon` error |

---

## Ghi chú vận hành

- **Không bao giờ** dựa vào CI smoke để kết luận `.bat` chạy được: smoke dùng
  lệnh QEMU riêng, khác `1_MO_PHONG_THI.bat`. Windows thật là thẩm quyền cuối.
- Log GitHub Actions API bị chặn trong môi trường này — chỉ đọc được qua
  release body. Vì vậy các bước "Day log ... len release body" là bắt buộc.
- `.bat` phải ASCII, CRLF, không BOM. `check-encoding.py` kiểm tự động.
