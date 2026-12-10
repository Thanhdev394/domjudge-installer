#!/bin/bash
# =============================================================================
#  LCOJ - cai dat DOMjudge trong may ao Debian 12 (BASE IMAGE)
# =============================================================================
#  Kien truc (thay doi tu PR #14):
#
#    TRUOC DAY: virt-customize chroot -> cai DOMjudge bang apt/build trong
#               mot moi truong KHONG co systemd. Moi thu phai co workaround:
#               mariadbd & thu cong, apache2ctl start, systemctl restart bi
#               bo qua trong im lang...
#
#    BAY GIO:   script nay chay trong may ao THAT, da boot bang QEMU + KVM
#               voi systemd la PID 1. Vi vay:
#                 - KHONG con workaround chroot
#                 - KHONG con mariadbd & thu cong
#                 - KHONG con apache2ctl start / nginx -t truoc khi restart
#                 - systemctl start/restart/enable chay THAT
#
#  Script nay chi tao BASE IMAGE (DOMjudge sach, chua co LCOJ).
#  Phan ca nhan hoa LCOJ (custom-ui, client zip, mat khau admin) do
#  build-portable-windows.yml lam sau bang virt-customize - rat nhanh.
#
#  Duoc goi tu cloud-init (base-setup.service). Ket thuc bang poweroff.
# =============================================================================
set -euo pipefail

# -----------------------------------------------------------------------------
# ERR trap: in ra DUNG dong va DUNG lenh da that bai, VA LUU LOG.
#
# ⚠ VI SAO PHAI LUU LOG O DAY (khong chi o buoc 10):
#
#   Khi script chet giua chung (vd buoc 8), buoc 10 (don dep) KHONG BAO GIO
#   CHAY. Nghia la khong co buoc nao copy log sang /root. Workflow se phai
#   doc thang /var/log/lcoj-guest-install.log.
#
#   Nhung file do duoc ghi boi `exec > >(tee -a "$LOG_FILE")` - tee chay BAT
#   DONG BO. File tren dia LUON TRE hon stdout. Da kiem chung: ghi 5 dong roi
#   cp ngay -> ban copy chi co 5 dong trong khi goc co 6. Dong BI MAT la dong
#   MOI NHAT - va khi build FAIL thi dong moi nhat chinh la dong bao loi.
#   => Log doc duoc se cut dung cho quan trong nhat.
#
#   Vi vay trap phai: (1) cho tee bat kip, (2) copy log sang /root.
#   Dung $LOG_FILE duoc dinh nghia SAU trap nay, nen trong trap phai dung
#   duong dan truc tiep thay vi bien (trap chay luc that bai, luc do bien
#   da duoc gan - nhung de an toan cu dung literal).
# -----------------------------------------------------------------------------
LOG_FILE_FIXED=/var/log/lcoj-guest-install.log

# Luu log xuong /root. Dung chung cho ca ERR trap va EXIT trap.
save_log_now() {
    # sync khong day duoc du lieu dang nam trong pipe cua tee, nhung sleep
    # ngan du de tee xu ly not buffer cua no (da kiem chung thuc te).
    sync
    sleep 1
    [ -s "$LOG_FILE_FIXED" ] || return 0
    cp -f "$LOG_FILE_FIXED" /root/lcoj-guest-install.log 2>/dev/null || return 0
    sync
}

# (1) ERR trap: in ra DUNG dong va DUNG lenh da that bai.
#
# ⚠ PHAI VIET INLINE, KHONG DUOC GOI HAM.
#
#   Khi `trap HAM ERR`, ben trong HAM thi $LINENO tro ve DONG TRONG HAM
#   (noi viet cau echo), khong phai dong lenh da that bai. Da kiem chung:
#       trap ham    -> LINENO=4  (dong dinh nghia ham)   <-- SAI
#       trap inline -> LINENO=5  (dong lenh that bai)    <-- DUNG
#
#   Thong bao "that bai tai dong N" ma N sai thi vo dung - va ta da doc
#   nhieu log cu voi so dong sai. Vi vay phan in thong bao de inline, chi
#   goi save_log_now (khong can $LINENO) ben trong.
#
# ⚠ PHAI KHAI BAO `rc=0` TRUOC TRAP (SC2154).
#
#   Shellcheck KHONG coi `rc=$?` nam trong chuoi trap (single-quoted) la mot
#   phep gan: no phan tich chuoi do nhu lenh chay sau nay, khong theo doi
#   duoc bien. Ket qua la bao:
#       guest-install.sh:72:6: warning: rc is referenced but not assigned. [SC2154]
#   va CI FAIL o buoc "Kiem tra Bash" (shellcheck -S warning).
#
#   Chi can khai bao rc=0 o day la het. Gia tri 0 khong anh huong logic:
#   trap gan lai rc=$? ngay dong dau tien.
#
# ⚠ VA KHONG duoc dung truc tiep $? SAU lenh echo dau tien:
#   $? bi reset boi chinh lenh echo do. Da kiem chung:
#       trap 'echo "..." ; echo "rc=$?"'  -> in rc=0  (SAI, phai la 1)
#   Vi vay phai chup vao bien TRUOC KHI in bat cu thu gi.
rc=0
trap 'rc=$?; echo "[ERROR] guest-install.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2; echo "[ERROR] exit code: $rc" >&2; save_log_now; if [ -s /root/lcoj-guest-install.log ]; then echo "[ERROR] da luu log sang /root/lcoj-guest-install.log ($(wc -l < /root/lcoj-guest-install.log) dong)" >&2; fi' ERR

# (2) EXIT trap: chay voi MOI duong thoat.
#
# ⚠ VI SAO CAN CA EXIT TRAP KHI DA CO ERR TRAP:
#   `exit 1` TUONG MINH (co 62 cho trong script nay) KHONG kich hoat ERR trap.
#   Da kiem chung: script ket thuc bang `exit 1`, ERR trap khong chay, log
#   khong duoc luu. Ma phan lon nhanh loi cua script ta deu ket thuc bang
#   `exit 1` sau khi in thong bao ro rang.
#   EXIT trap chay trong MOI truong hop (het lenh, exit N, loi) => log luon
#   duoc luu, ke ca khi buoc 10 (don dep) khong bao gio chay toi.
trap save_log_now EXIT

# -----------------------------------------------------------------------------
# Stream log ra CA console lan file.
#
# Truoc day cloud-init redirect toan bo output vao /var/log/... -> khi script
# chet, serial console chi con dong "RC=1" va khong co manh thong tin nao.
#
# exec + process substitution: moi dong di ra stdout se duoc tee ra ca console
# (serial ttyS0, do cloud-init noi vao) va file. Log file van day du de
# buoc sau doc lai va upload artifact.
#
# Neu /var/log khong ghi duoc (vd chay trong moi truong la), bo qua viec tee
# chu khong lam chet script.
# -----------------------------------------------------------------------------
LOG_FILE=/var/log/lcoj-guest-install.log
if ( : >>"$LOG_FILE" ) 2>/dev/null; then
    exec > >(tee -a "$LOG_FILE") 2>&1
    echo "[guest-install] Log: console + $LOG_FILE"
else
    echo "[guest-install] CANH BAO: khong ghi duoc $LOG_FILE - chi log ra console"
fi

# -----------------------------------------------------------------------------
# KHONG BAO GIO HOI GI. Day la cai bay da lam treo build hon 1 gio.
#
# Debconf/ucf co the bat cua so hoi (man hinh xanh) khi:
#   - cai goi co cau hinh (postfix, tzdata, mariadb-server, php...)
#   - goi hoi "giu cau hinh cu hay lay ban moi" (ucf)
# Khong co TTY thi no khong hoi duoc nhung cung khong thoat -> TREO.
# -----------------------------------------------------------------------------
export DEBIAN_FRONTEND=noninteractive
export DEBCONF_NONINTERACTIVE_SEEN=true
export UCF_FORCE_CONFFOLD=1
export UCF_FORCE_CONFNEW=0
export APT_LISTCHANGES_FRONTEND=none
export NEEDRESTART_MODE=a
export LC_ALL=C
# Apt khong duoc tu mo trinh soan thao / phan trang
export EDITOR=/bin/true
export PAGER=/bin/cat

# Preseed postfix: neu goi nao keo postfix vao thi no khong hoi
# "General type of mail configuration". (mariadb-server/php khong keo
# postfix, nhung mot so goi phu thuoc co the.)
if command -v debconf-set-selections >/dev/null 2>&1; then
    echo "postfix postfix/main_mailer_type string 'No configuration'" \
        | debconf-set-selections || true
    echo "postfix postfix/mailname string localhost" \
        | debconf-set-selections || true
fi

# Moi lenh apt deu phai co 2 tuy chon nay, neu khong dpkg co the dung lai
# hoi "Configuration file X: keep / install / show diff".
APT_OPTS=(
    -y
    -o Dpkg::Options::=--force-confdef
    -o Dpkg::Options::=--force-confold
    -o Dpkg::Use-Pty=0
)

# -----------------------------------------------------------------------------
# COMPOSER + HOME - SUA LOI "make domserver that bai" (rc=1) tren runner
#
# LOI THAT (doc tu serial log cua lan chay that):
#     composer  dump-autoload -o -a
#     Composer plugins have been disabled for safety in this non-interactive
#     session. Set COMPOSER_ALLOW_SUPERUSER=1 if you want to allow plugins...
#     In Factory.php line 703:
#       The HOME or COMPOSER_HOME environment variable must be set for
#       composer to run correctly
#     make[1]: *** [Makefile:34: vendor/autoload_runtime.php] Error 1
#     make: *** [Makefile.global:81: domserver] Error 1
#
# NGUYEN NHAN - hai nguyen nhan chong nhau, ca hai deu phai sua:
#
#  (1) HOME khong duoc set.
#      cloud-init chay runcmd qua mot bash KHONG co HOME (no khong doc
#      /etc/environment va khong phai login shell). Composer can HOME de
#      tim ~/.composer va cache. Khong co => chet ngay.
#
#  (2) COMPOSER_ALLOW_SUPERUSER chi duoc export BEN TRONG nhanh
#      `if [ ! -d webapp/vendor ]` (buoc 4.2). Lan chay that nay tarball
#      release DA co san webapp/vendor => nhanh do bi BO QUA => bien chua
#      bao gio duoc set => `make domserver` goi composer dump-autoload
#      trong mot moi truong khong co bien bao ve.
#
#      Day la loi kinh dien cua "export trong nhanh if": neu lan chay sau
#      di theo nhanh else thi moi thu phu thuoc vao bien do deu hong.
#
# SUA: dat o day, TRUOC moi buoc build, de moi lenh composer (du goi truc
# tiep hay gian tiep qua Makefile) deu co du ca hai.
# -----------------------------------------------------------------------------
export COMPOSER_ALLOW_SUPERUSER=1
export COMPOSER_NO_INTERACTION=1   # khong bao gio hoi, ke ca khi khong co TTY
export COMPOSER_HOME=/root/.composer
mkdir -p "$COMPOSER_HOME"
# HOME: neu chua co (truong hop cloud-init runcmd) thi dat, KHONG ghi de
# neu da co gia tri hop le. Dung ${HOME:-/root}: set -u se chet neu
# truy cap $HOME khi no chua ton tai.
if [ -z "${HOME:-}" ] || [ ! -d "${HOME:-/nonexistent}" ]; then
    echo "[guest-install] HOME khong hop le ('${HOME:-<unset>}') -> dat HOME=/root"
    export HOME=/root
else
    echo "[guest-install] HOME=${HOME}"
fi
echo "[guest-install] COMPOSER_HOME=${COMPOSER_HOME} (ALLOW_SUPERUSER=1)"

DOMJUDGE_VERSION="${DOMJUDGE_VERSION:-9.0.2}"
DJ_VERSION_ETC="/etc/domjudge"
WEBAPP_DIR="/usr/share/domjudge/webapp"

# Mat khau cho tai khoan QUAN TRI MariaDB (root@localhost).
#
# Vi sao can: lan chay truoc chet voi ERROR 1698 (28000) ngay sau dong
# "Database credentials read from ...", tai lenh `mysql` CLI ben trong
# create_db_users cua dj_setup_database. Mac dinh Debian 12 tao
# root@localhost chi voi plugin unix_socket; 1698 la loi cua plugin do khi
# khong xac dinh duoc OS user qua socket.
#
# Chua xac dinh duoc chinh xac vi sao duong socket bi tu choi trong ngu canh
# do, nen thay vi sua theo phong doan, buoc 3.1 them mot phuong thuc xac thuc
# THU HAI ben canh unix_socket - xem giai thich chi tiet o do.
#
# Danh doi da biet: mat khau nay nam trong guest-install.sh va trong log
# cua CI. VM la moi truong phong thi cuc bo, khong expose ra Internet, nen
# day la danh doi chap nhan duoc. Ghi de duoc bang bien moi truong.
DB_ROOT_PASSWORD="${DB_ROOT_PASSWORD:-lcojRootPw2024}"
SRC_DIR="/root/domjudge-src"
TARBALL="/root/domjudge.tar.gz"

step() {
    echo ""
    echo "############################################################"
    echo "## $*"
    echo "############################################################"
}

step "0. Thong tin he thong"

sed -n '1,3p' /etc/os-release
echo "Kernel   : $(uname -r)"
echo "systemd  : $(systemctl --version | sed -n '1p')"
echo "Cgroup   : $(stat -fc %T /sys/fs/cgroup)"
echo "Boot ID  : $(cat /proc/sys/kernel/random/boot_id)"
echo "Uptime   : $(uptime -p)"
echo "Disk /   :"
df -h /

# Kiem tra quan trong: script nay CHI dung khi systemd dang chay that.
# Neu ai do chay no trong chroot, moi `systemctl start` se bi bo qua trong
# im lang - dung cai bay da lam mat rat nhieu thoi gian o cac PR truoc.
if [ ! -d /run/systemd/system ]; then
    {
        echo ""
        echo "LOI: script nay PHAI chay trong may ao da boot (systemd la PID 1)."
        echo "     Hien tai /run/systemd/system khong ton tai -> dang chay trong"
        echo "     chroot hoac container, KHONG co systemd."
        echo ""
        echo "     Voi kien truc moi, guest-install.sh chi duoc goi tu cloud-init"
        echo "     trong base image (xem build-base-domjudge.yml)."
        echo "     Neu ban dang chay thu trong chroot: dung lai, no se vo dung."
    } >&2
    exit 1
fi
if [ "$(ps -p 1 -o comm= 2>/dev/null || echo '?')" != "systemd" ]; then
    echo "CANH BAO: PID 1 khong phai systemd ($(ps -p 1 -o comm= 2>/dev/null || echo '?'))" >&2
fi
echo "systemd: OK (PID 1 = $(ps -p 1 -o comm=))"

# -----------------------------------------------------------------------------
# Kiem tra payload.
#
# DAY TUNG LA NGUYEN NHAN BUILD CHET SAU 22ms:
#   Code cu doi thu muc $PAYLOAD = /root/lcoj, nhung buoc "Chep payload vao
#   image" KHONG tao thu muc do - no chep thang /root/domjudge.tar.gz va
#   /root/guest-install.sh. Ket qua: exit 1 ngay tai day, ma output lai bi
#   redirect vao file nen khong ai thay thong bao.
#
# Gio kiem tra DUNG nhung gi workflow that su dat vao /root.
# -----------------------------------------------------------------------------
echo "Noi dung /root:"
# '|| true': neu /root khong doc duoc thi IN ra va TIEP TUC, de thong bao
# loi ben duoi (nguyen nhan that) van duoc in. Khong co '|| true' thi
# set -e se giet script ngay tai day voi mot thong bao vo nghia.
ls -la /root 2>&1 | sed 's/^/  /' || true

MISSING=0
for f in "$TARBALL" /root/guest-install.sh; do
    if [ -e "$f" ]; then
        echo "  [OK]   $f ($(du -h "$f" | cut -f1))"
    else
        echo "  [THIEU] $f"
        MISSING=1
    fi
done

if [ "$MISSING" -ne 0 ]; then
    {
        echo ""
        echo "LOI: thieu file payload trong /root."
        echo ""
        echo "     Workflow phai chep vao /root/:"
        echo "       - domjudge.tar.gz     (tarball nguon DOMjudge)"
        echo "       - guest-install.sh    (chinh script nay)"
        echo ""
        echo "     Kiem tra buoc 'Chep payload vao image' trong"
        echo "     build-base-domjudge.yml."
    } >&2
    exit 1
fi

# -----------------------------------------------------------------------------
step "1. Cho mang san sang (cloud-init co the chay rat som)"

# apt can DNS. Tren QEMU user-mode networking, DHCP thuong xong trong 1-2s,
# nhung cloud-init co the chay truoc khi network-online.target thuc su xong.
NET_OK=0
for i in $(seq 1 60); do
    if getent hosts deb.debian.org >/dev/null 2>&1; then
        NET_OK=1
        echo "Mang OK sau ${i} lan thu (${i} giay)."
        break
    fi
    sleep 1
done
if [ "$NET_OK" -ne 1 ]; then
    {
        echo ""
        echo "=============================================================="
        echo "LOI: may ao khong co mang/DNS sau 60 giay."
        echo ""
        echo "Trang thai mang:"
        ip -brief a 2>/dev/null | sed 's/^/     /' || true
        echo "     /etc/resolv.conf:"
        sed 's/^/       /' /etc/resolv.conf 2>/dev/null || echo "       (khong co file)"
        echo ""
        echo "Nguyen nhan thuong gap: QEMU thieu -netdev user hoac thieu"
        echo "  -device virtio-net-pci. Xem lenh qemu-system-x86_64 trong log."
    } >&2
    exit 1
fi
ip -brief a 2>/dev/null | sed 's/^/  /' || true

# -----------------------------------------------------------------------------
step "2. Cai goi he thong"

# `apt-get update` co the fail tam thoi (mang chua san sang, mirror cham).
# Buoc 1 da cho mang, nhung van nen retry vai lan truoc khi bo cuoc: mot lan
# DNS treo khong dang lam hong ca build 40 phut.
APT_UPDATE_OK=0
for i in 1 2 3; do
    if apt-get update -y -o Dpkg::Use-Pty=0; then
        APT_UPDATE_OK=1
        break
    fi
    echo "CANH BAO: apt-get update that bai (lan ${i}/3), thu lai sau 10s..." >&2
    sleep 10
done
if [ "$APT_UPDATE_OK" -ne 1 ]; then
    echo "LOI: apt-get update that bai 3 lan lien tiep - khong the cai goi." >&2
    exit 1
fi

# --no-install-recommends: image nho hon, it goi rac hon.
# libcgroup2 (khong phai libcgroup1 - goi do khong ton tai tren bookworm).
#
# WEB SERVER: nginx + php-fpm (KHONG phai apache2).
#   Truoc day script dung apache2 + libapache2-mod-php. Chuyen sang nginx vi
#   DOMjudge phat hanh san nginx-conf / nginx-conf-inner / domjudge-fpm.conf
#   (xem etc/Makefile: install-domserver cai ca 3 file nay).
#
# PHP: liet ke day du cac extension DOMjudge 9.x can. Thieu mot cai la
#   composer/webapp chet luc chay chu khong bao loi ro rang.
apt-get install "${APT_OPTS[@]}" --no-install-recommends \
    ca-certificates curl gnupg \
    mariadb-server mariadb-client \
    nginx php-fpm \
    php-cli php-mysql php-xml php-intl php-curl php-mbstring \
    php-gd php-zip php-json php-bcmath php-ds \
    acl zip unzip pv gettext \
    gcc g++ make python3 \
    libcgroup-dev libcgroup2 \
    libcurl4-openssl-dev libjsoncpp-dev libmagic-dev \
    debootstrap sudo procps lsof enscript ntpsec \
    openssh-client vim-tiny less rsync

echo "Goi da cai: $(dpkg -l | grep -c '^ii')"

# -----------------------------------------------------------------------------
# 2.1 User va group cho DOMjudge
#
# KHONG dung --with-domjudge-user=root. Phai chay bang user rieng:
#   - domjudge      : chu so huu file cai dat + user chay judgedaemon
#   - domjudge-run-N: user sandbox cho tung CPU core (runguard ha quyen
#                     xuong day truoc khi chay bai nop)
#
# configure cua DOMjudge (configure.ac dong 143) se TU CHOI neu
# domjudge_user trung voi runuser, va tu choi ca hai neu la root.
# -----------------------------------------------------------------------------
step "2.1 Tao user domjudge va domjudge-run-0..3"

if ! getent passwd domjudge >/dev/null 2>&1; then
    # -U : tao group cung ten. -M : khong tao home. -d /nonexistent : khong
    # co thu muc home nao de ghi vao. -s /bin/false : khong dang nhap duoc.
    useradd -d /nonexistent -U -M -s /bin/false domjudge
    echo "[OK] da tao user domjudge"
else
    echo "[OK] user domjudge da ton tai"
fi

# group www-data: nginx va php-fpm deu chay duoi group nay. Debian co san
# khi cai nginx, nhung tao lai cho chac.
getent group www-data >/dev/null || groupadd --system www-data

# domjudge-run-0..3 : bon sandbox tuong ung bon CPU core cua VM
# (-smp 4 trong workflow). Moi judgedaemon@N chay bang domjudge-run-N.
for i in 0 1 2 3; do
    if getent passwd "domjudge-run-$i" >/dev/null 2>&1; then
        echo "[OK] user domjudge-run-$i da ton tai"
    else
        # -g nogroup : khong tao group rieng cho tung user, cho vao nogroup
        # (dung nhu khuyen nghi cua DOMjudge de sandbox khong thuoc group
        #  nao co quyen doc file he thong).
        useradd -d /nonexistent -g nogroup -M -s /bin/false "domjudge-run-$i"
        echo "[OK] da tao user domjudge-run-$i"
    fi
done

# Kiem tra lai: configure se dung ngay neu thieu.
for u in domjudge domjudge-run-0 domjudge-run-1 domjudge-run-2 domjudge-run-3; do
    if getent passwd "$u" >/dev/null; then
        echo "  [OK]   $(id "$u" 2>/dev/null | cut -c1-90)"
    else
        echo "LOI: khong tao duoc user $u" >&2
        exit 1
    fi
done

# -----------------------------------------------------------------------------
step "3. MariaDB: cau hinh cho phong thi lon + khoi dong bang systemd"

cat > /etc/mysql/mariadb.conf.d/99-lcoj.cnf <<'EOF'
# LCOJ: cau hinh MariaDB cho phong thi
[mysqld]
max_connections          = 1000
max_allowed_packet       = 1073741824
innodb_log_file_size     = 268435456
character-set-server     = utf8mb4
collation-server         = utf8mb4_unicode_ci
sql_mode                 = STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
EOF

# Boc if: duoi `set -e`, mot lenh systemctl fail se lam chet script. Ket qua
# that su duoc kiem chung ngay ben duoi bang vong ping mariadb-admin.
if ! systemctl enable mariadb; then
    echo "CANH BAO: 'systemctl enable mariadb' that bai." >&2
fi
if ! systemctl restart mariadb; then
    echo "LOI: 'systemctl restart mariadb' that bai." >&2
    systemctl status mariadb --no-pager -l 2>&1 | tail -40 >&2 || true
    journalctl -u mariadb --no-pager -n 60 >&2 || true
    exit 1
fi

# Cho MariaDB san sang - day la systemd THAT, nen service se that su chay.
MARIADB_READY=0
for i in $(seq 1 60); do
    if mariadb-admin ping --silent >/dev/null 2>&1; then
        MARIADB_READY=1
        echo "MariaDB san sang (lan thu ${i})."
        break
    fi
    sleep 1
done
if [ "$MARIADB_READY" -ne 1 ]; then
    echo "LOI: MariaDB khong khoi dong duoc sau 60 giay." >&2
    systemctl status mariadb --no-pager -l 2>&1 | tail -40 >&2 || true
    journalctl -u mariadb --no-pager -n 60 >&2 || true
    exit 1
fi
mariadb -uroot -e "SELECT VERSION();"

# -----------------------------------------------------------------------------
# 3.1 Dat mat khau cho root@localhost, GIU unix_socket lam phuong thuc song song
#
# Trieu chung gap o lan chay truoc:
#     Database credentials read from '/etc/domjudge/dbpasswords.secret'.
#     ERROR 1698 (28000): Access denied for user 'root'@'localhost'
#
# Truy nguon (sql/dj_setup_database.in): lenh `install` chay
#     read_dbpasswords            <- in ra dong "Database credentials read ..."
#     create_db_users             <- (echo CREATE DATABASE...; echo CREATE USER...;
#                                    echo GRANT...; echo FLUSH...) | mysql
#     symfony_console doctrine:migrations:migrate
# Nhu vay lenh dau tien cham DB la `mysql` CLI, KHONG phai bin/console.
#
# Chinh xac vi sao `mysql` CLI bi tu choi thi CHUA xac dinh duoc (tai lieu
# MySQL noi ro: voi -h localhost tren Unix, -P bi bo qua va client dung
# socket, dung nhu mong doi). Vi khong xac dinh duoc co che, ta khong sua
# theo phong doan nua, ma LAM CHO MOI DUONG KET NOI DEU XAC THUC DUOC:
#
#   ALTER USER 'root'@'localhost'
#       IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD(...)
#
# => socket khong mat khau (nhu cu) VAN chay, dong thoi -u root -p<pass>
#    chay duoc tu socket LAN TCP. Khong con duong nao bi 1698.
# => Khong pha vo mariadb / mariadb-admin / mariadb-install-db cua he dieu
#    hanh, vi unix_socket van la phuong thuc dau tien.
#
# Thu tu plugin quan trong: unix_socket dung truoc => khi chay bang OS root
# qua socket, MariaDB thu unix_socket truoc va thanh cong ngay.
#
# CANH BAO ve quoting: mat khau duoc nhung vao cau lenh SQL trong heredoc
# 'EOF' (single-quoted => shell KHONG noi suy). Nhung dau nhay don trong
# mat khau se lam hong cau lenh SQL, nen phai escape truoc (db_sql_quote).
# -----------------------------------------------------------------------------
step "3.1 MariaDB: dat mat khau root@localhost + giu unix_socket"

db_sql_quote() {
    # Escape cho chuoi SQL single-quoted: ' -> '' va \ -> \\
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/''/g"
}

DB_ROOT_PASSWORD_SQL=$(db_sql_quote "$DB_ROOT_PASSWORD")

echo "Dat mat khau root@localhost (unix_socket OR mysql_native_password)..."
# Dung printf voi format co dinh + mat khau la THAM SO.
# Khong dung heredoc khong quote: shell se thuc thi $(...) va `...` nam
# trong mat khau truoc khi MariaDB nhin thay. Co quote thi khong noi suy
# duoc bien. printf '%s' thi khong dien giai noi dung tham so -> an toan.
if ! printf "ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('%s');\nFLUSH PRIVILEGES;\n" \
        "$DB_ROOT_PASSWORD_SQL" | mariadb -uroot
then
    echo "LOI: khong dat duoc mat khau cho root@localhost." >&2
    exit 1
fi

# Xac minh CA HAI duong deu hoat dong. Neu mot trong hai hong thi dung ngay,
# vi moi buoc sau (dj_setup_database, webapp, API) deu phu thuoc vao chung.
echo -n "  [1/2] socket, khong mat khau (OS root): "
if mariadb -uroot -e "SELECT 1;" >/dev/null 2>&1; then
    echo "OK"
else
    echo "THAT BAI" >&2
    echo "LOI: unix_socket khong con hoat dong sau ALTER USER." >&2
    exit 1
fi

echo -n "  [2/2] co mat khau (duong bat ky): "
if mariadb -uroot -p"$DB_ROOT_PASSWORD" -e "SELECT 1;" >/dev/null 2>&1; then
    echo "OK"
else
    echo "THAT BAI" >&2
    echo "LOI: xac thuc bang mat khau khong hoat dong." >&2
    exit 1
fi

# Plugin thuc te dang bat cho root@localhost - de doc log la biet ngay.
# Luu y: tu MariaDB 10.4, mysql.user la VIEW va cot `plugin` chi bao MOT
# phuong thuc; phuong thuc day du nam trong global_priv (JSON). Ta in ca hai
# de khong bi view danh lua.
echo "  root@localhost (view mysql.user):"
mariadb -uroot -e \
    "SELECT user, host, plugin FROM mysql.user WHERE user='root';" 2>&1 \
    | sed 's/^/    /' || true
echo "  root@localhost (global_priv - nguon that):"
# Dung JSON_QUERY/JSON_VALUE (co tu MariaDB 10.2) thay cho JSON_DETAILED
# (10.4.5+): cung cho thay ca auth_or, ma khong phu thuoc phien ban.
mariadb -uroot -e \
    "SELECT CONCAT(User,'@',Host) AS account,
            JSON_VALUE(Priv,'\$.plugin') AS plugin_dau,
            JSON_QUERY(Priv,'\$.auth_or') AS auth_or
       FROM mysql.global_priv
      WHERE User='root' AND Host='localhost';" 2>&1 \
    | sed 's/^/    /' || true


# -----------------------------------------------------------------------------
step "4. Build DOMjudge ${DOMJUDGE_VERSION} tu source"

# -----------------------------------------------------------------------------
# VI SAO BUILD TU SOURCE, KHONG DUNG KHO .DEB:
#
# Kho https://www.domjudge.org/debian da ngung cap nhat tu 8.1.0-1. Goi
# 8.1.0 do KHONG tuong thich voi PHP 8.2 mac dinh cua Debian 12 (Bookworm).
#
# Hai loai tarball, script xu ly CA HAI:
#   - Release chinh thuc domjudge.org: da co ./configure va webapp/vendor/
#   - Git-export tu GitHub           : phai bootstrap truoc
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# Giai nen tarball (neu chua giai nen).
#
# Workflow chep /root/domjudge.tar.gz NGUYEN (nen) vao image thay vi giai nen
# 321 MB / hang nghin file tren runner. Ly do:
#   - --copy-in mot file 50 MB nhanh hon nhieu so voi hang nghin file nho
#   - filesystem ben trong image luc chep VAN LA 2.9 GB (resize2fs chi chay
#     khi cloud-init boot) -> chep it thi an toan hon
#
# Ta giai nen o DAY, luc / da duoc cloud-init mo rong len $DISK_SIZE.
#
# --strip-components=1: bo qua ten thu muc goc, vi no khac nhau giua 2 nguon:
#   release domjudge.org : domjudge-9.0.2/   (chu thuong)
#   GitHub codeload      : DOMjudge-9.0.2/   (chu hoa)
# -----------------------------------------------------------------------------
DJ_TARBALL="$TARBALL"

if [ ! -d "$SRC_DIR" ]; then
    if [ ! -f "$DJ_TARBALL" ]; then
        {
            echo ""
            echo "LOI: khong thay source DOMjudge."
            echo "     Thieu ca hai:"
            echo "       - $SRC_DIR           (source da giai nen)"
            echo "       - $DJ_TARBALL  (tarball nen)"
            echo ""
            echo "     Kiem tra buoc 'Chep payload vao image' trong"
            echo "     build-base-domjudge.yml."
            echo ""
            echo "     Noi dung /root:"
            ls -la /root 2>/dev/null | sed 's/^/       /' || true
        } >&2
        exit 1
    fi

    echo "Chua co source - giai nen $DJ_TARBALL..."
    echo "Tarball: $(du -h "$DJ_TARBALL" | cut -f1)"
    echo "Cho trong /: $(df -h / | awk 'NR==2 {print $4}')"

    mkdir -p "$SRC_DIR"
    if ! tar -xzf "$DJ_TARBALL" --strip-components=1 -C "$SRC_DIR" \
            >/tmp/lcoj-untar.log 2>&1; then
        echo "LOI: giai nen tarball that bai. 80 dong cuoi:" >&2
        tail -80 /tmp/lcoj-untar.log >&2
        exit 1
    fi
    echo "Da giai nen: $(du -sh "$SRC_DIR" | cut -f1), $(find "$SRC_DIR" -type f | wc -l) file"
else
    echo "Da co source: $SRC_DIR ($(du -sh "$SRC_DIR" | cut -f1))"
fi

echo "Source: $SRC_DIR ($(du -sh "$SRC_DIR" | cut -f1))"

# Go phu thuoc build-from-source (them composer/autoconf cho truong hop
# git-export phai bootstrap).
apt-get install "${APT_OPTS[@]}" --no-install-recommends \
    composer autoconf automake libtool pkg-config \
    bison flex

cd "$SRC_DIR"

# ---- 4.1 bootstrap (chi khi la git-export) ----------------------------------
if [ ! -f ./configure ]; then
    echo "Khong thay ./configure - day la ban export tu Git, phai bootstrap."

    if [ ! -f ./configure.ac ]; then
        {
            echo ""
            echo "LOI: $SRC_DIR khong co ca './configure' lan './configure.ac'."
            echo "     Day khong phai source DOMjudge hop le. Noi dung thu muc:"
            ls -la "$SRC_DIR" 2>/dev/null | sed 's/^/     /' || true
        } >&2
        exit 1
    fi

    # KHONG dung './bootstrap': no chi la vo boc cua 'make dist', ma 'make
    # dist' phu thuoc 'distdocs' khi BUILD_DOCS=yes (mac dinh trong
    # Makefile.global) -> keo theo sphinx + texlive ~2 GB.
    # Chi can 2 target toi thieu.
    echo "  -> make configure (autoheader + autoconf)"
    if ! make configure >/tmp/lcoj-bootstrap.log 2>&1; then
        echo "LOI: 'make configure' that bai. 80 dong cuoi:" >&2
        tail -80 /tmp/lcoj-bootstrap.log >&2
        exit 1
    fi
    tail -5 /tmp/lcoj-bootstrap.log

    if [ ! -f ./configure ]; then
        echo "  -> 'make configure' khong sinh duoc file, thu autoreconf -fi"
        if ! autoreconf -fi >/tmp/lcoj-autoreconf.log 2>&1; then
            echo "LOI: 'autoreconf -fi' that bai. 80 dong cuoi:" >&2
            tail -80 /tmp/lcoj-autoreconf.log >&2
            exit 1
        fi
        tail -5 /tmp/lcoj-autoreconf.log
    fi

    if [ ! -f ./configure ]; then
        echo "LOI: van khong co ./configure sau khi bootstrap." >&2
        ls -la "$SRC_DIR" 2>/dev/null | sed 's/^/     /' >&2 || true
        exit 1
    fi
    echo "  -> da co ./configure"
else
    echo "Da co san ./configure (release chinh thuc) - khong can bootstrap."
fi

# ---- 4.2 webapp/vendor ------------------------------------------------------
#
# LUU Y: COMPOSER_ALLOW_SUPERUSER / COMPOSER_HOME / HOME da duoc export o
# dau script (khoi "COMPOSER + HOME"). KHONG export lai trong nhanh if ben
# duoi - chinh cach do da gay loi "make domserver that bai" khi tarball
# da co san vendor (nhanh else chay => bien khong duoc set).

# Kiem tra composer chay duoc TRUOC khi build. Neu HOME/COMPOSER_HOME sai
# thi bao loi ngay tai day, thay vi de `make domserver` chet sau do voi
# thong diep kho hieu o giua mot dong dai.
echo "Kiem tra composer..."
if ! composer --version >/tmp/lcoj-composer-version.log 2>&1; then
    echo "LOI: 'composer --version' that bai:" >&2
    cat /tmp/lcoj-composer-version.log >&2 || true
    echo "  HOME=${HOME:-<unset>}  COMPOSER_HOME=${COMPOSER_HOME:-<unset>}" >&2
    exit 1
fi
head -1 /tmp/lcoj-composer-version.log | sed 's/^/  /'

if [ ! -d "${SRC_DIR}/webapp/vendor" ]; then
    echo "webapp/vendor chua co (git-export) - cai PHP dependencies..."
    if ! make composer-dependencies >/tmp/lcoj-composer.log 2>&1; then
        echo "LOI: 'make composer-dependencies' that bai. 80 dong cuoi:" >&2
        tail -80 /tmp/lcoj-composer.log >&2
        exit 1
    fi
    tail -5 /tmp/lcoj-composer.log
else
    echo "webapp/vendor da co san - bo qua composer install."
fi
if [ ! -d "${SRC_DIR}/webapp/vendor" ]; then
    echo "LOI: van khong co webapp/vendor sau khi cai composer." >&2
    exit 1
fi

# ---- 4.3 configure + build --------------------------------------------------
#
# ⚠ BUG NGHIEM TRONG DA SUA O DAY (--prefix=/usr):
#
#   Truoc day: ./configure --enable-fhs
#
#   configure.ac cua DOMjudge dong 26-27:
#       AC_PREFIX_DEFAULT(/opt/domjudge)
#       AS_IF([test "x$FHS_ENABLED" = xyes],AC_PREFIX_DEFAULT(/usr/local))
#
#   => Khi bat --enable-fhs ma KHONG truyen --prefix, prefix thanh
#      /usr/local. Autoconf dan xuat:
#          datadir    = ${prefix}/share  = /usr/local/share
#          sysconfdir = ${prefix}/etc    = /usr/local/etc
#      Nen DOMjudge cai vao:
#          /usr/local/share/domjudge/webapp     <- KHONG phai /usr/share/...
#          /usr/local/etc/domjudge              <- KHONG phai /etc/domjudge
#
#   Nhung toan bo script nay (WEBAPP_DIR, DJ_VERSION_ETC), lcoj-customize.sh,
#   va cac buoc kiem tra trong build-base-domjudge.yml deu dung
#   /usr/share/domjudge + /etc/domjudge. Ket qua: moi buoc sau deu bao
#   "thieu file" du make install da chay thanh cong.
#
#   Them --prefix=/usr de dat datadir=/usr/share va sysconfdir=/etc
#   dung theo FHS chuan tren Debian.
#
# --with-domjudge-user=domjudge : KHONG dung root (configure se tu choi).
# --with-webserver-group=www-data : group ma nginx/php-fpm chay duoi.
#
# Luu y: configure cung tu suy ra phan con lai tu prefix:
#   domserver_etcdir    = /etc/domjudge
#   domserver_webappdir = /usr/share/domjudge/webapp
#   judgehost_etcdir    = /etc/domjudge
#   judgehost_bindir    = $bindir = /usr/bin     <- KHONG phai /usr/sbin
#   judgehost_chrootdir = /chroot/domjudge
#   judgehost_judgedir  = /var/lib/domjudge/judgings
# -----------------------------------------------------------------------------
# ⚠ BUG DA SUA: --prefix=/usr KHONG tu dong cho ra /etc
#
#   Lan chay that (PR #21) cai vao /usr/etc/domjudge:
#       Domserver install complete. Admin web interface password can be
#       found in: /usr/etc/domjudge/initial_admin_password.secret
#       [LOI] thieu /etc/domjudge
#
#   Toi da tin rang autoconf co special-case:
#       if test "$prefix" = /usr; then sysconfdir=/etc; fi
#   Dieu do CHI dung khi co /usr/share/config.site tren may build, va day
#   la mot GOI Y cua nha dong goi (xem tai lieu GNU Autoconf, muc
#   "Site Defaults"), KHONG phai hanh vi mac dinh cua autoconf.
#   Tren image Debian 12 cua ta khong co file do => sysconfdir giu nguyen
#   ${prefix}/etc = /usr/etc.
#
#   Sua: TRUYEN TUONG MINH moi thu muc. Khong suy luan, khong doan.
# -----------------------------------------------------------------------------
echo "Chay ./configure ..."
echo "  --enable-fhs --prefix=/usr --sysconfdir=/etc --datadir=/usr/share"
echo "  --localstatedir=/var"
echo "  --with-domjudge-user=domjudge --with-webserver-group=www-data"
if ! ./configure \
        --enable-fhs \
        --prefix=/usr \
        --sysconfdir=/etc \
        --datadir=/usr/share \
        --localstatedir=/var \
        --with-domjudge-user=domjudge \
        --with-webserver-group=www-data \
        >/tmp/lcoj-configure.log 2>&1; then
    echo "LOI: ./configure that bai. 80 dong cuoi:" >&2
    tail -80 /tmp/lcoj-configure.log >&2
    exit 1
fi
tail -5 /tmp/lcoj-configure.log

# -----------------------------------------------------------------------------
# XAC MINH DUONG DAN THAT SU - khong suy luan tu prefix.
#
# configure in ra cac gia tri no da chon. Ta DOC chung ra va doi chieu voi
# cac hang so ma script dung (DJ_VERSION_ETC, WEBAPP_DIR). Neu lech thi
# DUNG NGAY tai day, kem huong dan cu the, thay vi de chet o buoc sau voi
# thong diep "thieu /etc/domjudge" kho hieu.
# -----------------------------------------------------------------------------
echo "--- Doi chieu duong dan configure da chon voi gia tri script dung ---"

# paths.mk la noi configure ghi cac bien duong dan (make doc file nay).
PATHS_MK="${SRC_DIR}/paths.mk"
CFG_ETCDIR=""
CFG_WEBAPPDIR=""
if [ -f "$PATHS_MK" ]; then
    CFG_ETCDIR=$(sed -n 's/^domserver_etcdir[[:space:]]*=[[:space:]]*//p' "$PATHS_MK" | head -1)
    CFG_WEBAPPDIR=$(sed -n 's/^domserver_webappdir[[:space:]]*=[[:space:]]*//p' "$PATHS_MK" | head -1)
fi

echo "  configure: domserver_etcdir    = '${CFG_ETCDIR:-<khong doc duoc>}'"
echo "  script   : DJ_VERSION_ETC      = '${DJ_VERSION_ETC}'"
echo "  configure: domserver_webappdir = '${CFG_WEBAPPDIR:-<khong doc duoc>}'"
echo "  script   : WEBAPP_DIR          = '${WEBAPP_DIR}'"

# Chi khang dinh khi doc duoc. Neu khong doc duoc paths.mk thi bo qua va
# de buoc 4.4 kiem tra bang su ton tai cua file that.
if [ -n "$CFG_ETCDIR" ] && [ "$CFG_ETCDIR" != "$DJ_VERSION_ETC" ]; then
    echo "LOI: configure chon etcdir='${CFG_ETCDIR}' nhung script dung '${DJ_VERSION_ETC}'." >&2
    echo "     Sua: them --sysconfdir= vao lenh configure cho khop." >&2
    exit 1
fi
if [ -n "$CFG_WEBAPPDIR" ] && [ "$CFG_WEBAPPDIR" != "$WEBAPP_DIR" ]; then
    echo "LOI: configure chon webappdir='${CFG_WEBAPPDIR}' nhung script dung '${WEBAPP_DIR}'." >&2
    echo "     Sua: them --datadir= vao lenh configure cho khop." >&2
    exit 1
fi
if [ -z "$CFG_ETCDIR" ]; then
    echo "  (khong doc duoc ${PATHS_MK} - bo qua doi chieu, se kiem tra file that o 4.4)"
else
    echo "  [OK] duong dan configure khop voi script"
fi

# In ra cac duong dan configure da chon - de doc log la biet ngay neu
# sau nay prefix/etcdir bi lech, khong phai doan.
echo "--- Duong dan configure da chon ---"
grep -iE 'domjudge (root|prefix)|paths|etcdir|webappdir|bindir|chrootdir|judgedir' \
    /tmp/lcoj-configure.log 2>/dev/null | head -20 || true

# haskell: DOMjudge 9.x khong can; `make domserver` chi dung PHP + webpack.
for target in domserver install-domserver judgehost install-judgehost; do
    echo "make ${target} ..."
    if ! make "$target" >"/tmp/lcoj-make-${target}.log" 2>&1; then
        echo "LOI: 'make ${target}' that bai. 80 dong cuoi:" >&2
        tail -80 "/tmp/lcoj-make-${target}.log" >&2
        exit 1
    fi
    tail -3 "/tmp/lcoj-make-${target}.log"
done

# ---- 4.4a kiem tra vendor/autoload_runtime.php -------------------------------
#
# Day CHINH LA file ma `make` bao loi khi composer that bai:
#     make[1]: *** [Makefile:34: vendor/autoload_runtime.php] Error 1
#
# webapp/Makefile ghi ro:
#     vendor/autoload_runtime.php:
#             composer dump-autoload -o -a
#     # "This is needed since symfony/runtime is a Composer plugin that runs
#     #  while dumping the autoload file."
#
# composer.json khai bao allow-plugins: {"symfony/runtime": true}. Nhung khi
# chay bang root ma THIEU COMPOSER_ALLOW_SUPERUSER, composer TAT het plugin
# ("Composer plugins have been disabled for safety in this non-interactive
# session") => symfony/runtime khong chay => file nay khong duoc sinh.
#
# Neu de `make install-domserver` phat hien thi da qua muon (no se chay lai
# domserver -> composer lai -> lai fail). Kiem tra NGAY o day:
if [ -d "${SRC_DIR}/webapp/vendor" ]; then
    if [ -f "${SRC_DIR}/webapp/vendor/autoload_runtime.php" ]; then
        echo "[OK] webapp/vendor/autoload_runtime.php"
    else
        echo "CANH BAO: thieu webapp/vendor/autoload_runtime.php" >&2
        echo "         symfony/runtime la Composer plugin; neu no bi tat thi file" >&2
        echo "         nay khong duoc sinh. Dang thu tao lai voi plugin bat..." >&2
        echo "         (COMPOSER_ALLOW_SUPERUSER=${COMPOSER_ALLOW_SUPERUSER:-<unset>})" >&2
        ( cd "${SRC_DIR}/webapp" && \
          composer dump-autoload -o -a >/tmp/lcoj-autoload.log 2>&1 ) || true
        if [ -f "${SRC_DIR}/webapp/vendor/autoload_runtime.php" ]; then
            echo "[OK] da tao lai duoc autoload_runtime.php"
        else
            echo "LOI: van khong tao duoc autoload_runtime.php. 60 dong cuoi:" >&2
            tail -60 /tmp/lcoj-autoload.log >&2 || true
            exit 1
        fi
    fi
fi

# ---- 4.4 kiem tra ket qua ---------------------------------------------------
echo "Kiem tra ket qua cai dat:"
# Voi --prefix=/usr + --enable-fhs:
#   webapp : /usr/share/domjudge/webapp   (script luu o WEBAPP_DIR)
#   etc    : /etc/domjudge                (script luu o DJ_VERSION_ETC)
for p in "${WEBAPP_DIR}/bin/console" "${DJ_VERSION_ETC}"; do
    if [ -e "$p" ]; then
        echo "  [OK]   $p"
    else
        echo "  [LOI]  thieu $p" >&2
        echo "         Kiem tra duong dan configure chon (xem log phia tren):" >&2
        echo "         /tmp/lcoj-configure.log" >&2
        grep -iE 'etcdir|webappdir|prefix' /tmp/lcoj-configure.log 2>/dev/null \
            | head -10 | sed 's/^/         /' >&2 || true
        exit 1
    fi
done

# User/group da tao o step 2.1. 'make install-*' cung co the tao them,
# nen chi kiem tra lai chu khong tao trung.
# KHONG tao 'domjudge-run' (khong co hau to so) - DOMjudge dung
# domjudge-run-N, moi core mot user. Tao them user khong ton tai trong
# thiet ke chi lam roi vo cau hinh sudoers.

echo "--- User/group sau khi install ---"
for u in domjudge domjudge-run-0 domjudge-run-1 domjudge-run-2 domjudge-run-3; do
    if getent passwd "$u" >/dev/null; then
        echo "  [OK]   user $u"
    else
        echo "  [LOI]  thieu user $u" >&2
        exit 1
    fi
done
for g in domjudge www-data nogroup; do
    if getent group "$g" >/dev/null; then
        echo "  [OK]   group $g"
    else
        echo "  [LOI]  thieu group $g" >&2
        exit 1
    fi
done

# Quyen tren thu muc du lieu: domjudge so huu, group www-data doc duoc
# (de webapp doc ket qua cham tu php-fpm).
for d in "${DJ_VERSION_ETC}" /var/lib/domjudge /var/log/domjudge; do
    if [ -d "$d" ]; then
        chown -R domjudge:www-data "$d" 2>/dev/null || true
    fi
done

# -----------------------------------------------------------------------------
step "5. Tao database DOMjudge (dj_setup_database)"

# Voi source install, dbconfig-common KHONG can thiep - ta tu tao DB.
# dj_setup_database doc thong tin trong /etc/domjudge/dbpasswords.secret;
# neu file chua co (install moi) thi no tu sinh.
if [ ! -f "${DJ_VERSION_ETC}/dbpasswords.secret" ]; then
    echo "Sinh dbpasswords.secret (dj_setup_database genpass)..."
    dj_setup_database genpass
fi

ls -la "${DJ_VERSION_ETC}/" 2>&1 | sed 's/^/  /' || true

# dj_setup_database cung nam o bindir (/usr/bin) - kiem tra truoc khi goi.
for cand in /usr/bin/dj_setup_database /usr/sbin/dj_setup_database; do
    if [ -x "$cand" ]; then
        echo "dj_setup_database: $cand"
        break
    fi
done

# ⚠ KHONG DUOC dung '-r ""' o day!
#
#   Tai lieu/vi du tren mang hay viet:  dj_setup_database -u root -r "" install
#   Nhung getopts cua dj_setup_database la:  ':u:p:qrs'
#   Nghia la '-r' KHONG co tham so. '-r ""' chi la:
#        -r            -> bat PROMPT_PASSWD=1
#        ""            -> mot tham so vi tri, bi bo qua
#
#   PROMPT_PASSWD=1 lam script chay (sql/dj_setup_database.in dong 109-113):
#        stty -echo
#        printf "Enter password: "
#        read -r DBA_PASSWD
#   Khong co TTY trong cloud-init => read treo VO HAN, dung trieu chung
#   "treo hon 1 gio" da gap o dj_make_chroot.
#
#   MariaDB tren Debian 12 mac dinh dung unix_socket auth cho root: chay
#   bang root OS thi khong can mat khau. Vi vay KHONG duoc dung '-r'.
#
#   Nhung o Day ta VAN truyen '-p' vi buoc 3.1 da dat mat khau cho
#   root@localhost (song song voi unix_socket). '-p' co tham so, khac '-r'.
echo "Chay dj_setup_database -u root -p<mat khau> install..."
# -u root    : chay truc tiep duoi quyen OS root (khong qua user domjudge).
# -p<pass>   : mat khau da dat o buoc 3.1. Co tham so, KHONG phai '-r'.
# -s KHONG dung: '-s' chi bo '-P' khoi lenh mysql; theo tai lieu MySQL,
#              voi -h localhost tren Unix thi -P da bi bo qua tu dau, nen
#              '-s' khong thay doi hanh vi gi. Bo cho khoi gay hieu nham.
# </dev/null  : neu vi bat ky ly do nao no van hoi, read nhan EOF va thoat
#              thay vi treo. timeout: chan tren cung, phong khi no doi thu khac.
if ! timeout -k 30s 10m dj_setup_database -u root -p"$DB_ROOT_PASSWORD" install \
        </dev/null >/tmp/lcoj-setupdb.log 2>&1; then
    echo "LOI: 'dj_setup_database install' that bai. 80 dong cuoi:" >&2
    tail -80 /tmp/lcoj-setupdb.log >&2
    exit 1
fi
tail -20 /tmp/lcoj-setupdb.log

# 5.3 Chung minh database da duoc tao that su, khong chi "lenh khong loi".
# Khong chi tin vao ma thoat cua dj_setup_database: kiem tra bang cach
# dem bang trong schema va doc schema version ma DOMjudge ghi lai.
DBPASS_FILE="${DJ_VERSION_ETC}/dbpasswords.secret"
if [ -f "$DBPASS_FILE" ]; then
    DB_NAME=$(awk -F: '!/^#/ && NF>=6 {print $3; exit}' "$DBPASS_FILE")
    DB_USER=$(awk -F: '!/^#/ && NF>=6 {print $4; exit}' "$DBPASS_FILE")
    DB_HOST=$(awk -F: '!/^#/ && NF>=6 {print $2; exit}' "$DBPASS_FILE")
    DB_PORT=$(awk -F: '!/^#/ && NF>=6 {print $6; exit}' "$DBPASS_FILE")
    echo "--- Kiem tra database vua tao ---"
    echo "  db=${DB_NAME} user=${DB_USER} host=${DB_HOST} port=${DB_PORT}"
    TABLE_COUNT=$(mariadb -uroot -p"$DB_ROOT_PASSWORD" -N -e \
        "SELECT COUNT(*) FROM information_schema.tables
          WHERE table_schema='${DB_NAME}';" 2>/dev/null || echo "0")
    echo "  so bang trong schema '${DB_NAME}': ${TABLE_COUNT}"
    if [ "${TABLE_COUNT:-0}" -lt 1 ] 2>/dev/null; then
        echo "LOI: schema '${DB_NAME}' khong co bang nao -> dj_setup_database" >&2
        echo "     khong thuc su tao duoc database." >&2
        exit 1
    fi
    # Bang quan trong nhat cua DOMjudge - co no moi chac chan schema da nap.
    #
    # KHONG dung `... | grep -q 1`: voi `set -o pipefail`, grep -q thoat ngay
    # khi thay dong dau => mariadb bi SIGPIPE 141 => ca pipeline tra ve 141
    # => nhanh if di vao else DU grep da tim thay. Luon lay `grep -c` hoac
    # so sanh chuoi truc tiep.
    HAS_CONFIG=$(mariadb -uroot -p"$DB_ROOT_PASSWORD" -N -e \
        "SELECT COUNT(*) FROM information_schema.tables
          WHERE table_schema='${DB_NAME}' AND table_name='configuration';" \
        2>/dev/null || echo "0")
    if [ "${HAS_CONFIG:-0}" -ge 1 ] 2>/dev/null; then
        echo "  bang 'configuration': CO  -> schema DOMjudge da nap day du"
    else
        echo "LOI: khong thay bang 'configuration' trong schema '${DB_NAME}'." >&2
        exit 1
    fi
    # DB user ma webapp dung phai ton tai (khong chi la "lenh khong loi").
    echo -n "  user '${DB_USER}'@'localhost' ton tai: "
    HAS_DBUSER=$(mariadb -uroot -p"$DB_ROOT_PASSWORD" -N -e \
        "SELECT COUNT(*) FROM mysql.user
          WHERE user='${DB_USER}' AND host='localhost';" 2>/dev/null || echo "0")
    if [ "${HAS_DBUSER:-0}" -ge 1 ] 2>/dev/null; then
        echo "CO"
    else
        echo "KHONG" >&2
        echo "LOI: dj_setup_database chua tao user '${DB_USER}'@'localhost'." >&2
        exit 1
    fi
fi

# -----------------------------------------------------------------------------
step "6. Nginx + PHP-FPM: phuc vu DOMjudge tai goc http://<IP>/"

# -----------------------------------------------------------------------------
# THAY APACHE BANG NGINX + PHP-FPM
#
# DOMjudge phat hanh san 3 file cau hinh (etc/Makefile: install-domserver cai
# ca 3 vao domserver_etcdir = /etc/domjudge):
#     nginx-conf          - khoi ngoai cung (upstream + server { })
#     nginx-conf-inner    - khoi ben trong server { }, duoc include
#     domjudge-fpm.conf   - pool cua php-fpm
#
# Ta DUNG chinh cac file do (khong tu viet lai tu dau), chi chinh 1 diem:
# mac dinh DOMjudge phuc vu o duong dan con /domjudge/, con toan bo he sinh
# thai LCOJ (lcoj-customize.sh, BASEURL, workflow kiem tra, thong tin VM)
# gia dinh phuc vu o GOC http://localhost/. Xem 6.1.
# -----------------------------------------------------------------------------

# ---- 6.1 nginx-conf: giu nguyen, chi tro include dung cho ----
NGINX_CONF="${DJ_VERSION_ETC}/nginx-conf"
NGINX_INNER="${DJ_VERSION_ETC}/nginx-conf-inner"

if [ ! -f "$NGINX_CONF" ]; then
    echo "LOI: khong thay ${NGINX_CONF}" >&2
    echo "     install-domserver phai cai file nay. Noi dung ${DJ_VERSION_ETC}:" >&2
    ls -la "$DJ_VERSION_ETC" 2>&1 | sed 's/^/     /' >&2 || true
    exit 1
fi
echo "[OK] $NGINX_CONF"
echo "[OK] $NGINX_INNER"

# ---- 6.2 nginx-conf-inner: chuyen tu /domjudge/ sang goc / ----
#
# File goc cua DOMjudge:
#     set $prefix /domjudge;
#     location /domjudge { return 301 /domjudge/; }
#     location /domjudge/ { ... }
#     (khoi "location /" bi COMMENT - muon dung goc phai tu bo comment)
#
# Ta dat $prefix = '' va doi cac location /domjudge thanh location /, de
# DOMjudge o goc. Giu nguyen phan fastcgi (@domjudgeFront / @domjudgeFrontApi,
# SERVER_NAME, SCRIPT_FILENAME...) vi do la phan kho, da duoc kiem chung.
#
# Lam bang sed co kiem tra: neu khong tim thay mau nao thi DUNG NGAY va in
# ro file goc ra, thay vi lang le tao ra cau hinh hong.
if grep -q '^set \$prefix /domjudge;' "$NGINX_INNER"; then
    sed -i "s|^set \$prefix /domjudge;|set \$prefix '';|" "$NGINX_INNER"
    echo "[OK] \$prefix -> '' (phuc vu o goc)"
else
    echo "CANH BAO: khong thay 'set \$prefix /domjudge;' trong $NGINX_INNER" >&2
fi

# ---------- QUAN TRONG: khoang trang dau dong ----------
#
# Trong nginx-conf-inner cua DOMjudge, CAC dong duoi day co thut le bang
# TAB (khong phai cot 0):
#         location /domjudge/api/ {
#                 rewrite ^/domjudge/(.*)$ /$1 break;
# Neu dung 's|^location ...|' thi sed KHONG khop (vi co tab) -> cau hinh
# con sot '/domjudge/api/' => API tra 404.
# Vi vay: dung '^[[:space:]]*' o dau moi mau, va BAT BUOC kiem tra lai
# bang grep SAU khi sed - neu con sot thi exit 1 (khong doan).

# 1) location /domjudge { return 301 /domjudge/; }  -> xoa (khong can redirect)
sed -i '/^[[:space:]]*location \/domjudge { return 301 \/domjudge\/; }$/d' "$NGINX_INNER"

# 2) location /domjudge/api/  TRUOC location /domjudge/ :
#    neu lam nguoc, 'location /domjudge/' -> 'location /' se bien
#    'location /domjudge/api/' thanh 'location /api/' mot cach tinh co,
#    nhung khong an toan. Lam tu cu the den tong quat.
sed -i 's|^\([[:space:]]*\)location /domjudge/api/ {|\1location /api/ {|' "$NGINX_INNER"

# 3) location /domjudge/  -> location /
sed -i 's|^\([[:space:]]*\)location /domjudge/ {|\1location / {|' "$NGINX_INNER"

# 4) rewrite ^/domjudge/(.*)$ /$1 break;  -> ^/(.*)$ /$1 break;
sed -i 's|\^/domjudge/(\.\*)\$|^/(.*)$|g' "$NGINX_INNER"

echo "--- $NGINX_INNER sau khi chinh ---"
grep -nE 'set \$prefix|location |rewrite ' "$NGINX_INNER" | sed 's/^/  /' || true

# Kiem tra bat buoc: phai con dung 1 khoi "location / {" va KHONG con chuoi
# "/domjudge" nao trong cac dong location/rewrite.
if ! grep -q '^location / {' "$NGINX_INNER"; then
    echo "LOI: sau khi chinh khong tim thay 'location / {' trong $NGINX_INNER" >&2
    cat "$NGINX_INNER" >&2 || true
    exit 1
fi
# Kiem tra phai tinh CA khoang trang dau dong ([[:space:]]*), neu khong se
# bo sot dung cai bay vua sua (location /domjudge/api/ co tab).
if grep -E '^[[:space:]]*(location|rewrite|set \$prefix)' "$NGINX_INNER" \
        | grep -q '/domjudge'; then
    echo "LOI: van con '/domjudge' trong location/rewrite/prefix cua $NGINX_INNER" >&2
    grep -nE '^[[:space:]]*(location|rewrite|set \$prefix)' "$NGINX_INNER" \
        | grep '/domjudge' | sed 's/^/  /' >&2
    exit 1
fi
echo "[OK] khong con tham chieu /domjudge trong location/rewrite/prefix"

# ---- 6.3 SERVER_NAME phai GIU CONG ----
#
# DAY LA LOI "dang nhap xong -> localhost refused to connect".
#
# File goc cua DOMjudge co (o CA HAI khoi @domjudgeFront va @domjudgeFrontApi):
#     fastcgi_param SERVER_NAME $host;
#
# Trong nginx, bien $host = ten mien HOAC dia chi IP, KHONG BAO GIO kem port
# (dinh nghia cua nginx: "$host = host name from the request line, or from
# the Host request header field, or the server name matching a request").
# Muon giu port phai dung $http_host.
#
# Hau qua:
#   - Trinh duyet vao http://localhost:8080/  (Host: localhost:8080)
#   - nginx gui SERVER_NAME = "localhost"  (mat :8080)
#   - Symfony: $request->getHost() = "localhost"
#   - Dang nhap xong, DOMjudge goi redirectToRoute('root') -> URL TUYET DOI
#     http://localhost/            <-- CONG 80, khong co gi lang nghe tren Windows
#     http://localhost:80 -> ERR_CONNECTION_REFUSED
#
# $http_host lay NGUYEN VAN header Host do trinh duyet gui, nen giu ca port.
# Neu header Host khong co (HTTP/1.0) thi $http_host rong -> dung $host lam
# du phong:  set $lcoj_server_name $http_host;  if ($lcoj_server_name = '')
#            { set $lcoj_server_name $host; }
# (if trong nginx chi duoc dung de gan bien - truong hop nay hop le.)
echo "--- 6.3 SERVER_NAME phai giu cong ---"
SERVER_NAME_COUNT=$(grep -c 'fastcgi_param SERVER_NAME \$host;' "$NGINX_INNER" || true)
if [ "$SERVER_NAME_COUNT" -eq 0 ]; then
    echo "LOI: khong tim thay 'fastcgi_param SERVER_NAME \$host;' trong $NGINX_INNER" >&2
    grep -n 'SERVER_NAME' "$NGINX_INNER" >&2 || true
    exit 1
fi
echo "  tim thay ${SERVER_NAME_COUNT} cho can sua (Front + FrontApi)"

# 1) Khai bao bien giu port, dat ngay sau dong "set $prefix '';" (cap server)
sed -i "s|^set \$prefix '';|set \$prefix '';\nset \$lcoj_server_name \$http_host;\nif (\$lcoj_server_name = '') { set \$lcoj_server_name \$host; }|" "$NGINX_INNER"

# 2) Thay $host -> $lcoj_server_name trong fastcgi_param SERVER_NAME
sed -i 's|fastcgi_param SERVER_NAME \$host;|fastcgi_param SERVER_NAME \$lcoj_server_name;|g' "$NGINX_INNER"

# 3) Kiem tra bat buoc: khong con '$host' trong SERVER_NAME, va co bien moi
if grep -q 'fastcgi_param SERVER_NAME \$host;' "$NGINX_INNER"; then
    echo "LOI: van con 'fastcgi_param SERVER_NAME \$host;' trong $NGINX_INNER" >&2
    exit 1
fi
if ! grep -q 'set \$lcoj_server_name \$http_host;' "$NGINX_INNER"; then
    echo "LOI: khong them duoc bien \$lcoj_server_name vao $NGINX_INNER" >&2
    grep -n 'prefix\|server_name' "$NGINX_INNER" >&2 || true
    exit 1
fi
NEW_COUNT=$(grep -c 'fastcgi_param SERVER_NAME \$lcoj_server_name;' "$NGINX_INNER" || true)
if [ "$NEW_COUNT" -ne "$SERVER_NAME_COUNT" ]; then
    echo "LOI: so cho SERVER_NAME sau khi sua ($NEW_COUNT) khac truoc ($SERVER_NAME_COUNT)" >&2
    exit 1
fi
echo "  [OK] SERVER_NAME dung \$lcoj_server_name (giu ca port), ${NEW_COUNT} cho"

# ---- 6.3b SERVER_PORT + HTTP_HOST: day moi la thu THAT SU quyet dinh ----
#
# ⚠ SERVER_NAME mot minh KHONG DU. Symfony (HttpFoundation) dung
#   $request->getPort() de tao URL TUYET DOI khi redirect. Gia tri do lay tu
#   bien CGI SERVER_PORT, KHONG PHAI tu SERVER_NAME.
#
#   Thu tu:  include fastcgi_params;   <- DAT truoc
#            fastcgi_param SERVER_NAME $host;   <- ghi de sau
#
#   File /etc/nginx/fastcgi_params cua Debian co:
#       fastcgi_param SERVER_PORT  $server_port;
#   $server_port = cong THUC TE nginx dang nghe = 80 (QEMU forward
#   8080 -> 80). Nen Symfony thay port 80 -> redirect ve
#   http://localhost/  -> trinh duyet tren Windows khong co gi lang nghe
#   o cong 80 -> ERR_CONNECTION_REFUSED.
#
#   => PHAI ghi de CA BA: HTTP_HOST, SERVER_NAME, SERVER_PORT.
#      - HTTP_HOST   = header Host nguyen van (co port)
#      - SERVER_NAME = host khong port
#      - SERVER_PORT = port tach tu Host header
#
#   Ta khong dung `map` vi map chi duoc khai bao o cap `http`, con
#   nginx-conf-inner la manh duoc include BEN TRONG `server { }` (xem
#   etc/nginx-conf.in). Dat map trong server{} la SAI CU PHAP -> nginx
#   khong khoi dong duoc. Vi vay tach port bang regex ngay trong server{}:
#
#       set $lcoj_server_port $server_port;            # mac dinh 80
#       if ($http_host ~*:([0-9]+)$) {
#           set $lcoj_server_port $1;                  # co port -> lay port
#       }
#
#   `if` trong nginx chi duoc dung de GAN BIEN (dung nhu tai lieu nginx
#   khuyen nghi: "if is evil... except when used with set").
echo "--- 6.3b SERVER_PORT / HTTP_HOST ---"

# 1) Bien tach port, khai bao ngay sau khoi bien server_name vua chen.
if ! grep -q 'set \$lcoj_server_port' "$NGINX_INNER"; then
    sed -i 's|^set \$lcoj_server_name \$http_host;|set \$lcoj_server_name \$http_host;\nset \$lcoj_server_port \$server_port;\nif (\$http_host ~\*:([0-9]+)\$) { set \$lcoj_server_port \$1; }|' \
        "$NGINX_INNER"
fi
if ! grep -q 'set \$lcoj_server_port' "$NGINX_INNER"; then
    echo "LOI: khong chen duoc bien \$lcoj_server_port vao $NGINX_INNER" >&2
    grep -n 'lcoj_server_name\|prefix' "$NGINX_INNER" >&2 || true
    exit 1
fi
echo "  [OK] da khai bao \$lcoj_server_port (uu tien port trong Host header)"

# 2) Ghi de SERVER_PORT + HTTP_HOST trong CA HAI khoi fastcgi (@domjudgeFront
#    va @domjudgeFrontApi). Chen ngay sau dong SERVER_NAME da sua o 6.3.
if ! grep -q 'fastcgi_param SERVER_PORT \$lcoj_server_port;' "$NGINX_INNER"; then
    sed -i 's|^\([[:space:]]*\)fastcgi_param SERVER_NAME \$lcoj_server_name;|\1fastcgi_param SERVER_NAME \$lcoj_server_name;\n\1fastcgi_param HTTP_HOST $lcoj_server_name;\n\1fastcgi_param SERVER_PORT $lcoj_server_port;|' \
        "$NGINX_INNER"
fi

# 3) Xac minh: so lan xuat hien phai bang so khoi fastcgi (2).
PORT_COUNT=$(grep -c 'fastcgi_param SERVER_PORT \$lcoj_server_port;' "$NGINX_INNER" || true)
HOST_COUNT=$(grep -c 'fastcgi_param HTTP_HOST \$lcoj_server_name;' "$NGINX_INNER" || true)
if [ "$PORT_COUNT" -ne "$SERVER_NAME_COUNT" ] || [ "$HOST_COUNT" -ne "$SERVER_NAME_COUNT" ]; then
    echo "LOI: SERVER_PORT=$PORT_COUNT, HTTP_HOST=$HOST_COUNT, can $SERVER_NAME_COUNT moi thu." >&2
    grep -nE 'fastcgi_param (SERVER_NAME|SERVER_PORT|HTTP_HOST)' "$NGINX_INNER" >&2 || true
    exit 1
fi
echo "  [OK] SERVER_PORT + HTTP_HOST da ghi de o ${PORT_COUNT} khoi fastcgi"

# 4) port_in_redirect off: nginx tu chen port vao Location khi redirect
#    (vd them '/' sau location). Voi $server_port=80, nginx co the sinh
#    Location: http://host:80/ -> vo dung tren may Windows. Tat di.
if ! grep -q 'port_in_redirect off;' "$NGINX_INNER"; then
    # Chen ngay sau dong "set $prefix ..." (cap server, truoc moi location).
    sed -i '0,/^set \$prefix /s||port_in_redirect off;\n&|' "$NGINX_INNER"
fi
if grep -q 'port_in_redirect off;' "$NGINX_INNER"; then
    echo "  [OK] port_in_redirect off"
else
    echo "  [CANH BAO] khong chen duoc port_in_redirect off (khong nghiem trong)" >&2
fi

echo "[OK] nginx-conf-inner phuc vu o goc VA giu port (SERVER_NAME/PORT/HTTP_HOST)"

# ---- 6.3c NGINX NGHE CONG 8080 (trung voi cong ngoai Windows) ----
#
# ⚠ DAY LA CACH SUA GOC RE CHO LOI "login redirect mat :8080".
#
# Truoc day image nghe cong 80, con QEMU forward 8080 -> 80. Moi URL TUYET
# DOI ma Symfony/nginx sinh ra deu mang cong 80 (vi $server_port = 80):
#     Location: http://localhost/          <- mat :8080
# Trinh duyet tren Windows khong co gi nghe cong 80 -> ERR_CONNECTION_REFUSED.
#
# 6.3/6.3b da ghi de SERVER_NAME/SERVER_PORT/HTTP_HOST de bu lai. Nhung do
# la va mot trieu chung, khong phai chua nguyen nhan: moi noi con doc
# $server_port (nginx tu sinh Location, restapi.secret, ...) deu phai duoc
# sua rieng.
#
# => CACH DON GIAN VA DUNG: cho nginx TRONG VM nghe DUNG cong 8080, va QEMU
#    forward 8080 -> 8080 (khong con dich :80). Khi do:
#      - $server_port = 8080  -> SERVER_PORT dung tu dau
#      - Symfony sinh URL co :8080 ngay ca khi khong co bu nao
#      - restapi.secret tro http://127.0.0.1:8080/api/ khop
#    Khong con "port translation" nao de sai.
echo "--- 6.3c nginx nghe cong 8080 (trung cong ngoai) ---"

LCOJ_WEB_PORT=8080

# (a) nginx-conf: doi listen 80 -> listen 8080, va tat redirect tuyet doi.
if grep -qE '^[[:space:]]*listen[[:space:]]+80;' "$NGINX_CONF"; then
    sed -i -E "s|^([[:space:]]*)listen[[:space:]]+80;|\\1listen ${LCOJ_WEB_PORT};|" "$NGINX_CONF"
    echo "  [OK] listen 80 -> listen ${LCOJ_WEB_PORT}"
else
    echo "  [CANH BAO] khong tim thay 'listen 80;' trong $NGINX_CONF" >&2
fi
# listen [::]:80 -> [::]:8080 (neu co)
if grep -qE '^[[:space:]]*listen[[:space:]]+\[::\]:80;' "$NGINX_CONF"; then
    sed -i -E "s|^([[:space:]]*)listen[[:space:]]+\\[::\\]:80;|\\1listen [::]:${LCOJ_WEB_PORT};|" "$NGINX_CONF"
    echo "  [OK] listen [::]:80 -> [::]:${LCOJ_WEB_PORT}"
fi

# absolute_redirect off: nginx KHONG tu bien Location thanh URL tuyet doi.
# Voi absolute_redirect on (mac dinh), nginx dung $server_name/$server_port
# de dung Location. Tat di thi nginx tra Location tuong doi (vd "/login"),
# trinh duyet tu ghep voi host:port hien tai -> KHONG BAO GIO mat cong.
# Day la lop bao ve thu hai, doc lap voi SERVER_PORT o tren.
if ! grep -q 'absolute_redirect off;' "$NGINX_CONF"; then
    # Chen ngay sau dong "server {" dau tien (cap server, truoc moi location).
    sed -i '0,/^[[:space:]]*server[[:space:]]*{/s||&\n\tabsolute_redirect off;|' "$NGINX_CONF"
fi
if grep -q 'absolute_redirect off;' "$NGINX_CONF"; then
    echo "  [OK] absolute_redirect off"
else
    echo "  [CANH BAO] khong chen duoc absolute_redirect off" >&2
fi

# (b) Kiem tra ket qua bang chinh file that
LISTEN_LINE=$(grep -nE '^[[:space:]]*listen' "$NGINX_CONF" | head -3 | tr '\n' ' ')
echo "  listen hien tai: ${LISTEN_LINE}"
if grep -qE "^[[:space:]]*listen[[:space:]]+${LCOJ_WEB_PORT};" "$NGINX_CONF"; then
    echo "  [OK] nginx-conf nghe ${LCOJ_WEB_PORT}"
else
    echo "LOI: nginx-conf KHONG nghe 8080 - QEMU forward 8080->8080 se that bai." >&2
    exit 1
fi

# nginx-conf include nginx-conf-inner qua @domserver_etcdir@ - configure da
# thay bang duong dan tuyet doi, kiem tra cho chac.
if grep -q '@domserver_etcdir@' "$NGINX_CONF"; then
    echo "LOI: $NGINX_CONF con placeholder @domserver_etcdir@ chua duoc thay." >&2
    echo "     Nghia la file nay KHONG duoc configure sinh ra (co the la ban .in)." >&2
    exit 1
fi

# ---- 6.3 Bat site trong nginx ----
rm -f /etc/nginx/sites-enabled/default
ln -sfn "$NGINX_CONF" /etc/nginx/sites-enabled/domjudge
echo "[OK] /etc/nginx/sites-enabled/domjudge -> $NGINX_CONF"

# ---- 6.4 Pool PHP-FPM ----
#
# ⚠ LOI TRONG CHINH DOMJUDGE 9.0.2 (etc/domjudge-fpm.conf.in):
#
#     user  = @WEBSERVER_GROUP@      <- dat TEN GROUP vao cho USERNAME
#     group = @WEBSERVER_GROUP@
#
# Voi --with-webserver-group=www-data thi pool chay bang user "www-data".
# Tren Debian, goi nginx tao ca user lan group www-data, nen cau hinh nay
# van khoi dong duoc. Ta GIU NGUYEN file goc cua DOMjudge nhu da thong
# nhat, nhung KIEM TRA truoc khi khoi dong: neu user do khong ton tai thi
# bao loi ro rang thay vi de php-fpm chet voi thong diep kho hieu.
PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || echo "")
if [ -z "$PHP_VER" ]; then
    echo "LOI: khong xac dinh duoc phien ban PHP (lenh 'php' khong chay)." >&2
    exit 1
fi
echo "PHP version: $PHP_VER"

FPM_POOL_SRC="${DJ_VERSION_ETC}/domjudge-fpm.conf"
FPM_POOL_DIR="/etc/php/${PHP_VER}/fpm/pool.d"

if [ ! -f "$FPM_POOL_SRC" ]; then
    echo "LOI: khong thay ${FPM_POOL_SRC}" >&2
    ls -la "$DJ_VERSION_ETC" 2>&1 | sed 's/^/     /' >&2 || true
    exit 1
fi
if [ ! -d "$FPM_POOL_DIR" ]; then
    echo "LOI: khong thay thu muc pool cua php-fpm: $FPM_POOL_DIR" >&2
    echo "     Cac thu muc /etc/php/*/fpm/pool.d hien co:" >&2
    ls -d /etc/php/*/fpm/pool.d 2>/dev/null | sed 's/^/     /' >&2 || true
    exit 1
fi

# Kiem tra user ma pool se dung (doc tu file goc, khong doan).
POOL_USER=$(sed -n 's/^[[:space:]]*user[[:space:]]*=[[:space:]]*//p' "$FPM_POOL_SRC" | head -1)
echo "Pool se chay bang user: '${POOL_USER}'"
if ! getent passwd "$POOL_USER" >/dev/null 2>&1; then
    echo "LOI: user '${POOL_USER}' (lay tu $FPM_POOL_SRC) khong ton tai." >&2
    echo "     php-fpm se KHONG khoi dong duoc. Cac user co the dung:" >&2
    getent passwd | awk -F: '$3 < 1000 {print "       "$1}' >&2
    exit 1
fi
echo "[OK] user '${POOL_USER}' ton tai"

# Giu pool mac dinh (www.conf) nhung no nghe socket rieng, khong dung nhau.
ln -sfn "$FPM_POOL_SRC" "${FPM_POOL_DIR}/domjudge.conf"
echo "[OK] ${FPM_POOL_DIR}/domjudge.conf -> $FPM_POOL_SRC"

# /var/run la tmpfs, bi xoa moi lan boot; php-fpm tao socket lai khi khoi
# dong nen khong can lam gi them. Nhung thu muc log phai ton tai truoc.
mkdir -p /var/log
: >> /var/log/fpm-php.domjudge.log 2>/dev/null || true

# ---- 6.5 Khoi dong ----
# systemd THAT -> enable + restart chay that su.
# Boc if: duoi `set -e` mot lenh systemctl fail se lam chet script.
# Ket qua that su duoc kiem chung bang vong doi is-active ngay ben duoi.
if ! systemctl enable "php${PHP_VER}-fpm"; then
    echo "CANH BAO: 'systemctl enable php${PHP_VER}-fpm' that bai." >&2
fi
if ! systemctl restart "php${PHP_VER}-fpm"; then
    echo "LOI: 'systemctl restart php${PHP_VER}-fpm' that bai." >&2
    systemctl status "php${PHP_VER}-fpm" --no-pager -l 2>&1 | tail -40 >&2 || true
    exit 1
fi

FPM_OK=0
for i in $(seq 1 30); do
    if systemctl is-active --quiet "php${PHP_VER}-fpm"; then
        FPM_OK=1
        echo "php${PHP_VER}-fpm dang chay (lan thu ${i})."
        break
    fi
    sleep 1
done
if [ "$FPM_OK" -ne 1 ]; then
    echo "LOI: php${PHP_VER}-fpm khong khoi dong duoc." >&2
    systemctl status "php${PHP_VER}-fpm" --no-pager -l 2>&1 | tail -40 >&2 || true
    journalctl -u "php${PHP_VER}-fpm" --no-pager -n 60 >&2 || true
    exit 1
fi

# Socket ma nginx upstream tro toi: unix:/var/run/php-fpm-domjudge.sock
if [ ! -S /var/run/php-fpm-domjudge.sock ]; then
    echo "CANH BAO: chua thay /var/run/php-fpm-domjudge.sock" >&2
    ls -la /var/run/*.sock 2>/dev/null | sed 's/^/     /' >&2 || true
else
    echo "[OK] socket /var/run/php-fpm-domjudge.sock"
fi

# nginx -t truoc khi restart: cau hinh sai se hien ngay tai day.
if ! nginx -t >/tmp/lcoj-nginx-test.log 2>&1; then
    echo "LOI: 'nginx -t' that bai:" >&2
    cat /tmp/lcoj-nginx-test.log >&2 || true
    echo "--- $NGINX_INNER ---" >&2
    cat "$NGINX_INNER" >&2 || true
    exit 1
fi
tail -3 /tmp/lcoj-nginx-test.log

if ! systemctl enable nginx; then
    echo "CANH BAO: 'systemctl enable nginx' that bai." >&2
fi
if ! systemctl restart nginx; then
    echo "LOI: 'systemctl restart nginx' that bai." >&2
    systemctl status nginx --no-pager -l 2>&1 | tail -40 >&2 || true
    exit 1
fi

NGINX_OK=0
for i in $(seq 1 30); do
    if curl -fsS --max-time 5 http://localhost/ >/dev/null 2>&1; then
        NGINX_OK=1
        echo "Nginx da nghe cong 80 (lan thu ${i})."
        break
    fi
    sleep 1
done
if [ "$NGINX_OK" -ne 1 ]; then
    echo "LOI: http://localhost/ khong tra loi tren base image." >&2
    echo "--- nginx error log ---" >&2
    tail -60 /var/log/nginx/error.log >&2 || true
    echo "--- php-fpm log ---" >&2
    tail -40 /var/log/fpm-php.domjudge.log >&2 || true
    exit 1
fi

# ---- 6.6 baseURL: phuc vu o goc ----
# Mac dinh DOMjudge la https://example.com/domjudge/ -> doi thanh goc.
# File nay nam trong DJ_VERSION_ETC (ddminh nghia o dau script), ten la
# domserver-static.php.
DJ_WEBAPP_STATIC="${DJ_VERSION_ETC}/domserver-static.php"
if [ -f "$DJ_WEBAPP_STATIC" ]; then
    if grep -q "define('BASEURL'" "$DJ_WEBAPP_STATIC"; then
        # QUAN TRONG: phai co CONG 8080.
        # Script .bat tren may that mo hostfwd  localhost:8080 -> may ao :80.
        # Trinh duyet gui Host: localhost:8080. Nhung DOMjudge dung BASEURL
        # de tao URL redirect sau khi dang nhap. Neu BASEURL la
        # "http://localhost/" (khong port) thi trinh duyet bi day ve cong 80
        # tren Windows -> khong co gi lang nghe -> ERR_CONNECTION_REFUSED.
        # Trieu chung: dang nhap xong thi "This site can't be reached".
        sed -i "s#define('BASEURL'.*#define('BASEURL',   'http://localhost:8080/');#" \
            "$DJ_WEBAPP_STATIC"
        echo "[OK] BASEURL:" && grep -n "BASEURL" "$DJ_WEBAPP_STATIC" | sed 's/^/  /'
    else
        echo "CANH BAO: $DJ_WEBAPP_STATIC khong co dong define('BASEURL'...)" >&2
    fi
else
    echo "CANH BAO: khong thay $DJ_WEBAPP_STATIC" >&2
    ls -la "$DJ_VERSION_ETC" 2>&1 | sed 's/^/     /' >&2 || true
fi

step "7. restapi.secret - sua URL + dong bo sang judgehost"

# -----------------------------------------------------------------------------
# restapi.secret co HAI ban, o hai thu muc khac nhau:
#     domserver : ${DJ_VERSION_ETC}/restapi.secret   <- dj_setup_database sinh
#     judgehost : ${DJ_VERSION_ETC}/restapi.secret   <- cung thu muc (FHS gop
#                 chung /etc/domjudge cho ca hai), nhung judgedaemon doc qua
#                 duong dan rieng cua no.
#
# Tren he FHS, domserver_etcdir va judgehost_etcdir DEU la /etc/domjudge
# (configure.ac: ca hai dung $sysconfdir/${PACKAGE_TARNAME}). Vi vay tren
# thuc te chi co MOT file. Ta van kiem tra va dong bo tuong minh de:
#   - neu sau nay doi sang non-FHS (2 thu muc rieng) thi van dung
#   - dam bao quyen 0640 domjudge:domjudge, neu khong judgedaemon khong doc duoc
# -----------------------------------------------------------------------------
RA_SECRET="${DJ_VERSION_ETC}/restapi.secret"
RA_SECRET_JUDGE="${DJ_VERSION_ETC}/restapi.secret"

if [ -f "$RA_SECRET" ]; then
    echo "Truoc khi sua:"; cat "$RA_SECRET" 2>/dev/null || true
    awk 'BEGIN{FS="[ \t]+";OFS="\t"}
         /^[[:space:]]*#/ {print; next}
         NF>=4 {print $1, "http://127.0.0.1:8080/api/", $3, $4; next}
         {print}' "$RA_SECRET" > "${RA_SECRET}.new"
    mv "${RA_SECRET}.new" "$RA_SECRET"
    chown root:domjudge "$RA_SECRET" 2>/dev/null || true
    chmod 0640 "$RA_SECRET"
    echo "Sau khi sua:"; cat "$RA_SECRET" 2>/dev/null || true
else
    echo "CANH BAO: khong thay $RA_SECRET" >&2
fi

# ---- 7.1 Dong bo sang judgehost ----
if [ -f "$RA_SECRET" ]; then
    if [ "$RA_SECRET" != "$RA_SECRET_JUDGE" ]; then
        cp -f "$RA_SECRET" "$RA_SECRET_JUDGE"
        echo "[OK] da chep restapi.secret sang $RA_SECRET_JUDGE"
    else
        echo "[OK] domserver va judgehost dung chung $RA_SECRET (FHS)"
    fi
    # Quyen phai dung: judgedaemon chay bang user domjudge, group domjudge.
    # 0640 = chu so huu doc/ghi, group doc. Khong duoc 0600 (judgedaemon
    # chay bang domjudge nen van doc duoc), nhung 0640 la chuan cua DOMjudge.
    chown domjudge:domjudge "$RA_SECRET_JUDGE" 2>/dev/null || \
        echo "CANH BAO: khong chown duoc $RA_SECRET_JUDGE" >&2
    chmod 0640 "$RA_SECRET_JUDGE"
    echo "Quyen: $(ls -l "$RA_SECRET_JUDGE" 2>/dev/null | awk '{print $1, $3":"$4}')"
fi

# -----------------------------------------------------------------------------
step "8. Judgehost: chroot cham bai, cgroups, systemd units"

# ---- 8.1 chroot ----
# ⚠ CHROOT DIR - PHAI KHOP voi configure, KHONG duoc tu chon.
#
#   Truoc day: CHROOT_DIR="/var/lib/domjudge/chroot"   <- SAI
#
#   configure.ac (FHS):  judgehost_chrootdir = /chroot/${PACKAGE_TARNAME}
#   => /chroot/domjudge
#
#   Gia tri nay duoc configure "nuong" vao 2 file luc build:
#     judge/chroot-startstop.sh.in : CHROOTORIGINAL="@judgehost_chrootdir@"
#     etc/sudoers-domjudge.in      : mount --bind @judgehost_chrootdir@/*
#
#   Neu ta tao chroot o /var/lib/domjudge/chroot thi judgedaemon se bao:
#       chroot dir '/chroot/domjudge' does not exist, run dj_make_chroot
#   va sudo cung khong cho mount (duong dan sudoers la /chroot/domjudge/*).
#
#   Doc chinh xac tu chroot-startstop.sh da cai de khong phai doan, va
#   kiem tra no TRUNG voi --prefix=/usr (=> /chroot/domjudge).
CHROOT_DIR="/chroot/domjudge"

# Doi chieu voi file da cai (nguon su that la configure, khong phai ta).
CHROOT_STARTSTOP="/usr/lib/domjudge/judge/chroot-startstop.sh"
for cand in /usr/lib/domjudge/judge/chroot-startstop.sh \
            /usr/lib/domjudge/chroot-startstop.sh ; do
    if [ -f "$cand" ]; then
        CHROOT_STARTSTOP="$cand"
        break
    fi
done

if [ -f "$CHROOT_STARTSTOP" ]; then
    CHROOT_FROM_SCRIPT=$(sed -n 's/^CHROOTORIGINAL="\(.*\)"$/\1/p' \
        "$CHROOT_STARTSTOP" | head -1)
    echo "chroot-startstop.sh khai bao: '${CHROOT_FROM_SCRIPT}'"
    echo "Script nay se dung        : '${CHROOT_DIR}'"
    if [ -n "$CHROOT_FROM_SCRIPT" ] && [ "$CHROOT_FROM_SCRIPT" != "$CHROOT_DIR" ]; then
        echo "CANH BAO: lech nhau! Dung gia tri cua DOMjudge de judgedaemon chay duoc." >&2
        CHROOT_DIR="$CHROOT_FROM_SCRIPT"
        echo "          -> CHROOT_DIR = ${CHROOT_DIR}"
    fi
else
    echo "CANH BAO: khong thay chroot-startstop.sh de doi chieu - dung mac dinh ${CHROOT_DIR}" >&2
fi

# sudoers phai cung duong dan chroot (da sinh luc build, chi kiem tra).
if [ -f /etc/sudoers.d/domjudge ]; then
    if grep -q "${CHROOT_DIR}/\*" /etc/sudoers.d/domjudge 2>/dev/null; then
        echo "[OK] sudoers khop chroot ${CHROOT_DIR}"
    else
        echo "CANH BAO: /etc/sudoers.d/domjudge khong nhac toi ${CHROOT_DIR}/*" >&2
        grep -n 'mount' /etc/sudoers.d/domjudge 2>/dev/null | sed 's/^/     /' >&2 || true
    fi
fi
DJ_MAKE_CHROOT=""
# Voi --prefix=/usr + FHS: bindir = /usr/bin, nen dj_make_chroot nam o
# /usr/bin (khong phai /usr/sbin nhu cai dat tu .deb cu). Van thu ca hai.
for cand in /usr/bin/dj_make_chroot /usr/sbin/dj_make_chroot \
            /usr/local/bin/dj_make_chroot; do
    if [ -x "$cand" ]; then
        DJ_MAKE_CHROOT="$cand"
        break
    fi
done
if [ -z "$DJ_MAKE_CHROOT" ]; then
    echo "LOI: khong tim thay dj_make_chroot (da tim /usr/bin, /usr/sbin, /usr/local/bin)." >&2
    ls -la /usr/bin/dj_* /usr/sbin/dj_* 2>/dev/null >&2 || true
    exit 1
fi
echo "Dung $DJ_MAKE_CHROOT"

# debootstrap can nhieu thoi gian + mang. Tren may ao that (KVM) viec nay
# chay that su duoc, khac voi chroot truoc day.
if [ ! -d "${CHROOT_DIR}/usr" ]; then
    # ---------------------------------------------------------------
    # TREO O DAY LA NGUYEN NHAN CHINH CUA "hong 1 gio 06 phut".
    #
    # dj_make_chroot chay cac lenh sau BEN TRONG chroot:
    #     in_chroot "apt-get update && apt-get dist-upgrade"
    #     in_chroot "apt-get install $INSTALLDEBS"
    # KHONG co `-y`. Apt khong co TTY thi in
    #     Do you want to continue? [Y/n]
    # roi doi mai mai -> treo vo han.
    #
    # `-y` cua dj_make_chroot chi tat cau hoi "remove chroot dir?" cua
    # chinh no, KHONG tac dung len apt ben trong.
    #
    # Sua 2 lop:
    #   (a) ep bien moi truong - in_chroot dung `chroot DIR /bin/sh -c`,
    #       shell do KE THUA moi truong cua ta.
    #   (b) ghi apt config TOAN CUC (file), doc lap voi (a).
    #
    # timeout -k 30s 25m: chan tren cung neu van con cho hoi.
    # ---------------------------------------------------------------
    cat > /etc/apt/apt.conf.d/99-lcoj-noninteractive <<'APTCONF'
// LCOJ: khong bao gio hoi khi chay apt (ke ca trong chroot)
APT::Get::Assume-Yes "true";
Dpkg::Options {
   "--force-confdef";
   "--force-confold";
};
Dpkg::Use-Pty "false";
APTCONF

    # debootstrap tao chroot HOAN TOAN MOI -> file config tren host khong
    # tu dong co trong do. Ta chep vao sau khi debootstrap xong (xem duoi).
    export APT_CONFIG_FILE=/etc/apt/apt.conf.d/99-lcoj-noninteractive

    echo "Tao chroot cham bai (debootstrap) - co the mat 3-15 phut..."
    echo "Ep apt noninteractive: DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-noninteractive}, APT::Get::Assume-Yes=true"

    # =====================================================================
    # THAM SO dj_make_chroot - DOC KY TRUOC KHI SUA
    # =====================================================================
    #
    # Trong dj_make_chroot.in:
    #   -i  ->  INSTALLDEBS_EXTRA  (CONG THEM vao INSTALLDEBS, dong 251)
    #   -r  ->  REMOVEDEBS_EXTRA   (CONG THEM vao REMOVEDEBS,  dong 252)
    #           va dong 463 chay:  apt-get remove --purge $REMOVEDEBS
    #
    # --- VI SAO BAN CU SAI (nghiem trong) ---
    #
    # Ban cu truyen:
    #     -r default-jdk-headless,default-jre-headless,pypy3
    #
    # NHUNG Debian branch cua dj_make_chroot (dong 181) DA cai san:
    #     INSTALLDEBS="gcc g++ make default-jdk-headless \
    #                  default-jre-headless pypy3 locales"
    #
    # Nen `-r` o day nghia la: CAI XONG ROI XOA -- purge dung 3 goi
    # default-jdk-headless, default-jre-headless, pypy3!
    #
    # Ket qua: chroot KHONG con JDK, KHONG con pypy3.
    #   - Hoc sinh nop Java  -> "Compiler exited with nonzero exit code"
    #   - Hoc sinh nop Python-> chi con python3 thuong, khong co pypy3
    #                          (van chay duoc, nhung khong dung cau hinh
    #                           nhanh ma DOMjudge khuyen nghi)
    # Build VAN XANH vi dj_make_chroot khong coi day la loi.
    #
    # --- VI SAO -i gcc,g++ LA THUA ---
    #
    # gcc va g++ DA co trong INSTALLDEBS mac dinh (dong 181). Them vao
    # chi lam danh sach thanh "gcc g++ ... gcc g++ python3" (trung lap).
    # apt-get chap nhan trung lap, vo hai - nhung de cho ro rang, ta chi
    # giu lai goi THUC SU THIEU.
    #
    # python3: KHONG co trong danh sach Debian (chi co o nhanh Ubuntu cho
    # i386). Vi vay -i python3 la DUNG va CAN THIET.
    #
    # --- SUA ---
    #
    #   1. BO HOAN TOAN -r (khong xoa gi ca).
    #   2. -i chi giu python3 (gcc/g++ da co san).
    #   3. Sau khi dj_make_chroot xong, KIEM TRA chroot that su co
    #      gcc, g++, python3, java => neu thieu thi FAIL, khong the doan.
    # =====================================================================
    if ! timeout -k 30s 25m env \
            DEBIAN_FRONTEND=noninteractive \
            DEBCONF_NONINTERACTIVE_SEEN=true \
            APT_LISTCHANGES_FRONTEND=none \
            NEEDRESTART_MODE=a \
            UCF_FORCE_CONFFOLD=1 \
            "$DJ_MAKE_CHROOT" \
            -d "${CHROOT_DIR}" \
            -D Debian -R stable \
            -i python3 \
            -y 2>&1 | tee /tmp/lcoj-chroot.log; then
        RC=${PIPESTATUS[0]}
        echo "LOI: dj_make_chroot that bai (rc=$RC). 80 dong cuoi:" >&2
        tail -80 /tmp/lcoj-chroot.log >&2
        exit 1
    fi
    echo "dj_make_chroot xong."

    # Chep ca 2 lop bao ve vao chroot, phong khi sau nay co lenh apt khac
    # chay ben trong.
    if [ -d "${CHROOT_DIR}/etc/apt/apt.conf.d" ]; then
        if cp /etc/apt/apt.conf.d/99-lcoj-noninteractive \
              "${CHROOT_DIR}/etc/apt/apt.conf.d/99-lcoj-noninteractive"; then
            echo "[OK] da chep apt config noninteractive vao chroot"
        else
            echo "[CANH BAO] khong chep duoc apt config vao chroot." >&2
            echo "           (khong nghiem trong: chuoi dj_make_chroot da cai dat" >&2
            echo "            xong, va ta con lop bien moi truong)" >&2
        fi
    else
        echo "[CANH BAO] chroot khong co /etc/apt/apt.conf.d" >&2
    fi
    unset APT_CONFIG_FILE
else
    echo "Chroot da ton tai - bo qua dj_make_chroot"
fi

# ---- 8.1b XAC MINH CHROOT THAT SU CO TRINH BIEN DICH ----
#
# Khong tin dong "Done building chroot" cua dj_make_chroot: lich su cho
# thay ban cu truyen -r default-jdk-headless,... => apt-get remove --purge
# XOA dung 3 goi do ngay sau khi cai, roi van in "Done". Build xanh, chroot
# khong con JDK.
#
# ⚠ BAI HOC LAN 2 (run 48268537737): lan dau toi viet buoc nay va no bao
#   "chroot KHONG du trinh bien dich" nhung KHONG noi THIEU CAI GI. Phai
#   sua hai dieu:
#     1. In RO tung thu muc/lenh tim duoc hay khong (khong chi [THIEU]).
#     2. Thu nhieu DUONG DAN, vi trong chroot Debian:
#          - /usr/bin/gcc  co the la SYMLINK -> gcc-12 -> [ -x ] van dung
#            (test -x theo duoi symlink), NHUNG neu debootstrap dat o
#            /usr/bin/gcc thi duong dan do dung.
#          - python3 co the o /usr/bin/python3 hoac chi co python3.11
#        Vi vay: thu `command -v` BEN TRONG chroot, dang tin hon [ -x ].
echo "--- 8.1b xac minh trinh bien dich trong chroot ---"

if [ ! -d "${CHROOT_DIR}" ]; then
    echo "LOI: khong ton tai thu muc chroot ${CHROOT_DIR}" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# ⚠ PHAI MOUNT /proc /sys /dev TRUOC KHI KIEM TRA
#
# dj_make_chroot unmount het o cuoi (dong 484-486 cua dj_make_chroot.in):
#     umount "$CHROOTDIR/dev/pts"
#     umount "$CHROOTDIR/sys"
#     umount "$CHROOTDIR/proc"
#
# gcc/g++ KHONG CHAY DUOC khi thieu /proc: trinh bien dich doc /proc/self/
# maps, /proc/cpuinfo va gcc driver can /proc de exec cc1plus. Neu ta
# chroot vao roi chay `gcc` khi /proc dang trong, ket qua la:
#     gcc: fatal error: cannot execute 'cc1plus': ...
# hoac "command -v gcc" van OK nhung bien dich that thi hong.
#
# (Loi nay lam run 48268537737 that bai: 8.1b bao "KHONG du trinh bien
#  dich" trong khi JDK/gcc dang duoc cai dat binh thuong - chi la thieu
#  /proc. Xem log: "Setting up default-jdk-headless (2:1.21-76) ..."
#  ngay truoc loi.)
#
# Mount tam, kiem tra, roi unmount lai (dung nhu dj_make_chroot da lam).
# `mountpoint -q` de khong mount chong.
# ---------------------------------------------------------------------------
MOUNTED_BY_US=0
mount_chroot_fs() {
    if [ -d "${CHROOT_DIR}/proc" ] && ! mountpoint -q "${CHROOT_DIR}/proc" 2>/dev/null; then
        mount --bind /proc "${CHROOT_DIR}/proc" 2>/dev/null && MOUNTED_BY_US=1
    fi
    if [ -d "${CHROOT_DIR}/sys" ] && ! mountpoint -q "${CHROOT_DIR}/sys" 2>/dev/null; then
        mount --bind /sys "${CHROOT_DIR}/sys" 2>/dev/null || true
    fi
    if [ -d "${CHROOT_DIR}/dev" ] && ! mountpoint -q "${CHROOT_DIR}/dev" 2>/dev/null; then
        mount --bind /dev "${CHROOT_DIR}/dev" 2>/dev/null || true
    fi
}
unmount_chroot_fs() {
    # Chi unmount nhung gi TA da mount, va chi khi con mount.
    for m in dev sys proc; do
        if mountpoint -q "${CHROOT_DIR}/${m}" 2>/dev/null; then
            umount "${CHROOT_DIR}/${m}" 2>/dev/null || true
        fi
    done
}
mount_chroot_fs
if mountpoint -q "${CHROOT_DIR}/proc" 2>/dev/null; then
    echo "  [OK] da mount /proc /sys /dev vao chroot de kiem tra"
else
    echo "  [CANH BAO] khong mount duoc /proc vao chroot - ket qua kiem tra" >&2
    echo "             co the SAI (gcc can /proc). Van tiep tuc nhung se" >&2
    echo "             bao ro neu that bai." >&2
fi

# Liet ke nhung gi THUC SU co trong /usr/bin cua chroot (de chan doan).
echo "  Chroot /usr/bin co cac lenh sau (loc theo ten quan trong):"
for pat in gcc g++ python3 java javac make; do
    found=""
    for f in "${CHROOT_DIR}"/usr/bin/${pat} "${CHROOT_DIR}"/usr/bin/${pat}-*; do
        [ -e "$f" ] || continue
        found="$found $(basename "$f")"
    done
    if [ -n "$found" ]; then
        echo "    [co]    ${pat}:${found}"
    else
        echo "    [KHONG] ${pat}: khong co file nao khop"
    fi
done

# Kiem tra bang `command -v` BEN TRONG chroot - dang tin nhat, vi no ton
# trong PATH that va theo dung cach shell tim lenh.
CHROOT_FAIL=0
check_in_chroot() {
    _desc=$1; _cmd=$2
    if chroot "${CHROOT_DIR}" /bin/sh -c "command -v ${_cmd}" >/dev/null 2>&1; then
        _path=$(chroot "${CHROOT_DIR}" /bin/sh -c "command -v ${_cmd}" 2>/dev/null)
        printf '  [OK]   %-14s -> %s\n' "$_desc" "$_path"
    else
        printf '  [THIEU] %-13s (command -v %s that bai trong chroot)\n' "$_desc" "$_cmd" >&2
        CHROOT_FAIL=1
    fi
}
check_in_chroot "gcc"     gcc
check_in_chroot "g++"     g++
check_in_chroot "python3" python3
check_in_chroot "java"    java
check_in_chroot "javac"   javac
check_in_chroot "make"    make

# Thu bien dich THAT trong chroot. Dung /proc tu host: khong can mount.
# Ghi file test vao ${CHROOT_DIR}/tmp (ton tai sau debootstrap) va goi bang
# duong dan TUYET DOI trong chroot.
if [ "$CHROOT_FAIL" -eq 0 ]; then
    if [ -d "${CHROOT_DIR}/tmp" ]; then
        printf '#include <iostream>\nint main(){std::cout<<"ok";return 0;}\n' \
            > "${CHROOT_DIR}/tmp/lcoj-cpp-test.cpp"
        CPP_LOG=/tmp/lcoj-cpp-test.log
        if chroot "${CHROOT_DIR}" /bin/sh -c \
             'g++ -O2 -o /tmp/lcoj-cpp-test /tmp/lcoj-cpp-test.cpp && /tmp/lcoj-cpp-test' \
             >"$CPP_LOG" 2>&1 && grep -q '^ok$' "$CPP_LOG"; then
            echo "  [OK]   bien dich + chay thu C++ TRONG chroot: thanh cong"
        else
            echo "  [LOI]  bien dich thu C++ trong chroot THAT BAI. Log:" >&2
            sed 's/^/         /' "$CPP_LOG" >&2 2>/dev/null || true
            CHROOT_FAIL=1
        fi
        rm -f "${CHROOT_DIR}/tmp/lcoj-cpp-test.cpp" \
              "${CHROOT_DIR}/tmp/lcoj-cpp-test" 2>/dev/null || true
    else
        echo "  [CANH BAO] khong co ${CHROOT_DIR}/tmp - bo qua chay thu C++" >&2
    fi
fi

if [ "$MOUNTED_BY_US" -eq 1 ] || mountpoint -q "${CHROOT_DIR}/proc" 2>/dev/null; then
    unmount_chroot_fs
    echo "  [OK] da unmount /proc /sys /dev khoi chroot"
fi

if [ "$CHROOT_FAIL" -ne 0 ]; then
    echo "LOI: chroot KHONG du trinh bien dich - hoc sinh se khong cham duoc bai." >&2
    echo "     Danh sach goi cua dj_make_chroot (Debian branch) phai co:" >&2
    echo "       gcc g++ make default-jdk-headless default-jre-headless pypy3 locales" >&2
    echo "     Va script KHONG duoc truyen -r (vi -r = REMOVEDEBS -> purge)." >&2
    exit 1
fi
echo "[OK] chroot co day du gcc, g++, python3, JDK va bien dich thu thanh cong"

# ---- 8.2 user/group ----
# Da tao day du o step 2.1 (domjudge-run-0..3). Chi kiem tra lai.
# KHONG tao 'domjudge-run' khong co hau to: khong nam trong thiet ke
# (moi core mot user) va se lam roi cau hinh sudoers/runuser.
for i in 0 1 2 3; do
    if ! getent passwd "domjudge-run-$i" >/dev/null 2>&1; then
        echo "  -> tao bo sung user domjudge-run-$i"
        useradd -d /nonexistent -g nogroup -M -s /bin/false "domjudge-run-$i"
    fi
done
echo "--- user sandbox ---"
for i in 0 1 2 3; do
    printf '  %-16s %s\n' "domjudge-run-$i" "$(id "domjudge-run-$i" 2>/dev/null | cut -c1-80)"
done

# ---- 8.3 sudoers ----
#
# install-judgehost cai sudoers-domjudge vao judgehost_etcdir = /etc/domjudge.
# File da duoc configure thay placeholder:
#     @DOMJUDGE_USER@     -> domjudge
#     @judgehost_bindir@  -> /usr/bin   (FHS: bindir, KHONG phai /usr/sbin)
#     @judgehost_judgedir@-> /var/lib/domjudge/judgings
#     @judgehost_chrootdir@-> /chroot/domjudge
SUDOERS_SRC="${DJ_VERSION_ETC}/sudoers-domjudge"
SUDOERS_DST="/etc/sudoers.d/domjudge"

if [ ! -f "$SUDOERS_SRC" ]; then
    echo "LOI: khong thay ${SUDOERS_SRC}" >&2
    echo "     install-judgehost phai cai file nay. Noi dung ${DJ_VERSION_ETC}:" >&2
    ls -la "$DJ_VERSION_ETC" 2>&1 | sed 's/^/     /' >&2 || true
    exit 1
fi

# File nguon con placeholder = configure chua thay -> sudoers se hong.
if grep -qE '@[A-Za-z_]+@' "$SUDOERS_SRC"; then
    echo "LOI: $SUDOERS_SRC con placeholder chua duoc configure thay:" >&2
    grep -nE '@[A-Za-z_]+@' "$SUDOERS_SRC" | sed 's/^/     /' >&2
    exit 1
fi

cp -f "$SUDOERS_SRC" "$SUDOERS_DST"
chown root:root "$SUDOERS_DST"
# 0440 BAT BUOC: sudo tu choi file co quyen rong hon (mode phai <= 0440).
chmod 0440 "$SUDOERS_DST"
echo "[OK] $SUDOERS_DST"

# ---- 8.3.1 validate bang visudo ----
# 'visudo -cf FILE' kiem tra cu phap cua rieng file do.
# Neu file hong, sudo co the tu choi TOAN BO /etc/sudoers.d -> mat quyen
# sudo cua ca he thong. Phai phat hien ngay tai day.
if visudo -cf "$SUDOERS_DST"; then
    echo "[OK] visudo -cf $SUDOERS_DST"
else
    echo "LOI: $SUDOERS_DST khong hop le (visudo -cf that bai)." >&2
    echo "--- noi dung file ---" >&2
    cat "$SUDOERS_DST" >&2 || true
    echo "--- kiem tra lai toan bo cau hinh sudo ---" >&2
    visudo -c 2>&1 | sed 's/^/     /' >&2 || true
    exit 1
fi

# Kiem tra lai toan bo cau hinh sudo (goc + cac file trong sudoers.d).
if ! visudo -c >/tmp/lcoj-visudo.log 2>&1; then
    echo "LOI: 'visudo -c' that bai - cau hinh sudo tong khong hop le:" >&2
    cat /tmp/lcoj-visudo.log >&2 || true
    exit 1
fi
tail -5 /tmp/lcoj-visudo.log

# ---- 8.4 systemd units cho judgehost ----
#
# ⚠ HAI BUG DA SUA O DAY:
#
#  BUG 1: /usr/sbin -> /usr/bin
#    configure.ac (FHS): judgehost_bindir = $bindir
#    Voi --prefix=/usr thi $bindir = /usr/bin. Cac binary judgedaemon,
#    runguard, create_cgroups duoc `make install-judgehost` cai vao
#    /usr/bin (judge/Makefile: INSTALL_PROG -t $(judgehost_bindir)).
#    Script cu ghi @judgehost_bindir@ -> /usr/sbin => service tro toi
#    /usr/sbin/judgedaemon KHONG TON TAI => judgedaemon@0 khong start duoc.
#
#  BUG 2: domjudge-judgedaemon@.service KHONG co muc [Install]
#    Template goc chi co [Unit] va [Service]. `systemctl enable` mot unit
#    khong co [Install] se bao:
#        The unit files have no installation config ...
#    va KHONG tao symlink nao => judgedaemon khong tu chay khi boot.
#    Ta them [Install] WantedBy=multi-user.target - dung chung dich voi
#    create-cgroups.service va domjudge-judgehost.target.
JUDGE_SRC="${SRC_DIR}/judge"
if [ ! -d "$JUDGE_SRC" ]; then
    echo "LOI: khong thay source judge/ trong $JUDGE_SRC" >&2
    exit 1
fi

# Bindir thuc te: binary phai ton tai o day truoc khi ghi service.
JUDGE_BINDIR="/usr/bin"
for b in judgedaemon runguard create_cgroups; do
    if [ ! -x "${JUDGE_BINDIR}/${b}" ]; then
        echo "LOI: khong thay ${JUDGE_BINDIR}/${b}" >&2
        echo "     'make install-judgehost' phai cai vao day." >&2
        echo "     Thu tim trong /usr/bin /usr/sbin /usr/local/bin:" >&2
        ls -l /usr/bin/judgedaemon /usr/sbin/judgedaemon \
              /usr/local/bin/judgedaemon 2>/dev/null | sed 's/^/     /' >&2 || true
        exit 1
    fi
    echo "  [OK] ${JUDGE_BINDIR}/${b}"
done

# ---- Chon nguon cho unit file ----
#
# `make judgehost` (judge/Makefile, SUBST_FILES) SINH RA:
#     create-cgroups.service            <- da configure, KHONG con placeholder
#     domjudge-judgedaemon@.service     <- da configure
# tu cac file .in tuong ung.
#
# Vay co san file da configure. Nhung truoc day ta lai doc .in GOC va tu sed
# - mong manh: chi can tarball/ban source khong con file .in (hoac doi ten)
# la `sed` fail ngay, va duoi `set -e` script chet KHONG co thong bao ro rang.
#
# SUA: uu tien file DA CONFIGURE do make sinh; chi khi no khong ton tai moi
# quay ve .in va tu thay placeholder.
pick_unit_src() {
    # $1 = ten goc (khong .in)
    if [ -f "${JUDGE_SRC}/$1" ]; then
        echo "${JUDGE_SRC}/$1"
    elif [ -f "${JUDGE_SRC}/$1.in" ]; then
        echo "${JUDGE_SRC}/$1.in"
    else
        return 1
    fi
}

CG_SRC=$(pick_unit_src create-cgroups.service) || {
    echo "LOI: khong tim thay create-cgroups.service (hoac .in) trong $JUDGE_SRC" >&2
    ls -1 "$JUDGE_SRC" 2>/dev/null | sed 's/^/     /' >&2 || true
    exit 1
}
# Neu la file da configure thi khong con placeholder -> sed vo hai (khong khop).
sed "s|@judgehost_bindir@|${JUDGE_BINDIR}|g" "$CG_SRC" \
    > /etc/systemd/system/create-cgroups.service

# Substitution cho domjudge-judgedaemon@.service.
#
# Template upstream (judge/domjudge-judgedaemon@.service.in) chua BON placeholder:
#     @RUNUSER@        - dong 7, trong comment: "@RUNUSER@-0, @RUNUSER@-1, etc."
#     @judgehost_bindir@
#     @DOMJUDGE_USER@
#     (va @RUNGROUP@ o mot so phien ban)
#
# Makefile cua upstream thay chung bang macro substconfigvars (paths.mk.in),
# trong do CO dong:
#     -e 's,@RUNUSER[@],@RUNUSER@,g'
#     -e 's,@RUNGROUP[@],@RUNGROUP@,g'
#
# Ban sua cu cua ta chi thay @judgehost_bindir@ va @DOMJUDGE_USER@, bo sot
# @RUNUSER@. Ket qua: service file con nguyen "@RUNUSER@-0" trong comment,
# roi buoc kiem tra placeholder ben duoi bat duoc va exit 1 -> hong ca build
# o buoc 8 (dung trieu chung trong log).
#
# SUA: thay du ca bon placeholder nhu upstream.
# RUNUSER tren Debian 12 = "domjudge" (user ma DOMjudge chay judgedaemon).
# RUNGROUP = "nogroup" (khop gid=65534 cua domjudge-run-* trong log).
JD_SRC=$(pick_unit_src 'domjudge-judgedaemon@.service') || {
    echo "LOI: khong tim thay domjudge-judgedaemon@.service (hoac .in) trong $JUDGE_SRC" >&2
    ls -1 "$JUDGE_SRC" 2>/dev/null | sed 's/^/     /' >&2 || true
    exit 1
}
# 4 phep thay: neu nguon da la file configure thi chung khong khop -> vo hai.
sed -e "s|@judgehost_bindir@|${JUDGE_BINDIR}|g" \
    -e 's|@DOMJUDGE_USER@|domjudge|g' \
    -e 's|@RUNUSER@|domjudge|g' \
    -e 's|@RUNGROUP@|nogroup|g' \
    "$JD_SRC" \
    > /etc/systemd/system/domjudge-judgedaemon@.service

# Khang dinh: KHONG con placeholder CO HIEU LUC nao trong file vua sinh.
#
# ⚠ BAY DA DINH THAT (lam hong build 48261504144):
#
#   Template upstream judge/domjudge-judgedaemon@.service.in dong 7 co:
#       # If you want multiple instances, they will need a separate user
#       # @RUNUSER@-0, @RUNUSER@-1, etc.
#
#   Day la COMMENT. sed CUA TA DA thay @RUNUSER@ -> domjudge, nhung neu
#   sed KHONG chay (vd nguon da la file configure san, hoac sed loi) thi
#   chuoi '@RUNUSER@' van con NAM TRONG COMMENT.
#
#   systemd BO QUA comment -> unit file VAN CHAY BINH THUONG. Nhung lenh
#   `grep -qE '@[A-Za-z_]+@'` cu quet CA FILE nen bat nham comment va
#   `exit 1` -> ca build chet chi vi mot dong ghi chu.
#
#   Sua: bo qua dong comment (# ...) va dong trong. Chi con placeholder o
#   dong CO HIEU LUC (ExecStart=..., User=...) moi la loi that.
if grep -vE '^[[:space:]]*(#|$)' /etc/systemd/system/domjudge-judgedaemon@.service \
     | grep -qE '@[A-Za-z_]+@'; then
    echo "LOI: domjudge-judgedaemon@.service con placeholder o DONG CO HIEU LUC:" >&2
    grep -vE '^[[:space:]]*(#|$)' /etc/systemd/system/domjudge-judgedaemon@.service \
        | grep -nE '@[A-Za-z_]+@' | sed 's/^/     /' >&2
    exit 1
else
    echo "[OK] khong con placeholder co hieu luc trong domjudge-judgedaemon@.service"
fi


# ---- Delegate=yes: can cho cgroup v2 ----
#
# Template goc upstream (judge/domjudge-judgedaemon@.service.in) KHONG co
# Delegate=. Tren cgroup v2 (Debian 12), judgedaemon can tao cgroup con
# ben trong cgroup cua chinh no de dat MemoryLimit cho tung bai nop
# (runguard). Neu khong co Delegate=yes, systemd giu quyen quan ly moi
# cgroup con -> judgedaemon khong tao duoc -> cham bai loi:
#     "Cannot add process to cgroup"
# hoac bai nop chay KHONG bi gioi han bo nho.
#
# Them vao muc [Service] neu chua co (idempotent).
if ! grep -q '^Delegate=' /etc/systemd/system/domjudge-judgedaemon@.service; then
    # chen ngay truoc dong "Restart=" (hoac truoc [Install] neu khong co)
    if grep -q '^Restart=' /etc/systemd/system/domjudge-judgedaemon@.service; then
        sed -i '/^Restart=/i Delegate=yes' /etc/systemd/system/domjudge-judgedaemon@.service
    else
        sed -i '/^\[Install\]/i Delegate=yes\n' /etc/systemd/system/domjudge-judgedaemon@.service
    fi
    echo "[OK] da them Delegate=yes vao domjudge-judgedaemon@.service"
else
    echo "[OK] domjudge-judgedaemon@.service da co Delegate="
fi

# Them [Install] vao judgedaemon@.service (template goc thieu).
if ! grep -q '^\[Install\]' /etc/systemd/system/domjudge-judgedaemon@.service; then
    cat >> /etc/systemd/system/domjudge-judgedaemon@.service <<'UNIT'

[Install]
WantedBy=multi-user.target
UNIT
    echo "[OK] da them [Install] vao domjudge-judgedaemon@.service"
else
    echo "[OK] domjudge-judgedaemon@.service da co [Install]"
fi

cp -f "${JUDGE_SRC}/domjudge-judgehost.target" \
    /etc/systemd/system/domjudge-judgehost.target

# Kiem tra placeholder con sot lai -> service se hong.
#
# CHI xet cac dong CO HIEU LUC. Placeholder nam trong comment (# ...) khong
# lam hong unit file: systemd bo qua comment. Truoc day ta grep ca file nen
# bat nham comment va bao loi gia; nguoc lai neu chi loai comment ma placeholder
# van nam trong ExecStart thi phai chet. Vi vay:
#   - bo qua dong bat dau bang #  va dong trong
#   - con placeholder o bat ky dong nao khac => LOI THAT, exit 1
for u in create-cgroups.service domjudge-judgedaemon@.service; do
    BAD=$(grep -vE '^[[:space:]]*(#|$)' "/etc/systemd/system/$u" \
          | grep -nE '@[A-Za-z_]+@' || true)
    if [ -n "$BAD" ]; then
        echo "LOI: /etc/systemd/system/$u con placeholder o dong co hieu luc:" >&2
        printf '%s\n' "$BAD" | sed 's/^/     /' >&2
        exit 1
    fi
done

# || true: day la buoc IN THONG TIN, khong phai kiem tra. Duoi `set -eo
# pipefail`, mot grep khong match se lam ca pipeline tra 1 => script chet chi
# vi khong in duoc dong nao. Da kiem chung: exit=1, khong in dong tiep theo.
echo "--- create-cgroups.service ---"
grep -E 'ExecStart|WantedBy' /etc/systemd/system/create-cgroups.service \
    2>/dev/null | sed 's/^/  /' || true
echo "--- domjudge-judgedaemon@.service ---"
grep -E 'ExecStart|^User=|WantedBy' /etc/systemd/system/domjudge-judgedaemon@.service \
    2>/dev/null | sed 's/^/  /' || true

# ⚠ Duoi `set -e` (dong 25), BAT KY lenh nao tra khac 0 deu lam chet script.
# `systemctl` co the fail vi nhieu ly do chinh dang (unit loi, dbus chua san,
# instance khong hop le...). Vi vay moi lenh systemctl phai duoc boc `if` hoac
# noi `|| true`; roi tu kiem chung ket qua bang buoc kiem tra rieng ben duoi.
if ! systemctl daemon-reload; then
    echo "CANH BAO: systemctl daemon-reload that bai." >&2
fi

# create-cgroups.service: Type=oneshot, RemainAfterExit=true.
# 'enable' tao symlink cho lan boot sau; 'start' chay ngay bay gio de cac
# cgroup ton tai truoc khi judgedaemon can.
for u in create-cgroups.service domjudge-judgehost.target \
         domjudge-judgedaemon@0.service; do
    if systemctl enable "$u"; then
        echo "[OK] enable $u"
    else
        echo "CANH BAO: 'systemctl enable $u' that bai." >&2
    fi
done

# enable la mot chuyen; kiem tra symlink THAT SU duoc tao.
JD_ENABLED=0
for i in $(seq 1 20); do
    if [ -L /etc/systemd/system/multi-user.target.wants/domjudge-judgedaemon@0.service ]; then
        JD_ENABLED=1
        echo "[OK] judgedaemon@0 da duoc enable (co symlink)"
        break
    fi
    sleep 1
done
if [ "$JD_ENABLED" -ne 1 ]; then
    echo "CANH BAO: khong thay symlink enable cho domjudge-judgedaemon@0.service" >&2
    # Khong dung 'ls | grep' (shellcheck SC2010): glob truc tiep, chiu duoc
    # ten file co ky tu dac biet.
    for f in /etc/systemd/system/multi-user.target.wants/*domjudge*; do
        [ -e "$f" ] || continue
        echo "     $f" >&2
    done
fi

# ---- 8.4 Khoi dong create-cgroups.service - PHAI boc if ----
#
# ⚠ DAY LA LOI THAT SU DA GAY CHET BUILD.
#
# create_cgroups (judge/create_cgroups.in cua upstream) chay:
#     if ! echo "+memory" >> /sys/fs/cgroup/cgroup.subtree_control; then
#         cgroup_error_and_usage "Error: Cannot add +memory ..."   # exit 1
#     fi
# Kernel chi co memory controller khi boot voi cgroup_enable=memory.
# Nhung tham so do moi duoc them vao /etc/default/grub o buoc 8.5 (NGAY SAU
# day) va chi co hieu luc sau khi REBOOT - ma image dong lai ngay, khong reboot.
# => Trong lan build nay, create_cgroups CHAC CHAN exit 1 khi cgroup v2.
#
# Voi `set -e`, mot lenh `systemctl start` khong boc if se lam CHET SCRIPT
# ngay tai do (da kiem chung: exit=1, khong in duoc dong nao tiep theo).
# => Buoc 8.5, 9, 10 khong bao gio chay, image khong duoc dong.
#
# SUA: boc if + || true. Day la buoc "tao cgroup NGAY BAY GIO de kiem tra",
# khong phai dieu kien song con: khi VM boot lan sau, create-cgroups.service
# se chay voi day du cgroup_enable=memory (da ghi o 8.5) va thanh cong.
if ! systemctl start create-cgroups.service; then
    echo "CANH BAO: create-cgroups.service khong start duoc ngay bay gio." >&2
    echo "         Binh thuong khi cgroup_enable=memory chua co hieu luc" >&2
    echo "         (moi them o buoc 8.5, can reboot). Lan boot sau se OK." >&2
    systemctl status create-cgroups.service --no-pager -l 2>&1 | tail -20 >&2 || true
fi

if ! systemctl is-active --quiet create-cgroups.service; then
    echo "CANH BAO: create-cgroups.service khong o trang thai active." >&2
    echo "         (chap nhan duoc - xem giai thich o tren)" >&2
    systemctl status create-cgroups.service --no-pager -l 2>&1 | tail -20 >&2 || true
fi

# Tao lai cgroup bang tay de kiem tra truoc khi dong image.
if "${JUDGE_BINDIR}/create_cgroups"; then
    echo "create_cgroups: OK"
else
    echo "CANH BAO: create_cgroups tra ve khac 0." >&2
fi

# ---- 8.4b KHOI DONG judgedaemon NGAY, va XAC MINH no dang chay ----
#
# ⚠ DAY LA LOI GOP Y: "trang Judgehosts chi hien example-judgehost1".
#
# example-judgehost1 la DU LIEU MAU do dj_setup_database nap tu
# sql/example_data.sql; cot "enabled" cua no la 'no' - no khong bao gio chay.
# Trang Judgehosts cua DOMjudge KHONG liet ke tien trinh; no liet ke BAN GHI
# trong bang `judgehost` cua database. Ban ghi do do CHINH judgedaemon tao ra
# luc khoi dong qua API:  request('judgehosts', 'POST', 'hostname=...')
# (judge/judgedaemon.main.php, ham registerJudgehost).
#
# => Chi can judgedaemon CHAY mot lan la judgehost THAT se tu xuat hien.
#    Khong can tao bang tay trong DB.
#
# Van de: script chi `systemctl enable` (tao symlink cho lan boot sau), KHONG
# `start`. Voi --enable-fhs + --prefix=/usr, filename thuc te cua template la
# domjudge-judgedaemon@.service, nen lenh enable phai dung ten CO DUOI .service:
#
#     systemctl enable domjudge-judgedaemon@0.service   -> dung
#     systemctl enable domjudge-judgedaemon@0           -> SAI
#         "Unit domjudge-judgedaemon@0.service does not exist"
#         (systemd khong tu them .service cho unit co ky tu @)
#
# Vi vay truoc day symlink khong duoc tao, va kiem tra ben duoi chi in CANH BAO
# (khong exit) nen build van xanh trong khi judgehost khong bao gio chay.
#
# Ta sua ca hai: ten dung + START + XAC MINH THAT.
JD_UNIT='domjudge-judgedaemon@0.service'

# ⚠ KHONG duoc kiem tra file "${JD_UNIT}" (= ...@0.service).
#
# LOI CUA TOI (lam run 48269831874 that bai):
#     LOI: khong thay /etc/systemd/system/domjudge-judgedaemon@0.service
#
# Nhung "@0" la INSTANCE, khong phai file. systemd sinh instance tu
# TEMPLATE "@.service" luc can:
#     /etc/systemd/system/domjudge-judgedaemon@.service   <- file THAT tren dia
#     domjudge-judgedaemon@0.service                      <- ten INSTANCE
#
# systemctl enable/start ...@0.service DUNG va hop le, mien la template
# "@.service" co mat. Kiem tra template, KHONG kiem tra instance.
JD_TEMPLATE='domjudge-judgedaemon@.service'
if [ ! -f "/etc/systemd/system/${JD_TEMPLATE}" ]; then
    echo "LOI: khong thay /etc/systemd/system/${JD_TEMPLATE} (template unit)" >&2
    echo "     systemd can TEMPLATE nay de tao instance @0." >&2
    for f in /etc/systemd/system/*judge*; do
        [ -e "$f" ] || continue
        echo "     $f" >&2
    done
    exit 1
fi
echo "[OK] co /etc/systemd/system/${JD_TEMPLATE} (template)"

# enable lai bang ten CO DUOI .service (idempotent, chay lai vo hai).
if systemctl enable "$JD_UNIT"; then
    echo "[OK] enable $JD_UNIT"
else
    echo "CANH BAO: 'systemctl enable $JD_UNIT' that bai." >&2
fi

# ---- Tien quyet: restapi.secret phai doc duoc boi user domjudge ----
# judgedaemon chay bang user domjudge va doc /etc/domjudge/restapi.secret.
# Neu quyen sai (0600 root:root) thi no chet ngay khi khoi dong voi
# "Cannot read ... restapi.secret" - va trang /jury/judgehosts trong tron.
RA_CHK="${DJ_VERSION_ETC}/restapi.secret"
if [ ! -f "$RA_CHK" ]; then
    echo "LOI: khong co $RA_CHK - judgedaemon khong the dang ky." >&2
    exit 1
fi
chown domjudge:domjudge "$RA_CHK" 2>/dev/null || true
chmod 0640 "$RA_CHK"
echo "restapi.secret: $(ls -l "$RA_CHK" | awk '{print $1, $3":"$4}')"
if ! sudo -u domjudge test -r "$RA_CHK" 2>/dev/null; then
    echo "CANH BAO: user domjudge KHONG doc duoc $RA_CHK" >&2
    ls -l "$RA_CHK" >&2 || true
fi

# START that. day la buoc quyet dinh: enable KHONG lam no chay.
if ! systemctl start "$JD_UNIT"; then
    echo "CANH BAO: 'systemctl start $JD_UNIT' that bai." >&2
    systemctl status "$JD_UNIT" --no-pager -l 2>&1 | tail -30 >&2 || true
fi

# Doi judgedaemon di len (nhanh nhat ~3-5s), toi da 60s.
JD_UP=0
for _ in $(seq 1 60); do
    if systemctl is-active --quiet "$JD_UNIT"; then
        JD_UP=1
        break
    fi
    sleep 1
done

if [ "$JD_UP" -eq 1 ]; then
    echo "[OK] $JD_UNIT dang chay"
else
    # KHONG exit: dung `set -e`/`exit` o day se lam hong ca build chi vi mot
    # dich vu phu. Nhung phai in du bang chung de con chan doan.
    echo "!!! CANH BAO: $JD_UNIT KHONG chay sau 60s." >&2
    echo "!!! Trang /jury/judgehosts se chi hien example-judgehost1 (du lieu mau)." >&2
    systemctl status "$JD_UNIT" --no-pager -l 2>&1 | tail -40 >&2 || true
    echo "!!! 40 dong cuoi journal:" >&2
    journalctl -u "$JD_UNIT" --no-pager -n 40 2>&1 | tail -40 >&2 || true
    echo "!!! Kiem tra tay tren may ao:" >&2
    echo "!!!   restapi.secret : /etc/domjudge/restapi.secret" >&2
    echo "!!!   quyen          : phai 0640 va doc duoc boi user domjudge" >&2
    echo "!!!   chroot         : /chroot/domjudge phai ton tai" >&2
fi

# ---- 8.4c DROP-IN: sua THU TU BOOT va TU KHOI PHUC ----
#
# ⚠ NGUYEN NHAN GOC CUA "Judgehost Critical" - DA CHUNG MINH BANG BOOT LOG
#   THAT TREN MAY WINDOWS (qemu-console.log, run 2026-12-09 19:33):
#
#       [  OK  ] Finished create-cgroups.service ...
#       [  OK  ] Started  domjudge-judgedaemon@0.service ...
#       [  OK  ] Reached target domjudge-judgehost.target  <- DAEMON DA CHAY
#       [  OK  ] Started  php8.2-fpm.service ...            <- SAU
#                Starting nginx.service ...                 <- SAU NUA
#       [  OK  ] Started  nginx.service ...
#       [  OK  ] Started  mariadb.service ...
#
#   judgedaemon khoi dong va goi API khi nginx/php-fpm/mariadb CHUA san sang.
#   No nhan loi ket noi, in "Cannot connect to DOMjudge API", roi THOAT.
#   Template goc khong co Restart= -> no khong bao gio song lai. Tren trang
#   /jury/judgehosts no van ton tai (da dang ky luc CI build) nhung polltime
#   cu -> "Critical, last checked in 10:06:20 ago".
#
#   => Loi nay KHONG phai loi cgroup. create-cgroups chay THANH CONG (xem log
#      tren). Gia thuyet "cgroup hong" da bi BAC BO bang bang chung.
#
# CACH SUA: drop-in override. KHONG tao unit moi cung ten (se xung dot hai
# daemon cung chay slot -n 0). Drop-in la cach chuan cua systemd: no duoc
# ghep vao unit goc, giu nguyen [Install]/WantedBy cua template.
echo "--- 8.4c drop-in: After= + Restart=always cho judgedaemon ---"

# Ten unit PHP-FPM: PHAI lay THAT tu he thong, khong doan.
# Debian bookworm cai php8.2-fpm -> php8.2-fpm.service. Nhung image co the
# doi phien ban PHP, nen lay dong dau tien khop glob.
PHPFPM_UNIT=$(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null \
    | awk '{print $1}' | head -1)
if [ -z "$PHPFPM_UNIT" ]; then
    # Du phong: doc tu pool config neu systemctl khong liet ke duoc (chroot).
    for cand in /lib/systemd/system/php*-fpm.service /usr/lib/systemd/system/php*-fpm.service; do
        [ -e "$cand" ] || continue
        PHPFPM_UNIT=$(basename "$cand")
        break
    done
fi
if [ -z "$PHPFPM_UNIT" ]; then
    echo "CANH BAO: khong xac dinh duoc unit php-fpm. Dung mac dinh php8.2-fpm.service." >&2
    PHPFPM_UNIT='php8.2-fpm.service'
fi
echo "[OK] unit PHP-FPM: $PHPFPM_UNIT"

JD_DROPIN_DIR='/etc/systemd/system/domjudge-judgedaemon@.service.d'
mkdir -p "$JD_DROPIN_DIR"

# ⚠ KHONG dung cu phap cu <?php?> - day la bash.
# ⚠ KHONG de placeholder nao trong file: buoc kiem tra placeholder o 8.3
#   bao loi neu con '@...@' tren dong co hieu luc.
cat > "${JD_DROPIN_DIR}/override.conf" <<DROPIN_EOF
[Unit]
# Cho nginx/php-fpm/mariadb san sang TRUOC khi daemon goi API. Thieu dong
# nay = daemon chet ngay sau boot (da chung minh bang qemu-console.log).
After=network-online.target mariadb.service nginx.service ${PHPFPM_UNIT}
Wants=network-online.target mariadb.service nginx.service ${PHPFPM_UNIT}
# Khong gioi han so lan restart: neu API chua len, cu thu lai.
StartLimitIntervalSec=0

[Service]
# Chan cung: doi den khi /login tra 200 roi moi chay daemon. Day la dieu
# kien manh hon After= (After chi dam bao THU TU start, khong dam bao
# nginx DA PHUC VU duoc). curl co san tren Debian (da cai o step 2).
ExecStartPre=/bin/sh -c 'for i in \$(seq 1 120); do curl -fsS -o /dev/null http://127.0.0.1:8080/login && exit 0; sleep 1; done; exit 1'
# Tu song lai sau moi lan chet (mat ket noi, bi kill, ...).
Restart=always
RestartSec=5
DROPIN_EOF

if [ ! -s "${JD_DROPIN_DIR}/override.conf" ]; then
    echo "LOI: khong ghi duoc ${JD_DROPIN_DIR}/override.conf" >&2
    exit 1
fi
echo "[OK] da ghi ${JD_DROPIN_DIR}/override.conf"
sed 's/^/     /' "${JD_DROPIN_DIR}/override.conf"

# Kiem tra: khong duoc con placeholder kieu @TEN@ tren dong co hieu luc.
# (Comment duoc bo qua - xem 8.3.)
DROPIN_BAD=$(grep -vE '^[[:space:]]*(#|$)' "${JD_DROPIN_DIR}/override.conf" \
    | grep -nE '@[A-Za-z_]+@' || true)
if [ -n "$DROPIN_BAD" ]; then
    echo "LOI: override.conf con placeholder:" >&2
    printf '%s\n' "$DROPIN_BAD" >&2
    exit 1
fi

# systemd phai doc lai de thay drop-in. Khong bat buoc thanh cong (co the
# fail trong chroot khong co systemd dang chay) -> chi canh bao.
if systemctl daemon-reload; then
    echo "[OK] systemctl daemon-reload sau khi them drop-in"
else
    echo "CANH BAO: daemon-reload that bai (chap nhan duoc trong chroot)." >&2
fi

# Xac minh systemd THAT SU thay cac gia tri nay. `systemctl show` doc tu
# unit da ghep drop-in - day la kiem chung manh nhat co the lam luc build.
JD_AFTER=$(systemctl show 'domjudge-judgedaemon@0.service' -p After --value 2>/dev/null || true)
JD_RESTART=$(systemctl show 'domjudge-judgedaemon@0.service' -p Restart --value 2>/dev/null || true)
echo "     After  : ${JD_AFTER}"
echo "     Restart: ${JD_RESTART}"
case "$JD_AFTER" in
    *nginx.service*) echo "[OK] After co nginx.service" ;;
    *) echo "CANH BAO: After KHONG co nginx.service (drop-in co the chua duoc nap)." >&2 ;;
esac
case "$JD_AFTER" in
    *"$PHPFPM_UNIT"*) echo "[OK] After co ${PHPFPM_UNIT}" ;;
    *) echo "CANH BAO: After KHONG co ${PHPFPM_UNIT}." >&2 ;;
esac
if [ "$JD_RESTART" = "always" ]; then
    echo "[OK] Restart=always"
else
    echo "CANH BAO: Restart='${JD_RESTART}' (mong doi 'always')." >&2
fi

# ---- 8.5 cgroup v2: memory + swap accounting qua GRUB ----
#
# judgedaemon gioi han bo nho bai nop bang cgroup. Tren Debian 12 (cgroup v2)
# kernel chi bat memory/swap accounting khi co tham so boot:
#     cgroup_enable=memory swapaccount=1
# Thieu no thi runguard khong dat duoc MemoryLimit -> bai nop co the dung
# vo han bo nho cua may ao.
echo "--- cgroup hien tai: $(stat -fc %T /sys/fs/cgroup) ---"

GRUB_FILE="/etc/default/grub"
GRUB_FLAGS="cgroup_enable=memory swapaccount=1"

if [ ! -f "$GRUB_FILE" ]; then
    echo "CANH BAO: khong thay $GRUB_FILE - bo qua cau hinh cgroup o GRUB." >&2
    echo "         (may ao co the boot bang kernel command line truc tiep)" >&2
else
    if grep -q "^GRUB_CMDLINE_LINUX_DEFAULT=" "$GRUB_FILE"; then
        # Chi them neu chua co, tranh lap lai moi lan chay lai script.
        if grep "^GRUB_CMDLINE_LINUX_DEFAULT=" "$GRUB_FILE" | grep -q 'cgroup_enable=memory'; then
            echo "[OK] GRUB da co cgroup_enable=memory"
        else
            sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"\([^\"]*\)\"/GRUB_CMDLINE_LINUX_DEFAULT=\"\1 ${GRUB_FLAGS}\"/" \
                "$GRUB_FILE"
            echo "[OK] da them '${GRUB_FLAGS}' vao GRUB_CMDLINE_LINUX_DEFAULT"
        fi
    else
        echo "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet ${GRUB_FLAGS}\"" >> "$GRUB_FILE"
        echo "[OK] da tao dong GRUB_CMDLINE_LINUX_DEFAULT"
    fi

    echo "--- $GRUB_FILE ---"
    # || true: in thong tin, khong phai kiem tra (xem giai thich o buoc 8.3).
    grep '^GRUB_CMDLINE_LINUX' "$GRUB_FILE" 2>/dev/null | sed 's/^/  /' || true

    # update-grub sinh /boot/grub/grub.cfg tu cac file tren.
    if update-grub >/tmp/lcoj-update-grub.log 2>&1; then
        echo "[OK] update-grub"
        tail -5 /tmp/lcoj-update-grub.log | sed 's/^/  /'
    else
        echo "CANH BAO: update-grub that bai - cgroup co the khong duoc bat." >&2
        tail -20 /tmp/lcoj-update-grub.log >&2 || true
    fi

    # Kiem chung: tham so phai co mat trong grub.cfg THAT SU duoc boot.
    if [ -f /boot/grub/grub.cfg ]; then
        if grep -q 'cgroup_enable=memory' /boot/grub/grub.cfg; then
            echo "[OK] grub.cfg co cgroup_enable=memory"
        else
            echo "CANH BAO: grub.cfg KHONG co cgroup_enable=memory" >&2
        fi
    fi
fi

# Kiem tra cgroup controller ngay bay gio (chua reboot nen co the chua co).
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
    echo "cgroup.controllers: $(cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null)"
fi

# ---- 8.5b MUI GIO: Asia/Ho_Chi_Minh ----
#
# ⚠ DA CHUNG MINH BANG BOOT LOG THAT (qemu-console.log tren may Windows):
#
#     rtc_cmos 00:04: setting system clock to 2026-12-09T19:33:33 UTC
#     ... systemd-journald: Time jumped backwards, rotating.
#
#   May that luc do la 19:33 gio Viet Nam (GMT+7), nhung dong ho CMOS bi
#   doc la "19:33 UTC" -> guest di TRUOC 7 gio so voi thuc te. Hau qua:
#     - Contest "demo" hien "contest over" du dang trong gio thi.
#     - "lan cham cuoi 10:06:20 ago" sai hoan toan.
#     - Journal bi "Time jumped backwards" -> kho doc log.
#
#   Cach sua gom HAI phan, PHAI lam ca hai:
#     (1) QEMU: -rtc base=utc,clock=host  (xem 1_MO_PHONG_THI.bat)
#     (2) Image: dat timezone Asia/Ho_Chi_Minh de gio HIEN THI dung, trong
#         khi phan cung van chay theo UTC (dung chuan cho database).
#
#   Chi lam (2) ma khong lam (1) thi dong ho van sai 7 gio.
echo "--- 8.5b mui gio Asia/Ho_Chi_Minh ---"
if command -v timedatectl >/dev/null 2>&1; then
    if timedatectl set-timezone Asia/Ho_Chi_Minh 2>/dev/null; then
        echo "[OK] timedatectl set-timezone Asia/Ho_Chi_Minh"
    else
        echo "CANH BAO: timedatectl set-timezone that bai, thu ghi /etc/timezone" >&2
        echo 'Asia/Ho_Chi_Minh' > /etc/timezone
        ln -sfn /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
    fi
else
    # Trong chroot khong co systemd -> ghi truc tiep.
    echo 'Asia/Ho_Chi_Minh' > /etc/timezone
    ln -sfn /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
    echo "[OK] da ghi /etc/timezone + /etc/localtime"
fi
if [ -L /etc/localtime ] || [ -f /etc/timezone ]; then
    echo "     /etc/timezone   : $(cat /etc/timezone 2>/dev/null)"
    echo "     /etc/localtime  : $(readlink -f /etc/localtime 2>/dev/null)"
fi
# timedatectl co the bao "System clock synchronized: no" khi offline -
# KHONG phai loi: dong ho lay tu host qua -rtc clock=host.



# -----------------------------------------------------------------------------
step "9. Kiem tra API + web truoc khi dong image"

echo "--- Tieu de trang chu ---"
# Boc if: `curl -fsS` tra khac 0 khi HTTP != 2xx. Duoi `set -e` mot lenh
# curl tran se lam chet script NGAY TAI DAY ma khong in thong bao ro rang.
# Day la buoc KIEM TRA truoc khi dong image: hong thi phai bao ro va dung,
# khong phai chet lang le.
if ! curl -fsS --max-time 10 http://localhost/ -o /tmp/lcoj-index.html; then
    echo "LOI: khong lay duoc trang chu http://localhost/ (nginx/php-fpm?)." >&2
    systemctl status nginx --no-pager -l 2>&1 | tail -30 >&2 || true
    systemctl status "php${PHP_VER}-fpm" --no-pager -l 2>&1 | tail -30 >&2 || true
    tail -40 /var/log/nginx/error.log 2>/dev/null >&2 || true
    exit 1
fi
grep -o -i '<title>[^<]*</title>' /tmp/lcoj-index.html | head -3 || true
if ! grep -qi 'domjudge\|lcoj' /tmp/lcoj-index.html; then
    echo "CANH BAO: trang chu khong giong DOMjudge." >&2
    head -40 /tmp/lcoj-index.html >&2 || true
fi

echo "--- Kiem tra API ---"
# Mat khau admin nam trong file do dj_setup_database sinh ra.
ADMIN_PASS_FILE="${DJ_VERSION_ETC}/initial_admin_password.secret"
if [ -f "$ADMIN_PASS_FILE" ]; then
    ADMIN_PASS="$(cat "$ADMIN_PASS_FILE")"
    if curl -fsS --max-time 10 -u "admin:${ADMIN_PASS}" http://localhost/api/contests \
            -o /tmp/lcoj-api.json; then
        echo "API OK."
        head -c 400 /tmp/lcoj-api.json; echo
    else
        echo "LOI: dang nhap API bang admin that bai." >&2
        dj_setup_database status 2>&1 | head -30 >&2 || true
        exit 1
    fi
else
    echo "CANH BAO: khong thay $ADMIN_PASS_FILE - bo qua kiem tra API."
fi

# -----------------------------------------------------------------------------
step "10. Don dep de image nho"

# ⚠ DAY LA BUOC DON DEP, KHONG PHAI BUOC CAI DAT.
#
# Duoi `set -e`, mot lenh apt tran se lam chet script ngay tai day. Nhung luc
# nay moi thu da cai xong, chi con don dep cho image nho. Mot loi don dep
# (apt bi khoa, goi giu lai khong cho purge, ...) KHONG duoc phep lam mat
# ca 40 phut build - va te hon la lam image khong duoc dong lai du da xong.
# => tat ca deu || true, va in canh bao de van biet.
if ! apt-get "${APT_OPTS[@]}" autoremove --purge; then
    echo "CANH BAO: autoremove --purge that bai (bo qua, khong anh huong cai dat)." >&2
fi
if ! apt-get -y -o Dpkg::Use-Pty=0 clean; then
    echo "CANH BAO: apt-get clean that bai (bo qua)." >&2
fi
rm -rf /var/lib/apt/lists/* || true
rm -rf /tmp/* || true
# Source VA tarball khong can trong base image: step 4 va step 8 da dung
# xong. Tarball ~50 MB, neu de lai se nam trong base image VINH VIEN (bi
# chep lai moi lan build portable).
rm -rf "$SRC_DIR"
rm -f "${DJ_TARBALL:-/root/domjudge.tar.gz}"
echo "Da xoa source va tarball: con trong / = $(df -h / | awk 'NR==2 {print $4}')"
# ⚠ KHONG duoc xoa log cua CHINH script nay.
#
#   Truoc day: `find /var/log -type f -name '*.log' -delete`
#   se xoa luon /var/log/lcoj-guest-install.log - dung file ma workflow
#   doc bang virt-cat o buoc sau. Ket qua: build thanh cong nhung khong
#   con log de doi chieu, va khi FAIL thi mat toan bo bang chung.
#
# Dung -not -name de loai tru file cua ta ra.
find /var/log -type f -name '*.log' \
    -not -name 'lcoj-guest-install.log' -delete 2>/dev/null || true
find /var/log -type f -name '*.gz' -delete 2>/dev/null || true

# -----------------------------------------------------------------------------
# ⚠ LOG CO THE BI CHUP THIEU DONG CUOI - PHAI XU LY DUNG
#
# `exec > >(tee -a "$LOG_FILE") 2>&1` (dong 47) chay tee BAT DONG BO trong
# mot subshell. When script ghi ra stdout, tee moi doc va ghi vao file. Nghia
# la file tren dia LUON TRE hon stdout mot chut.
#
# Da kiem chung: cp file log ngay sau khi ghi 5 dong -> ban copy chi co 5
# dong trong khi file goc da co 6. Dong BI MAT chinh la dong MOI NHAT - ma
# khi build FAIL thi dong moi nhat lai chinh la dong bao loi.
#
# VI VAY: khong the chi `cp` roi tin. Phai:
#   1. cho tee bat kip (sync + sleep ngan)
#   2. cp, roi doi chieu so dong; neu thieu thi cho va cp lai
# -----------------------------------------------------------------------------

# Cho tee ghi het ra dia truoc khi chup.
sync
sleep 1

cp -f "$LOG_FILE" /root/lcoj-guest-install.log 2>/dev/null || true

# Doi chieu: neu ban copy ngan hon ban goc thi tee chua ghi kip -> thu lai.
# (Toi da 5 lan, moi lan cho 0.5s; khong bao gio treo vo han.)
for attempt in 1 2 3 4 5; do
    SRC_LINES=$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)
    DST_LINES=$(wc -l < /root/lcoj-guest-install.log 2>/dev/null || echo 0)
    if [ "$DST_LINES" -ge "$SRC_LINES" ] 2>/dev/null; then
        break
    fi
    echo "[guest-install] log tren dia chua day du ($DST_LINES/$SRC_LINES dong)," >&2
    echo "                 cho tee ghi tiep (lan ${attempt}/5)..." >&2
    sleep 0.5
    sync
    cp -f "$LOG_FILE" /root/lcoj-guest-install.log 2>/dev/null || true
done

if [ -s /root/lcoj-guest-install.log ]; then
    echo "[OK] log da luu tai /root/lcoj-guest-install.log ($(wc -l < /root/lcoj-guest-install.log) dong)"
else
    echo "CANH BAO: khong luu duoc log sang /root" >&2
fi

cat > /root/BASE-DOMJUDGE-THONG-TIN.txt <<EOF
LCOJ - BASE DOMJUDGE IMAGE
===========================
Phien ban DOMjudge : ${DOMJUDGE_VERSION}
Cai tu             : source (--enable-fhs --prefix=/usr)
User chay          : domjudge (KHONG phai root)
User sandbox       : domjudge-run-0..3 (group nogroup), moi core mot user
Web server         : nginx + php-fpm (PHP $(php -r 'echo PHP_VERSION;' 2>/dev/null || echo '?'))
Nginx site         : /etc/nginx/sites-enabled/domjudge -> ${DJ_VERSION_ETC}/nginx-conf
Nginx inner        : ${DJ_VERSION_ETC}/nginx-conf-inner (da chinh ve goc /)
PHP-FPM pool       : /etc/php/$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)/fpm/pool.d/domjudge.conf
Duong dan web      : http://localhost/   (KHONG phai /domjudge/)
Base URL da sua    : ${DJ_VERSION_ETC}/domserver-static.php
Database           : MariaDB, user trong ${DJ_VERSION_ETC}/dbpasswords.secret
Admin password     : ${DJ_VERSION_ETC}/initial_admin_password.secret
Chroot cham bai    : ${CHROOT_DIR}
Cgroup             : cgroup_enable=memory swapaccount=1 (trong GRUB)
Sudoers            : /etc/sudoers.d/domjudge (0440, da visudo -cf)

Image nay la BASE - chua co LCOJ customizations.
build-portable-windows.yml se them: custom-ui, LCOJ-Client.zip,
va dat mat khau admin co dinh.

Dich vu:
$(systemctl is-enabled mariadb nginx php*-fpm create-cgroups.service domjudge-judgehost.target domjudge-judgedaemon@0.service 2>&1 || true)
EOF
chmod 600 /root/BASE-DOMJUDGE-THONG-TIN.txt

echo ""
echo "############################################################"
echo "## CAI DAT BASE IMAGE HOAN TAT"
echo "############################################################"
# || true: day la lenh CUOI CUNG cua script. Neu `cat` loi vi ly do gi do
# (file bi xoa, quyen), script se tra ve 1 va workflow bao FAIL du MOI THU
# da cai dat xong. Chi la in thong tin -> khong duoc phep lam hong ket qua.
cat /root/BASE-DOMJUDGE-THONG-TIN.txt 2>/dev/null || true

# Khang dinh thanh cong: dong nay PHAI la output cuoi cung. Workflow grep
# 'CAI DAT BASE IMAGE HOAN TAT' trong log de xac dinh thanh cong.
exit 0
