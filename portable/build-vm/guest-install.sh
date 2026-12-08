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
#                 - KHONG con apache2ctl start
#                 - systemctl start/restart/enable chay THAT
#
#  Script nay chi tao BASE IMAGE (DOMjudge sach, chua co LCOJ).
#  Phan ca nhan hoa LCOJ (custom-ui, client zip, mat khau admin) do
#  build-portable-windows.yml lam sau bang virt-customize - rat nhanh.
#
#  Duoc goi tu cloud-init (base-setup.service). Ket thuc bang poweroff.
# =============================================================================
set -euo pipefail

# ERR trap: in ra DUNG dong va DUNG lenh da that bai.
# Trong may ao that, output di vao console + journal, nen thong diep nay la
# thu duy nhat chi ra loi o dau khi doc log CI.
trap 'echo "[ERROR] guest-install.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2' ERR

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

DOMJUDGE_VERSION="${DOMJUDGE_VERSION:-9.0.2}"
DJ_VERSION_ETC="/etc/domjudge"
WEBAPP_DIR="/usr/share/domjudge/webapp"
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

apt-get update -y -o Dpkg::Use-Pty=0

# --no-install-recommends: image nho hon, it goi rac hon.
# libcgroup2 (khong phai libcgroup1 - goi do khong ton tai tren bookworm).
apt-get install "${APT_OPTS[@]}" --no-install-recommends \
    ca-certificates curl gnupg \
    mariadb-server mariadb-client \
    apache2 libapache2-mod-php \
    php-cli php-mysql php-xml php-intl php-curl php-mbstring \
    php-gd php-zip php-json php-bcmath php-ds \
    acl zip unzip pv gettext \
    gcc g++ make python3 \
    libcgroup-dev libcgroup2 \
    debootstrap sudo procps lsof ntpsec \
    openssh-client vim-tiny less rsync

echo "Goi da cai: $(dpkg -l | grep -c '^ii')"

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

systemctl enable mariadb
systemctl restart mariadb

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
# 'make install-domserver' CHEP NGUYEN vendor/ sang /usr/share/domjudge,
# nen vendor phai ton tai TRUOC khi install.
if [ ! -d "${SRC_DIR}/webapp/vendor" ]; then
    echo "webapp/vendor chua co (git-export) - cai PHP dependencies..."
    export COMPOSER_ALLOW_SUPERUSER=1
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
# --enable-fhs: cai theo FHS (/usr/share/domjudge, /etc/domjudge,
#   /var/lib/domjudge) de khop cac duong dan script nay dung.
echo "Chay ./configure --enable-fhs ..."
if ! ./configure --enable-fhs >/tmp/lcoj-configure.log 2>&1; then
    echo "LOI: ./configure that bai. 80 dong cuoi:" >&2
    tail -80 /tmp/lcoj-configure.log >&2
    exit 1
fi
tail -5 /tmp/lcoj-configure.log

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

# ---- 4.4 kiem tra ket qua ---------------------------------------------------
echo "Kiem tra ket qua cai dat:"
for p in "${WEBAPP_DIR}/bin/console" "${DJ_VERSION_ETC}"; do
    if [ -e "$p" ]; then
        echo "  [OK]   $p"
    else
        echo "  [LOI]  thieu $p" >&2
        exit 1
    fi
done

# User/group: 'make install-*' da tao, kiem tra lai cho chac.
getent group domjudge >/dev/null || groupadd --system domjudge
getent passwd domjudge >/dev/null || \
    useradd --system -g domjudge -d /nonexistent -M -s /bin/false domjudge
getent group domjudge-run >/dev/null || groupadd --system domjudge-run
getent passwd domjudge-run >/dev/null || \
    useradd -d /nonexistent -g domjudge-run -M -s /bin/false domjudge-run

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

echo "Chay dj_setup_database install..."
# -u root: MariaDB local root dung unix_socket auth -> khong can mat khau.
if ! dj_setup_database -u root install >/tmp/lcoj-setupdb.log 2>&1; then
    echo "LOI: 'dj_setup_database install' that bai. 80 dong cuoi:" >&2
    tail -80 /tmp/lcoj-setupdb.log >&2
    exit 1
fi
tail -20 /tmp/lcoj-setupdb.log

# -----------------------------------------------------------------------------
step "6. Apache: phuc vu DOMjudge tai goc http://<IP>/"

a2enmod rewrite headers proxy proxy_fcgi setenvif expires

cat > /etc/apache2/sites-available/000-lcoj-domjudge.conf <<'APACHECONF'
# LCOJ: DOMjudge tai goc web server
<VirtualHost *:80>
    ServerName _default_
    ServerAdmin admin@lcoj.local
    DocumentRoot /usr/share/domjudge/webapp/public

    <Directory /usr/share/domjudge/webapp/public>
        Require all granted
        Options -MultiViews
        AllowOverride None

        DirectoryIndex index.php

        RewriteEngine On
        RewriteCond %{REQUEST_FILENAME} !-f
        RewriteRule ^(.*)$ index.php [QSA,L]

        RewriteRule .git/ - [F]
        RewriteRule .gitignore$ - [F]
        RewriteRule Makefile$ - [F]

        <IfModule headers_module>
            Header set Referrer-Policy "same-origin"
            Header set X-Content-Type-Options "nosniff"
        </IfModule>
    </Directory>

    <Directory /usr/share/domjudge/webapp/public/bundles>
        RewriteEngine Off
    </Directory>

    <IfModule mod_proxy_fcgi.c>
        <Proxy "fcgi://localhost">
            ProxySet flushpackets=auto
            ProxySet flushwait=500
        </Proxy>
    </IfModule>

    ErrorLog  ${APACHE_LOG_DIR}/lcoj-error.log
    CustomLog ${APACHE_LOG_DIR}/lcoj-access.log combined
</VirtualHost>
APACHECONF

a2dissite 000-default 2>/dev/null || true
a2ensite 000-lcoj-domjudge
# Go conf Alias /domjudge cua goi .deb/cai dat mac dinh neu co
a2disconf domjudge 2>/dev/null || true
rm -f /etc/apache2/conf-available/domjudge.conf /etc/apache2/conf-enabled/domjudge.conf

# baseURL: mac dinh la https://example.com/domjudge/ -> doi cho dung goc moi
sed -i "s#define('BASEURL'.*#define('BASEURL',   'http://localhost/');#" \
    "${DJ_VERSION_ETC}/domserver-static.php" 2>/dev/null || true

# systemd THAT -> restart chay that su, khong bi bo qua nhu trong chroot.
systemctl enable apache2
systemctl restart apache2

APACHE_OK=0
for i in $(seq 1 30); do
    if curl -fsS --max-time 5 http://localhost/ >/dev/null 2>&1; then
        APACHE_OK=1
        echo "Apache da nghe cong 80 (lan thu ${i})."
        break
    fi
    sleep 1
done
if [ "$APACHE_OK" -ne 1 ]; then
    echo "LOI: http://localhost/ khong tra loi tren base image." >&2
    tail -60 /var/log/apache2/error.log >&2 || true
    exit 1
fi

# -----------------------------------------------------------------------------
step "7. restapi.secret - sua URL cho khop goc web"

RA_SECRET="${DJ_VERSION_ETC}/restapi.secret"
if [ -f "$RA_SECRET" ]; then
    echo "Truoc khi sua:"; cat "$RA_SECRET"
    awk 'BEGIN{FS="[ \t]+";OFS="\t"}
         /^[[:space:]]*#/ {print; next}
         NF>=4 {print $1, "http://localhost/api/", $3, $4; next}
         {print}' "$RA_SECRET" > "${RA_SECRET}.new"
    mv "${RA_SECRET}.new" "$RA_SECRET"
    chown root:domjudge "$RA_SECRET" 2>/dev/null || true
    chmod 0640 "$RA_SECRET"
    echo "Sau khi sua:"; cat "$RA_SECRET"
else
    echo "CANH BAO: khong thay $RA_SECRET"
fi

# -----------------------------------------------------------------------------
step "8. Judgehost: chroot cham bai, cgroups, systemd units"

# ---- 8.1 chroot ----
CHROOT_DIR="/var/lib/domjudge/chroot"
DJ_MAKE_CHROOT=""
for cand in /usr/bin/dj_make_chroot /usr/sbin/dj_make_chroot; do
    if [ -x "$cand" ]; then
        DJ_MAKE_CHROOT="$cand"
        break
    fi
done
if [ -z "$DJ_MAKE_CHROOT" ]; then
    echo "LOI: khong tim thay dj_make_chroot (da tim /usr/bin va /usr/sbin)." >&2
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
            -r default-jdk-headless,default-jre-headless,pypy3 \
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

# ---- 8.2 user/group ----
getent group domjudge-run >/dev/null || groupadd --system domjudge-run
getent passwd domjudge-run >/dev/null || \
    useradd -d /nonexistent -g domjudge-run -M -s /bin/false domjudge-run
getent passwd domjudge-run-0 >/dev/null || \
    useradd -d /nonexistent -g domjudge-run -M -s /bin/false domjudge-run-0

# ---- 8.3 sudoers ----
if [ ! -f /etc/sudoers.d/domjudge ] && [ -f "${DJ_VERSION_ETC}/sudoers-domjudge" ]; then
    cp "${DJ_VERSION_ETC}/sudoers-domjudge" /etc/sudoers.d/domjudge
    chmod 0440 /etc/sudoers.d/domjudge
fi
grep -q 'includedir /etc/sudoers.d' /etc/sudoers || echo '@includedir /etc/sudoers.d' >> /etc/sudoers
visudo -c

# ---- 8.4 systemd units cho judgehost ----
# install-judgehost khong cai .service; ta lay tu source.
JUDGE_SRC="${SRC_DIR}/judge"
if [ -d "$JUDGE_SRC" ]; then
    sed 's|@judgehost_bindir@|/usr/sbin|g' \
        "${JUDGE_SRC}/create-cgroups.service.in" > /etc/systemd/system/create-cgroups.service
    sed -e 's|@judgehost_bindir@|/usr/sbin|g' \
        -e 's|@DOMJUDGE_USER@|domjudge|g' \
        "${JUDGE_SRC}/domjudge-judgedaemon@.service.in" > /etc/systemd/system/domjudge-judgedaemon@.service
    cp "${JUDGE_SRC}/domjudge-judgehost.target" /etc/systemd/system/domjudge-judgehost.target
else
    echo "LOI: khong thay source judge/ trong $JUDGE_SRC" >&2
    exit 1
fi

systemctl daemon-reload
systemctl enable create-cgroups.service
systemctl enable domjudge-judgehost.target
systemctl start create-cgroups.service

if /usr/sbin/create_cgroups; then
    echo "create_cgroups: OK"
else
    echo "CANH BAO: create_cgroups tra ve khac 0." >&2
fi

# -----------------------------------------------------------------------------
step "9. Kiem tra API + web truoc khi dong image"

echo "--- Tieu de trang chu ---"
curl -fsS --max-time 10 http://localhost/ -o /tmp/lcoj-index.html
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

apt-get "${APT_OPTS[@]}" autoremove --purge
apt-get -y -o Dpkg::Use-Pty=0 clean
rm -rf /var/lib/apt/lists/*
rm -rf /tmp/*
# Source VA tarball khong can trong base image: step 4 va step 8 da dung
# xong. Tarball ~50 MB, neu de lai se nam trong base image VINH VIEN (bi
# chep lai moi lan build portable).
rm -rf "$SRC_DIR"
rm -f "${DJ_TARBALL:-/root/domjudge.tar.gz}"
echo "Da xoa source va tarball: con trong / = $(df -h / | awk 'NR==2 {print $4}')"
find /var/log -type f -name '*.log' -delete 2>/dev/null || true
find /var/log -type f -name '*.gz' -delete 2>/dev/null || true

cat > /root/BASE-DOMJUDGE-THONG-TIN.txt <<EOF
LCOJ - BASE DOMJUDGE IMAGE
===========================
Phien ban DOMjudge : ${DOMJUDGE_VERSION}
Cai tu             : source (--enable-fhs)
Web server         : Apache + PHP $(php -r 'echo PHP_VERSION;' 2>/dev/null || echo '?')
Duong dan web      : http://localhost/
Base URL da sua    : ${DJ_VERSION_ETC}/domserver-static.php
Database           : MariaDB, user trong ${DJ_VERSION_ETC}/dbpasswords.secret
Admin password     : ${DJ_VERSION_ETC}/initial_admin_password.secret
Chroot cham bai    : ${CHROOT_DIR}

Image nay la BASE - chua co LCOJ customizations.
build-portable-windows.yml se them: custom-ui, LCOJ-Client.zip,
va dat mat khau admin co dinh.

Dich vu:
$(systemctl is-enabled mariadb apache2 create-cgroups.service domjudge-judgehost.target 2>/dev/null || true)
EOF
chmod 600 /root/BASE-DOMJUDGE-THONG-TIN.txt

echo ""
echo "############################################################"
echo "## CAI DAT BASE IMAGE HOAN TAT"
echo "############################################################"
cat /root/BASE-DOMJUDGE-THONG-TIN.txt
