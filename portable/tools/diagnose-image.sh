#!/usr/bin/env bash
# =============================================================================
#  LCOJ - CHAN DOAN IMAGE (chay trong CI, co QEMU that)
# =============================================================================
#
#  Muc dich: tra loi "loi A / B / C nam o dau" bang BANG CHUNG THAT, khong
#  phai bang phong doan. Script nay boot chinh file .qcow2 sap phat hanh
#  (hoac da phat hanh), roi chay mot loat lenh CHI DOC ben trong may ao va
#  in tat ca ra stdout. Khong sua gi.
#
#  VI SAO PHAI CHAY TRONG CI MA KHONG PHAI TREN MAY THAT:
#    GitHub Actions (ubuntu-latest) co qemu-system-x86_64 qua apt. Ta boot
#    QEMU voi -nic user,hostfwd -> SSH vao guest -> chay lenh -> thu log.
#    Tren may giao vien thi khong the SSH vao (khong co key, khong co port).
#
#  CACH DUNG:
#    bash portable/tools/diagnose-image.sh <duong-dan.qcow2> [thoi-gian-cho-giay]
#
#  KET QUA: in ra stdout + ghi /tmp/lcoj-diagnose/*.log de upload artifact.
#
#  NGUYEN TAC: MOI buoc deu boc `|| true` va in ro "KHONG LAY DUOC". Mot
#  buoc chan doan that bai khong duoc lam mat cac buoc con lai - muc dich la
#  thu thap TOI DA bang chung trong MOT lan chay.
# =============================================================================
set -uo pipefail

IMAGE="${1:-}"
WAIT_MAX="${2:-900}"

if [ -z "$IMAGE" ] || [ ! -f "$IMAGE" ]; then
    echo "CACH DUNG: $0 <image.qcow2> [giay-cho-toi-da]" >&2
    exit 2
fi

OUTDIR=/tmp/lcoj-diagnose
rm -rf "$OUTDIR"
mkdir -p "$OUTDIR"

SSH_PORT=2222
HTTP_PORT=18080
QMP_PORT=14444
VM_PID=""
RUN_DIR="$OUTDIR/run"
mkdir -p "$RUN_DIR"

# Key tam - chi ton tai trong CI, khong bao gio vao image phat hanh.
# (Ta bay key vao guest bang virt-customize o duong khac; xem
#  install-daemon-key.sh. O day gia dinh key DA co trong image neu
#  bien LCOJ_DIAG_KEY duoc dat.)
KEY_FILE="${LCOJ_DIAG_KEY:-$OUTDIR/id_diag}"

log() { printf '\n===== %s =====\n' "$*"; }
note() { printf '>>> %s\n' "$*"; }

cleanup() {
    if [ -n "$VM_PID" ] && kill -0 "$VM_PID" 2>/dev/null; then
        note "Dung QEMU (PID $VM_PID)"
        kill "$VM_PID" 2>/dev/null || true
        sleep 2
        kill -9 "$VM_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# -----------------------------------------------------------------------------
# 1. BOOT
# -----------------------------------------------------------------------------
# -snapshot: moi thay doi ghi vao overlay TAM, file .qcow2 goc KHONG bi sua.
#           Bat buoc: ta khong duoc lam ban image sap phat hanh.
# -nic user,restrict=on: khong cho guest ra Internet (mo phong phong thi
#           offline) nhung van cho hostfwd hoat dong.
# hostfwd HTTP 18080->8080 va SSH 2222->22.
# -rtc base=utc,clock=host: DONG BO DONG HO voi host (muc B7 cua de bai).
#           Day cung la cau hinh se dung trong ban phat hanh.
log "1. BOOT image voi -snapshot (khong lam ban file goc)"
note "Image: $IMAGE"
note "HTTP 127.0.0.1:$HTTP_PORT -> guest:8080, SSH $SSH_PORT -> guest:22"

ACCEL=()
if [ -w /dev/kvm ] 2>/dev/null; then
    ACCEL=(-enable-kvm -cpu host)
    note "KVM co san -> dung -enable-kvm"
else
    note "Khong co KVM -> dung TCG (cham hon, timeout dai hon)"
fi

qemu-system-x86_64 \
    "${ACCEL[@]}" \
    -m 4096 -smp 4 \
    -nographic -no-reboot \
    -snapshot \
    -drive "file=$IMAGE,if=virtio,format=qcow2" \
    -netdev "user,id=net0,restrict=on,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22,hostfwd=tcp:127.0.0.1:$HTTP_PORT-:8080" \
    -device virtio-net-pci,netdev=net0 \
    -qmp "tcp:127.0.0.1:$QMP_PORT,server,nowait" \
    -rtc base=utc,clock=host \
    >"$OUTDIR/qemu-console.log" 2>&1 &
VM_PID=$!
note "QEMU PID=$VM_PID, console -> $OUTDIR/qemu-console.log"

# -----------------------------------------------------------------------------
# 2. CHO /login TRA 200
# -----------------------------------------------------------------------------
log "2. Cho http://127.0.0.1:$HTTP_PORT/login tra 200 (toi da ${WAIT_MAX}s)"
READY=0
CODE=""
for i in $(seq 1 "$WAIT_MAX"); do
    if ! kill -0 "$VM_PID" 2>/dev/null; then
        note "[FAIL] QEMU da thoat truoc khi guest len. 40 dong cuoi console:"
        tail -40 "$OUTDIR/qemu-console.log" || true
        exit 1
    fi
    # ⚠ KHONG dung `curl ... || echo 000`: khi curl fail, no VAN in "000" ra
    # stdout (nho -w '%{http_code}'), roi `|| echo 000` noi them mot "000"
    # nua -> chuoi "000000" (da gap that trong run 48315608979).
    # Dung bien rieng + kiem tra rong.
    CODE=$(curl -s -o /dev/null -m 3 -w '%{http_code}' \
           "http://127.0.0.1:$HTTP_PORT/login" 2>/dev/null)
    [ -z "$CODE" ] && CODE='000'
    if [ "$CODE" = "200" ]; then
        READY=1
        note "[OK] /login = 200 sau ${i}s"
        break
    fi
    # in tien do moi 30s de log khong im lang
    if [ $((i % 30)) -eq 0 ]; then
        note "  ... ${i}s, HTTP=$CODE"
    fi
done

# ⚠ KHONG exit khi /login khong len. Day chinh la tinh huong can chan doan
# nhat: nginx co the khong nghe cong 8080, hoac bind vao 80 (image cu), hoac
# php-fpm chet. Phai vao guest thu thap bang chung roi moi ket luan.
# Truoc day dong `exit 1` o day lam mat toan bo muc 4-8 trong run 48319910689.
if [ "$READY" -ne 1 ]; then
    note "[FAIL] Sau ${WAIT_MAX}s /login = '$CODE'"
    note "  -> day la LUOI CHAN DOAN CHINH. Khong dung lai: van vao guest"
    note "     de xem nginx nghe cong nao / php-fpm song hay khong."
    echo "" >> "$OUTDIR/qemu-console.log"
    echo "=== 40 dong cuoi console ===" >> "$OUTDIR/qemu-console.log"
fi

# Luon ghi lai console (ke ca khi khong boot duoc de doc loi).
cp -f "$OUTDIR/qemu-console.log" "$OUTDIR/console-snapshot.log" 2>/dev/null || true

# Doi them vai giay cho php-fpm/nginx on dinh sau khi tra 200 lan dau.
sleep 5

# -----------------------------------------------------------------------------
# 3. LOI A - PORT :8080
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# 4. DIAG: SSH vao guest
# -----------------------------------------------------------------------------
log "2b. Kiem tra SSH vao guest (phai lam TRUOC: muc 3-9 deu can guest())"
SSH_OK=0
SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
          -o ConnectTimeout=5 -o BatchMode=yes -p "$SSH_PORT")
if [ -f "$KEY_FILE" ]; then
    SSH_OPTS+=(-i "$KEY_FILE")
fi

if ssh "${SSH_OPTS[@]}" root@127.0.0.1 'echo SSH-OK' 2>/dev/null | grep -q SSH-OK; then
    SSH_OK=1
    note "[OK] SSH vao duoc guest bang root"
else
    note "[CANH BAO] Khong SSH duoc vao guest."
    note "  -> Cac muc 5-9 (can doc file trong guest) se PHAI BO QUA."
    note "  -> Nguyen nhan: image khong co key SSH cua ta, hoac sshd tat."
    note "  -> Day chinh la gioi han da ghi trong bao cao: khong co shell"
    note "     vao VM thi khong doc duoc cgroup/restapi/unit ben trong."
    note "  -> gioi han cua sandbox, KHONG phai loi san pham."
    note "  -> Buoc tiep: dung virt-cat (khong can boot) de doc file."
fi

guest() {
    # Chay 1 lenh trong guest. Tra ve output hoac thong bao KHONG LAY DUOC.
    local cmd="$1"
    if [ "$SSH_OK" -ne 1 ]; then
        echo "(KHONG LAY DUOC - khong co SSH)"
        return 0
    fi
    ssh "${SSH_OPTS[@]}" root@127.0.0.1 "$cmd" 2>&1 || echo "(lenh tra ve khac 0)"
}

log "3. LOI A: redirect co giu cong :8080 khong"
{
    echo "--- GET /login (Host: localhost:8080) ---"
    curl -si -m 10 -H 'Host: localhost:8080' \
        "http://127.0.0.1:$HTTP_PORT/login" 2>&1 | sed -n '1,20p'

    echo
    echo "--- POST /login (Host: localhost:8080) -> Location? ---"
    # Mo phong dung form dang nhap: thieu field -> Symfony tra 302 ve /login
    # hoac 200 kem loi. Cai ta can la dong Location.
    POSTOUT=$(curl -si -m 10 -X POST -H 'Host: localhost:8080' \
        -d '_username=admin&_password=xxxxx&_csrf_token=bad' \
        "http://127.0.0.1:$HTTP_PORT/login" 2>&1 | tr -d '\r')
    echo "--- 20 dong dau response POST /login ---"
    printf '%s\n' "$POSTOUT" | head -20
    echo ""
    LOC=$(printf '%s\n' "$POSTOUT" | grep -i '^location:' || true)
    if [ -z "$LOC" ]; then
        echo "(khong co header Location)"
    else
        echo "$LOC"
        if echo "$LOC" | grep -q ':8080'; then
            echo "[PASS] Location CO :8080"
        elif echo "$LOC" | grep -qE '^location: */'; then
            echo "[PASS] Location la duong dan TUONG DOI (cung khong mat cong)"
        else
            echo "[FAIL] Location la URL TUYET DOI va MAT cong -> loi A tai hien"
        fi
    fi

    echo
    echo "--- guest NGHE cong nao? (nguyen nhan goc cua mat :8080) ---"
    guest 'echo "[ss]"; ss -lntp 2>/dev/null | head -15; echo "[netstat]"; netstat -lntp 2>/dev/null | head -15'
    echo "  -> Neu guest KHONG nghe 8080: image la ban CU (nginx listen 80)."
    echo "     QEMU forward 8080->8080 se khong toi duoc gi -> HTTP=000."
    echo "  -> Neu guest nghe 80 (khong phai 8080): dung la loi mat :8080."
    echo "  -> Neu guest nghe 8080 ma van 000: loi bind/firewall trong guest."

    echo
    echo "--- nginx: bind vao dau? (doc cau hinh THAT, khong phai repo) ---"
    guest 'grep -rnE "listen|absolute_redirect" /etc/domjudge/nginx-conf 2>&1 | head -10'
    guest 'grep -rnE "fastcgi_param (SERVER_NAME|SERVER_PORT|HTTP_HOST)" /etc/domjudge/nginx-conf-inner 2>&1 | head -10'

    echo
    echo "--- php-fpm song khong? ---"
    guest 'systemctl is-active php8.2-fpm 2>&1; systemctl status php8.2-fpm --no-pager 2>&1 | head -8'

    echo
    echo "--- GET / (Host: localhost:8080) -> Location? ---"
    curl -si -m 10 -H 'Host: localhost:8080' \
        "http://127.0.0.1:$HTTP_PORT/" 2>&1 | tr -d '\r' | grep -iE '^(HTTP/|location:)' || true

    echo
    echo "--- GET /jury (Host: localhost:8080) -> Location? ---"
    curl -si -m 10 -H 'Host: localhost:8080' \
        "http://127.0.0.1:$HTTP_PORT/jury" 2>&1 | tr -d '\r' | grep -iE '^(HTTP/|location:)' || true

    echo
    echo "--- GET /login qua Host LAN (192.168.53.92:8080) ---"
    curl -si -m 10 -H 'Host: 192.168.53.92:8080' \
        "http://127.0.0.1:$HTTP_PORT/login" 2>&1 | tr -d '\r' | grep -iE '^(HTTP/|location:)' || true
} > "$OUTDIR/A-port.log" 2>&1
cat "$OUTDIR/A-port.log"



# -----------------------------------------------------------------------------
# 5. LOI B - JUDGEHOST
# -----------------------------------------------------------------------------
log "5. LOI B: judgehost / cgroup / restapi / chroot / dong ho"
{
    echo "--- B0. Kernel command line (cgroup_enable?) ---"
    guest 'cat /proc/cmdline'

    echo
    echo "--- B0b. cgroup version + controllers ---"
    guest 'stat -fc %T /sys/fs/cgroup; echo; cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null; echo; ls -ld /sys/fs/cgroup/domjudge 2>/dev/null'

    echo
    echo "--- B0c. create_cgroups co chay duoc khong? ---"
    guest '/usr/bin/create_cgroups 2>&1; echo "rc=$?"'

    echo
    echo "--- B1. Unit systemd cua domjudge ---"
    guest 'systemctl list-unit-files 2>/dev/null | grep -i domjudge'

    echo
    echo "--- B1b. Trang thai tung unit ---"
    guest 'for u in domjudge-judgehost.target domjudge-judgedaemon@0.service create-cgroups.service; do echo "=== $u ==="; systemctl is-enabled "$u" 2>&1; systemctl is-active "$u" 2>&1; done'

    echo
    echo "--- B1c. journal cua judgedaemon (60 dong cuoi) ---"
    guest 'journalctl -b -u "domjudge-judgedaemon@0.service" --no-pager -n 60 2>&1 | tail -60'

    echo
    echo "--- B2. restapi.secret (CHE MAT KHAU - chi in user/URL/do dai) ---"
    # Khong in mat khau ra log: log nay di vao artifact va release body.
    # Nhung van phai biet DU LIEU CO KHOP khong -> in user + URL + do dai,
    # roi o B2b thu dang nhap that de biet dung/sai.
    guest 'for f in /etc/domjudge/restapi.secret /opt/domjudge/judgehost/etc/restapi.secret; do echo "=== $f ==="; ls -l "$f" 2>&1; if [ -r "$f" ]; then awk "!/^[[:space:]]*#/ && NF>=3 {printf \"  user=%s  url=%s  pass_len=%d\\n\", \$1, \$2, length(\$3)}" "$f"; else echo "  (khong doc duoc)"; fi; done'

    echo
    echo "--- B2b. Goi API bang chinh secret trong file (200 = khop, 401 = lech) ---"
    guest 'P=$(awk "!/^[[:space:]]*#/ && NF>=3 {print \$3; exit}" /etc/domjudge/restapi.secret 2>/dev/null); U=$(awk "!/^[[:space:]]*#/ && NF>=3 {print \$1; exit}" /etc/domjudge/restapi.secret 2>/dev/null); echo "user=$U pass_len=${#P}"; for base in "http://127.0.0.1/api" "http://127.0.0.1:8080/api"; do C=$(curl -s -o /dev/null -w "%{http_code}" -m 5 -u "$U:$P" "$base/user" 2>/dev/null); echo "  $base/user -> ${C:-000}"; done'

    echo
    echo "--- B2c. User judgehost trong DB (khong in hash) ---"
    guest 'mysql -N -B domjudge -e "SELECT username, LENGTH(password) AS pass_len FROM user WHERE username LIKE \"%judge%\";" 2>&1'

    echo
    echo "--- B3. chroot cham bai ---"
    guest 'ls -d /chroot/domjudge 2>&1; ls /chroot/domjudge 2>&1 | head -20; echo "--- g++ ---"; ls -l /chroot/domjudge/usr/bin/g++ /chroot/domjudge/usr/bin/gcc 2>&1'

    echo
    echo "--- B4. sudoers / runguard ---"
    guest 'ls -l /etc/sudoers.d/ 2>&1; visudo -c 2>&1; echo "--- sudo -n -l ---"; sudo -u domjudge sudo -n -l 2>&1 | head -20'

    echo
    echo "--- B5. user + thu muc ---"
    guest 'getent passwd domjudge domjudge-run-0; echo "---"; ls -ld /opt/domjudge/judgehost/judgings /opt/domjudge/judgehost/tmp /opt/domjudge/judgehost/output 2>&1; echo "--- /var/lib ---"; ls -ld /var/lib/domjudge/* 2>&1 | head'

    echo
    echo "--- B6. chay judgedaemon foreground 20s de thay loi THAT ---"
    # timeout 20 + -n 0: ta muon thay no chet vi ly do gi. -v de co log.
    guest 'timeout 20 sudo -u domjudge /opt/domjudge/judgehost/bin/judgedaemon -n 0 2>&1 | tail -40'

    echo
    echo "--- B7. dong ho: guest vs host (UTC) ---"
    guest 'date -u +"%Y-%m-%dT%H:%M:%SZ  <- guest (UTC)"'
    echo "        $(date -u +%Y-%m-%dT%H:%M:%SZ)  <- host  (UTC)"
    guest 'echo "--- gio dia phuong trong guest ---"; date +"%Y-%m-%dT%H:%M:%S%z"'
    guest 'echo "--- timedatectl ---"; timedatectl 2>&1 | head -12'
    guest 'echo "--- /etc/timezone ---"; cat /etc/timezone 2>&1; echo "--- /etc/localtime ---"; readlink -f /etc/localtime 2>&1'
    echo "--- rtc_cmos / Time jumped (bang chung lech dong ho) ---"
    guest 'journalctl -b --no-pager 2>/dev/null | grep -iE "setting system clock|Time jumped backwards" | head -5'

    echo
    echo "--- B8. hostname ---"
    guest 'hostname; hostnamectl 2>/dev/null | head -5'

    echo
    echo "--- B9. bang judgehost trong DB ---"
    guest 'mysql -N -B domjudge -e "SELECT hostname, enabled, FROM_UNIXTIME(polltime), UNIX_TIMESTAMP()-polltime AS age_s FROM judgehost;" 2>&1'
} > "$OUTDIR/B-judgehost.log" 2>&1
cat "$OUTDIR/B-judgehost.log"

# -----------------------------------------------------------------------------
# 6. DIAG: nginx config ben trong guest
# -----------------------------------------------------------------------------
log "6. nginx: cau hinh THAT trong image (dung cho loi A)"
{
    echo "--- nginx-conf (server block) ---"
    guest 'grep -nE "listen|server_name|absolute_redirect|port_in_redirect|return 30|rewrite " /etc/domjudge/nginx-conf 2>&1'

    echo
    echo "--- nginx-conf-inner (fastcgi) ---"
    guest 'grep -nE "fastcgi_param (SERVER_NAME|SERVER_PORT|HTTP_HOST|SCRIPT_NAME|REQUEST_URI)|set \\\$lcoj|set \\\$prefix|include fastcgi" /etc/domjudge/nginx-conf-inner 2>&1'

    echo
    echo "--- sites-enabled ---"
    guest 'ls -l /etc/nginx/sites-enabled/ 2>&1; echo "--- conf.d ---"; ls -l /etc/nginx/conf.d/ 2>&1'

    echo
    echo "--- /etc/nginx/fastcgi_params (Debian) ---"
    guest 'grep -nE "SERVER_PORT|SERVER_NAME|HTTP_HOST" /etc/nginx/fastcgi_params 2>&1'

    echo
    echo "--- nginx dang nghe cong nao ---"
    guest 'ss -lntp 2>/dev/null | grep -E ":80 |:8080 " 2>&1 || netstat -lntp 2>/dev/null | grep -E ":80 |:8080 "'

    echo
    echo "--- nginx -t: cau hinh co HOP LE khong? ---"
    guest 'nginx -t 2>&1 | head -20'

    echo
    echo "--- nginx.service: TAI SAO failed? ---"
    guest 'systemctl is-active nginx 2>&1; systemctl status nginx --no-pager 2>&1 | head -20'

    echo
    echo "--- journal nginx (30 dong cuoi) ---"
    guest 'journalctl -b -u nginx --no-pager 2>&1 | tail -30'

    echo
    echo "--- nginx error.log ---"
    guest 'tail -30 /var/log/nginx/error.log 2>&1'

    echo
    echo "--- file socket/pid nginx co ton tai? ---"
    guest 'ls -l /run/nginx.pid /var/run/nginx.pid 2>&1; ls -ld /var/lib/nginx /var/lib/nginx/body 2>&1'

    echo
    echo "--- DEFAULT_URI / .env.local / trusted proxies ---"
    guest 'grep -rnE "DEFAULT_URI|default_uri|TRUSTED|trusted_prox" /usr/share/domjudge/webapp/.env* /usr/share/domjudge/webapp/config/ 2>&1 | head -20'

    echo
    echo "--- restart sach de lay test that ---"
    guest 'systemctl is-active nginx php8.2-fpm 2>&1; php -v 2>&1 | head -1'
} > "$OUTDIR/nginx.log" 2>&1
cat "$OUTDIR/nginx.log"

# -----------------------------------------------------------------------------
# 7. LOI C - FIREWALL / port forward (tu phia host)
# -----------------------------------------------------------------------------
log "7. LOI C: firewall - chi kiem duoc phan CI thay"
{
    echo "Luu y: loi C la tren MAY THAY (Windows), khong kiem duoc tu CI."
    echo "Cai kiem duoc o day la: port 8080 tren runner co mo khong (tuong duong"
    echo "rule firewall phia Windows), va hostfwd co hoat dong khong."
    echo
    echo "--- hostfwd: guest :8080 qua runner :$HTTP_PORT ---"
    echo "HTTP $HTTP_PORT /login -> $(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://127.0.0.1:$HTTP_PORT/login" 2>&1)"
    echo
    echo "--- co tien trinh nao dang nghe :8080 tren runner khong ---"
    (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep ':8080 ' || echo "(khong co - dung, vi ta map sang $HTTP_PORT)"
} > "$OUTDIR/C-firewall.log" 2>&1
cat "$OUTDIR/C-firewall.log"

# -----------------------------------------------------------------------------
# 8. LOI D - contest "over" / dong ho
# -----------------------------------------------------------------------------
log "8. Contest 'demo' bao 'over' - kiem tra dong ho guest vs gio he thong"
{
    echo "--- gio guest vs host ---"
    echo "guest: $(guest 'date -u +%Y-%m-%dT%H:%M:%SZ')"
    echo "host : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo
    echo "--- thoi gian contest trong DB ---"
    guest 'mysql -N -B domjudge -e "SELECT cid, shortname, FROM_UNIXTIME(starttime), FROM_UNIXTIME(endtime), activatetime IS NOT NULL AS activated, NOW() AS db_now FROM contest;" 2>&1'
} > "$OUTDIR/D-contest.log" 2>&1
cat "$OUTDIR/D-contest.log"

# -----------------------------------------------------------------------------
# 9. TONG KET
# -----------------------------------------------------------------------------
log "9. TONG KET"
note "Log day du trong $OUTDIR/"
ls -l "$OUTDIR"/*.log 2>/dev/null || true
note "guest console: $OUTDIR/qemu-console.log ($(wc -l < "$OUTDIR/qemu-console.log" 2>/dev/null || echo 0) dong)"

exit 0
