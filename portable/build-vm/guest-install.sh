#!/bin/bash
# =============================================================================
#  LCOJ - cai dat DOMjudge ben trong may ao Debian 12
# =============================================================================
#  File nay KHONG chay tren may cua ban. No duoc virt-customize chep vao
#  /root/lcoj/guest-install.sh trong image roi thuc thi o lan build tren
#  GitHub Actions (ubuntu-latest).
#
#  Duoc thiet ke de: chay lai nhieu lan (idempotent), dung ngay khi loi,
#  khong hoi gi (non-interactive), khong can Internet luc hoc sinh lam bai.
#
#  Tai nguyen can co trong /root/lcoj/ truoc khi chay:
#      exam-client/            (thu muc bo phong toa)
#      domjudge-src/           (source DOMjudge da giai nen)
#      custom-ui/              (giao dien LCOJ tu repo)
#      lcoj-debconf.txt        (cau tra loi debconf)
# =============================================================================
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

ADMIN_USER="admin"
ADMIN_PASS="lcoj2026"
DJ_VERSION_ETC="/etc/domjudge"
WEBAPP_DIR="/usr/share/domjudge/webapp"
PUBLIC_DIR="${WEBAPP_DIR}/public"
CLIENT_DIR="${PUBLIC_DIR}/client"
PAYLOAD="/root/lcoj"

# Mien la hien thi thoi gian thuc thi tung buoc
step() {
    echo ""
    echo "############################################################"
    echo "## $*"
    echo "############################################################"
}

step "0. Thong tin he thong"
cat /etc/os-release | head -3
uname -r
echo "Kernel cgroup: $(stat -fc %T /sys/fs/cgroup)"

# QUAN TRONG: phai thay partition root DA duoc mo rong truoc khi cai.
# qemu-img resize chi mo rong container qcow2, KHONG dung toi /dev/sda1 -
# partition van 2.9 GB va apt se lam day dia. build-domjudge-vm.sh dung
# virt-resize --expand /dev/sda1 de mo rong that; dong duoi xac nhan dieu do
# ngay tai day, de neu co gi sai thi fail som chu khong chet giua apt.
# (DISK_SIZE cua script build KHONG duoc truyen vao guest, nen chi in kich
#  thuoc that cua filesystem chu khong doi chieu voi tham so --disk-size.)
echo "Dung luong partition root (da mo rong boi virt-resize --expand /dev/sda1):"
df -h /
AVAIL_KB="$(df -Pk / | awk 'NR==2 {print $4}')"
echo "Con trong: $((AVAIL_KB / 1024)) MB"
# DOMjudge + mariadb + php + chroot can khoang 4 GB. Duoi 3 GB la chac chan
# se het dia giua chung -> bao loi ro rang ngay bay gio.
if [ "$AVAIL_KB" -lt 3000000 ]; then
    echo ""
    echo "LOI: chi con $((AVAIL_KB / 1024)) MB tren / - qua it de cai DOMjudge."
    echo "     Partition root CHUA duoc mo rong. Kiem tra buoc virt-resize"
    echo "     trong build-domjudge-vm.sh (--expand /dev/sda1)."
    exit 1
fi

# -----------------------------------------------------------------------------
step "1. debconf - tra loi san moi cau hoi cai dat"

# Sinh mat khau DB ngau nhien, chi ton tai trong image (khong ai can biet).
DB_APP_PASS="$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)"
echo "$DB_APP_PASS" > /root/lcoj-db-app-password.txt
chmod 600 /root/lcoj-db-app-password.txt

# debconf-set-selections: dat cau hoi cho CA HAI ten chu so huu
# (dbconfig-common dung ten package lam chu so huu, mot so ban lai dung
#  ten 'dbconfig-common'), nen ghi ca hai cho chac.
for owner in domjudge-domserver dbconfig-common; do
    cat <<EOF
${owner} dbconfig-common/dbconfig-install boolean true
${owner} dbconfig-common/upgrade-backup boolean false
${owner} dbconfig-common/dbconfig-upgrade boolean true
${owner} dbconfig-common/dbconfig-reinstall boolean false
${owner} dbconfig-common/dbconfig-remove boolean true
${owner} dbconfig-common/install-error select ignore
${owner} dbconfig-common/upgrade-error select ignore
${owner} dbconfig-common/remove-error select ignore
${owner} dbconfig-common/internal/skip-preseed boolean false
${owner} dbconfig-common/dbconfig-mysql/admin-user string root
${owner} dbconfig-common/dbconfig-mysql/app-pass password ${DB_APP_PASS}
${owner} dbconfig-common/app-password-confirm password ${DB_APP_PASS}
${owner} dbconfig-common/password-confirm password ${DB_APP_PASS}
EOF
done | debconf-set-selections

# Cau hoi rieng cua goi DOMjudge (API endpoint cho judgehost)
cat <<EOF | debconf-set-selections
domjudge-domserver domjudge/api_endpoint string http://localhost/api/
domjudge-domserver domjudge/api_endpoint_user string judgehost
domjudge-domserver domjudge/api_endpoint_pass password lcoj_judge_secret
domjudge-judgehost domjudge/api_endpoint string http://localhost/api/
domjudge-judgehost domjudge/api_endpoint_user string judgehost
domjudge-judgehost domjudge/api_endpoint_pass password lcoj_judge_secret
EOF

if [ -f "${PAYLOAD}/lcoj-debconf.txt" ]; then
    debconf-set-selections < "${PAYLOAD}/lcoj-debconf.txt"
fi

echo "debconf da duoc nap."

# -----------------------------------------------------------------------------
step "2. Kiem tra mang cua appliance TRUOC khi goi apt"
#
# VI SAO CO BUOC NAY:
#   libguestfs dung mang cua appliance de tai goi. Tren runner GitHub Actions
#   (kernel 7.0), libguestfs chon 'passt' lam backend mang, nhung passt KHONG
#   truyen duoc frame -> DHCP that bai -> eth0 chi con link-local 169.254.x.x
#   va /etc/resolv.conf khong co dong 'nameserver' nao:
#
#       ip a  -> eth0: inet 169.254.62.131/16        (link-local)
#       cat /etc/resolv.conf -> "# Generated by dhcpcd"  (khong co nameserver)
#       Err:3 https://deb.debian.org/... Temporary failure resolving
#
#  apt khong the phan biet "khong co mang" voi "goi bi loi", nen no bao
#   "Unable to locate package X" cho TAT CA goi - rat de chan doan nham.
#   Kiem tra ngay tai day de loi lo ra trong 5 giay thay vi sau khi apt
#   vat va 30 giay roi moi chet.
NET_OK=0

# (a) Phai co default route that su
if ip route show default 2>/dev/null | grep -q 'default'; then
    echo "  default route : $(ip route show default | head -1)"
else
    echo "  default route : KHONG CO"
fi

# (b) Phai co nameserver (day la thu apt thuc su can)
if grep -qs '^nameserver' /etc/resolv.conf; then
    echo "  nameserver    : $(grep -m2 '^nameserver' /etc/resolv.conf | tr '\n' ' ')"
    # (c) Doi chieu: ten mien phai PHAN GIAI duoc, khong chi la co dong
    #     nameserver. Mot so resolver chet van de lai dong nameserver.
    if getent hosts deb.debian.org >/dev/null 2>&1; then
        echo "  phan giai ten : OK (deb.debian.org)"
        NET_OK=1
    else
        echo "  phan giai ten : THAT BAI (co nameserver nhung khong tra loi)"
    fi
else
    echo "  nameserver    : KHONG CO trong /etc/resolv.conf"
fi

if [ "$NET_OK" != "1" ]; then
    {
        echo ""
        echo "=============================================================="
        echo "LOI: appliance cua libguestfs KHONG CO MANG/ DNS."
        echo "     Chua chay apt - dung ngay de khong chan doan nham."
        echo ""
        echo "Trang thai mang hien tai:"
        ip -brief a 2>/dev/null | sed 's/^/     /' || true
        echo "     /etc/resolv.conf:"
        sed 's/^/       /' /etc/resolv.conf 2>/dev/null | head -5 || echo "       (khong co file)"
        echo ""
        echo "Nguyen nhan thuong gap tren GitHub Actions runner:"
        echo "  libguestfs chon 'passt' lam backend mang (kernel 7.0 cua runner),"
        echo "  nhung passt khong truyen duoc frame -> DHCP that bai -> chi con"
        echo "  link-local 169.254.x.x, khong co nameserver."
        echo ""
        echo "Cach sua: KHONG dung passt, dung mang user-mode cua QEMU (slirp),"
        echo "  va cai dhcp client ma appliance can:"
        echo "     sudo apt-get remove -y passt"
        echo "     sudo apt-get install -y isc-dhcp-client"
        echo "  (build-domjudge-vm.sh da tu lam viec nay - xem ham setup_guest_network)"
        echo "=============================================================="
    } >&2
    exit 1
fi
echo "  -> mang san sang cho apt"

apt-get update -y
apt-get upgrade -y

# Thoi gian Viet Nam
ln -snf /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
echo "Asia/Ho_Chi_Minh" > /etc/timezone

apt-get install -y --no-install-recommends \
    ca-certificates curl gnupg apt-transport-https \
    mariadb-server mariadb-client \
    apache2 libapache2-mod-php \
    php-cli php-mysql php-xml php-intl php-curl php-mbstring \
    php-gd php-zip php-json php-bcmath php-ds \
    acl zip unzip pv \
    gcc g++ make python3 \
    libcgroup-dev libcgroup2 \
    debootstrap sudo procps lsof \
    openssh-client vim-tiny less rsync \
    systemd-sysv dbus

# -----------------------------------------------------------------------------
step "3. Cau hinh MariaDB cho du lieu bai thi lon"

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
systemctl start mariadb

# Cho MariaDB san sang
for i in $(seq 1 60); do
    if mysqladmin ping --silent 2>/dev/null; then
        echo "MariaDB da san sang (lan thu $i)."
        break
    fi
    sleep 2
done

mysql -uroot -e "SELECT VERSION();"

# -----------------------------------------------------------------------------
step "4. Them kho DOMjudge va cai dat domserver + judgehost"

curl -fsSL https://domjudge.org/repokey.asc -o /usr/share/keyrings/domjudge.asc
chmod 644 /usr/share/keyrings/domjudge.asc

cat > /etc/apt/sources.list.d/domjudge.list <<'EOF'
# Chi lay goi domjudge-* tu kho nay; cac goi khac van lay tu Debian 12.
deb [signed-by=/usr/share/keyrings/domjudge.asc] https://domjudge.org/debian unstable/
EOF

apt-get update -y
apt-cache policy domjudge-domserver | head -20

# dbconfig-common: khong hoi, khong gui, tu dong cai DB
apt-get install -y \
    -o Dpkg::Options::="--force-confdef" \
    -o Dpkg::Options::="--force-confold" \
    domjudge-domserver domjudge-judgehost

echo "Goi DOMjudge da cai xong:"
dpkg -l | grep -E '^ii\s+domjudge' || true

# -----------------------------------------------------------------------------
step "5. Apache: phuc vu DOMjudge ngay tai goc http://<IP>/ (cong 80)"

# Goi domjudge-domserver da tao conf Alias /domjudge. Ta thay bang VirtualHost
# o goc de http://<IP>:8080 (hostfwd) mo thang vao trang thi.
a2enmod rewrite headers proxy proxy_fcgi setenvif expires 2>/dev/null || true

cat > /etc/apache2/sites-available/000-lcoj-domjudge.conf <<'EOF'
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

    # Cho phep tai file lon (testcase, bo cai client)
    <IfModule mod_proxy_fcgi.c>
        <Proxy "fcgi://localhost">
            ProxySet flushpackets=auto
            ProxySet flushwait=500
        </Proxy>
    </IfModule>

    ErrorLog  ${APACHE_LOG_DIR}/lcoj-error.log
    CustomLog ${APACHE_LOG_DIR}/lcoj-access.log combined
</VirtualHost>
EOF

# Tat site mac dinh va conf Alias cua goi Debian, chi dung VirtualHost o goc
a2dissite 000-default 2>/dev/null || true
a2ensite 000-lcoj-domjudge
a2disconf domjudge 2>/dev/null || true
rm -f /etc/apache2/conf-available/domjudge.conf /etc/apache2/conf-enabled/domjudge.conf

# baseURL: DOMjudge mac dinh la https://example.com/domjudge/ -> doi cho dung
sed -i "s#define('BASEURL'.*#define('BASEURL',   'http://localhost/');#" \
    "${DJ_VERSION_ETC}/domserver-static.php" || true
if [ -f "${WEBAPP_DIR}/config/static.yaml" ]; then
    sed -i 's#^\(\s*domjudge\.baseurl:\).*#\1 http://localhost/#' \
        "${WEBAPP_DIR}/config/static.yaml" || true
fi

systemctl enable apache2
systemctl restart apache2

# -----------------------------------------------------------------------------
step "6. restapi.secret - sua URL cho khop goc web moi"

RA_SECRET="${DJ_VERSION_ETC}/restapi.secret"
if [ -f "$RA_SECRET" ]; then
    echo "Truoc khi sua:"; cat "$RA_SECRET"
    # Giu nguyen ID / user / password, chi doi URL.
    # Dang dong: default <TAB>http://localhost/domjudge/api<TAB>judgehost<TAB><pass>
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
step "7. Nhung giao dien custom-ui/ cua repo vao DOMjudge"

if [ -d "${PAYLOAD}/custom-ui/public" ]; then
    # CSS/JS tuy bien: DOMjudge tu dong nap moi file trong css/custom va js/custom
    mkdir -p "${PUBLIC_DIR}/css/custom" "${PUBLIC_DIR}/js/custom"
    cp -a "${PAYLOAD}/custom-ui/public/." "${PUBLIC_DIR}/"
    echo "Da chep custom-ui/public -> ${PUBLIC_DIR}"

    if [ -d "${PAYLOAD}/custom-ui/templates" ]; then
        # templates/ trong repo la ban day du giao dien Twig. Neu co file .twig
        # that su thi chep de (ghi de); neu chi co README/.gitkeep thi bo qua.
        TWIG_COUNT=$(find "${PAYLOAD}/custom-ui/templates" -name '*.twig' | wc -l)
        echo "So file .twig tim thay trong custom-ui/templates: ${TWIG_COUNT}"
        if [ "$TWIG_COUNT" -gt 0 ]; then
            cp -a "${PAYLOAD}/custom-ui/templates/." "${WEBAPP_DIR}/templates/"
            echo "Da chep custom-ui/templates -> ${WEBAPP_DIR}/templates"
        else
            echo "custom-ui/templates chua co file .twig -> giu nguyen template goc (an toan)"
        fi
    fi
else
    echo "CANH BAO: khong thay ${PAYLOAD}/custom-ui/public"
fi

find "${PUBLIC_DIR}/css/custom" -type f -maxdepth 1 -print
find "${PUBLIC_DIR}/js/custom"  -type f -maxdepth 1 -print 2>/dev/null || true

# -----------------------------------------------------------------------------
step "8. Bo cai phong thi cho hoc sinh: /client/LCOJ-Client.zip"

mkdir -p "${CLIENT_DIR}"

if [ -d "${PAYLOAD}/exam-client" ]; then
    cp -a "${PAYLOAD}/exam-client/." "${CLIENT_DIR}/"

    # Dong goi lai ngay trong may ao (zip da cai o buoc 2)
    rm -f "${CLIENT_DIR}/LCOJ-Client.zip"
    ( cd "${CLIENT_DIR}" && zip -r -q -X LCOJ-Client.zip . -x 'LCOJ-Client.zip' )

    # Trang chi dan nho de hoc sinh bam vao
    cat > "${CLIENT_DIR}/index.html" <<'EOF'
<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="utf-8">
  <title>LCOJ - Tai bo cai phong thi</title>
  <style>
    body { font-family: "Segoe UI", Arial, sans-serif; margin: 0;
           background: #0f1b2d; color: #eaf0f8; }
    .wrap { max-width: 720px; margin: 8vh auto; padding: 32px;
            background: #16263d; border-radius: 14px; }
    h1 { margin-top: 0; font-size: 26px; }
    a.btn { display: inline-block; margin-top: 18px; padding: 14px 26px;
            background: #d6336c; color: #fff; text-decoration: none;
            border-radius: 8px; font-weight: 600; }
    code { background: #0b1626; padding: 2px 6px; border-radius: 4px; }
    ol { line-height: 1.9; }
  </style>
</head>
<body>
  <div class="wrap">
    <h1>Phong thi lap trinh C++ - LCOJ</h1>
    <p>Bam nut duoi day de tai bo cai phong thi ve may:</p>
    <a class="btn" href="LCOJ-Client.zip">Tai LCOJ-Client.zip</a>
    <ol>
      <li>Giai nen file vua tai ra Desktop.</li>
      <li>Nhap dup <code>1_VAO_PHONG_THI.bat</code>.</li>
      <li>Nhap Ho ten / SBD va IP may thay (vi du <code>192.168.1.100</code>).</li>
      <li>Bam <b>VAO PHONG THI</b>.</li>
    </ol>
    <p style="color:#9fb3c8">Khong can quyen Administrator. Khong can Internet.</p>
  </div>
</body>
</html>
EOF

    echo "Da tao ${CLIENT_DIR}/LCOJ-Client.zip"
    find "${CLIENT_DIR}" -maxdepth 1 -type f -printf "%10s  %p\n" | sort -k2
else
    echo "CANH BAO: khong thay ${PAYLOAD}/exam-client"
fi

# -----------------------------------------------------------------------------
step "9. Judgehost: chroot, cgroups, systemd"

# 9.1 Chroot cho viec cham bai (debootstrap tu mirror Debian)
CHROOT_DIR="/var/lib/domjudge/chroot"
if [ -x /usr/sbin/dj_make_chroot ]; then
    if [ ! -d "${CHROOT_DIR}/usr" ]; then
        /usr/sbin/dj_make_chroot \
            -d "${CHROOT_DIR}" \
            -D Debian -R stable \
            -i python3 \
            -r default-jdk-headless,default-jre-headless,pypy3 \
            -y || {
                echo "LOI: dj_make_chroot that bai"
                exit 1
            }
    else
        echo "Chroot da ton tai - bo qua dj_make_chroot"
    fi
else
    echo "LOI: khong tim thay /usr/sbin/dj_make_chroot"
    exit 1
fi

# 9.2 Tao user/group cham bai (goi .deb da tao, nhung kiem tra lai cho chac)
getent group domjudge-run >/dev/null || groupadd --system domjudge-run
if ! getent passwd domjudge-run >/dev/null; then
    useradd -d /nonexistent -g domjudge-run -M -s /bin/false domjudge-run
fi
if ! getent passwd domjudge-run-0 >/dev/null; then
    useradd -d /nonexistent -g domjudge-run -M -s /bin/false domjudge-run-0
fi

# 9.3 sudoers (goi .deb da dat /etc/sudoers.d/domjudge, kiem tra lai)
if [ ! -f /etc/sudoers.d/domjudge ]; then
    if [ -f "${DJ_VERSION_ETC}/sudoers-domjudge" ]; then
        cp "${DJ_VERSION_ETC}/sudoers-domjudge" /etc/sudoers.d/domjudge
        chmod 0440 /etc/sudoers.d/domjudge
    fi
fi
grep -q 'includedir /etc/sudoers.d' /etc/sudoers || echo '#includedir /etc/sudoers.d' >> /etc/sudoers
visudo -c

# 9.4 systemd units cho judgehost
#     build.sh cua DOMjudge khong cai san cac file .service; ta lay tu source.
JUDGE_SRC="${PAYLOAD}/domjudge-src/judge"
if [ -d "$JUDGE_SRC" ]; then
    # create-cgroups: file .in can thay ten user / duong dan
    sed 's|@judgehost_bindir@|/usr/sbin|g' \
        "${JUDGE_SRC}/create-cgroups.service.in" > /etc/systemd/system/create-cgroups.service
    sed -e 's|@judgehost_bindir@|/usr/sbin|g' \
        -e 's|@DOMJUDGE_USER@|domjudge|g' \
        "${JUDGE_SRC}/domjudge-judgedaemon@.service.in" > /etc/systemd/system/domjudge-judgedaemon@.service
    cp "${JUDGE_SRC}/domjudge-judgehost.target" /etc/systemd/system/domjudge-judgehost.target
else
    echo "LOI: khong thay source judge/ trong ${JUDGE_SRC}"
    exit 1
fi

# Kiem tra noi dung 2 unit vua sinh
cat /etc/systemd/system/create-cgroups.service
cat /etc/systemd/system/domjudge-judgedaemon@.service

systemctl daemon-reload
systemctl enable create-cgroups.service
systemctl enable domjudge-judgehost.target

# 9.5 Chay create_cgroups ngay de kiem tra cgroup v2 hoat dong
if /usr/sbin/create_cgroups; then
    echo "create_cgroups: OK"
else
    echo "CANH BAO: create_cgroups that bai ngay trong luc build."
    echo "         Neu cgroup v2 khong bat san, judgedaemon se bao loi khi boot."
fi

# -----------------------------------------------------------------------------
step "10. Dat mat khau quan tri co dinh: ${ADMIN_USER} / ${ADMIN_PASS}"

# Doc thong tin DB tu file do dbconfig-common sinh ra.
# Dinh dang: dummy:<host>:<db>:<user>:<password>[:<port>]
DBPASS_FILE="${DJ_VERSION_ETC}/dbpasswords.secret"
if [ ! -f "$DBPASS_FILE" ]; then
    echo "LOI: khong thay $DBPASS_FILE - dbconfig-common chua cai database?"
    exit 1
fi
DB_USER="$(awk -F: '!/^#/ && NF>=5 {print $4}' "$DBPASS_FILE" | tail -1)"
DB_PASS="$(awk -F: '!/^#/ && NF>=5 {print $5}' "$DBPASS_FILE" | tail -1)"
DB_NAME="$(awk -F: '!/^#/ && NF>=5 {print $3}' "$DBPASS_FILE" | tail -1)"
echo "DB: name=${DB_NAME} user=${DB_USER} (mat khau da an)"

if [ -z "$DB_USER" ] || [ -z "$DB_PASS" ]; then
    echo "LOI: khong doc duoc thong tin database tu $DBPASS_FILE"
    exit 1
fi

DB_URL="mysql://${DB_USER}:${DB_PASS}@localhost:3306/${DB_NAME}"

# Chay console bang www-data de khong tao file cache cua root trong var/
su -s /bin/sh www-data -c \
    "cd ${WEBAPP_DIR} && DATABASE_URL='${DB_URL}' php bin/console domjudge:reset-user-password ${ADMIN_USER} '${ADMIN_PASS}' -n"

rm -rf /var/cache/domjudge/* 2>/dev/null || true
chown -R domjudge:www-data /var/cache/domjudge 2>/dev/null || true
chmod 0770 /var/cache/domjudge 2>/dev/null || true

# -----------------------------------------------------------------------------
step "11. Dong goi lai cache, khoi dong lai dich vu"

systemctl restart mariadb
sleep 3
systemctl restart apache2
systemctl enable apache2 mariadb

# Tat cloud-init de boot nhanh va khong cho mang
touch /etc/cloud/cloud-init.disabled 2>/dev/null || true

# Cho trang web tra loi (toi da 120s)
WEB_OK=0
for i in $(seq 1 60); do
    if curl -fsS --max-time 5 http://localhost/ >/tmp/lcoj-index.html 2>/dev/null; then
        WEB_OK=1
        echo "Web da tra loi sau ${i} lan thu."
        break
    fi
    sleep 2
done

if [ "$WEB_OK" -ne 1 ]; then
    echo "LOI: http://localhost/ khong tra loi."
    tail -50 /var/log/apache2/error.log 2>/dev/null || true
    journalctl -u apache2 --no-pager -n 50 2>/dev/null || true
    exit 1
fi

echo "--- Tieu de trang chu ---"
grep -o -i '<title>[^<]*</title>' /tmp/lcoj-index.html | head -3 || true
if ! grep -qi 'domjudge\|lcoj' /tmp/lcoj-index.html; then
    echo "CANH BAO: trang chu khong giong DOMjudge."
    head -40 /tmp/lcoj-index.html
fi

echo "--- Kiem tra file client ---"
curl -fsSI --max-time 10 http://localhost/client/LCOJ-Client.zip | head -8

echo "--- Kiem tra API bang tai khoan admin ---"
API_CHECK=0
for i in $(seq 1 10); do
    if curl -fsS --max-time 10 -u "${ADMIN_USER}:${ADMIN_PASS}" http://localhost/api/contests \
            -o /tmp/lcoj-api.json 2>/dev/null; then
        API_CHECK=1
        echo "API OK (lan thu $i)."
        break
    fi
    sleep 3
done

if [ "$API_CHECK" -ne 1 ]; then
    echo "LOI: dang nhap API bang ${ADMIN_USER}/${ADMIN_PASS} that bai."
    echo "     Kiem tra: dj_setup_database status, va log apache."
    dj_setup_database status || true
    exit 1
fi
head -c 400 /tmp/lcoj-api.json; echo

# -----------------------------------------------------------------------------
step "12. Don dep de image nho"

apt-get -y purge --auto-remove 2>/dev/null || true
apt-get -y autoremove --purge
apt-get -y clean
rm -rf /var/lib/apt/lists/*
rm -rf /tmp/*
rm -rf /root/lcoj/domjudge-src
find /var/log -type f -name '*.log' -delete 2>/dev/null || true
find /var/log -type f -name '*.gz' -delete 2>/dev/null || true

# Cac file ho tro sau nay
cat > /root/LCOJ-THONG-TIN.txt <<EOF
LCOJ - DOMjudge portable
=========================
Phien ban DOMjudge : $(dpkg -l domjudge-domserver | awk '/^ii/{print $3}')
Tai khoan quan tri : ${ADMIN_USER} / ${ADMIN_PASS}
DB app user        : ${DB_USER}
DB app password    : ${DB_PASS}
Duong dan web      : http://localhost/  (tu may that: http://localhost:8080/)
Client cho hoc sinh: http://<IP_MAY_THAY>:8080/client/LCOJ-Client.zip
Nhat ky judgehost  : /var/log/domjudge/judgehost/
Trang thai dich vu : systemctl status apache2 mariadb domjudge-judgehost.target
EOF
chmod 600 /root/LCOJ-THONG-TIN.txt

echo ""
echo "############################################################"
echo "## CAI DAT HOAN TAT"
echo "############################################################"
cat /root/LCOJ-THONG-TIN.txt
