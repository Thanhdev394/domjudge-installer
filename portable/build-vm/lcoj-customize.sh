#!/bin/bash
# =============================================================================
#  LCOJ - ca nhan hoa base image thanh image phong thi
# =============================================================================
#  Chay tren BASE IMAGE (base-domjudge.qcow2) bang virt-customize.
#  Base image da co DOMjudge + MariaDB + nginx/php-fpm + judgehost.
#
#  Script nay CHI lam phan nhe:
#      1. Nhung giao dien custom-ui/ cua repo
#      2. Bo cai phong thi cho hoc sinh -> /client/LCOJ-Client.zip
#      3. Dat mat khau quan tri co dinh lcoj2026
#
#  VI SAO KHONG BOOT MAY AO:
#    Base image da cai san moi thu. Phan nay chi chep file + sua config
#    + chay 1 lenh console -> virt-customize (mount filesystem, chroot)
#    lam duoc trong 1-3 phut, khong can boot, khong can KVM.
#
#  LUU Y: script nay CHAY TRONG CHROOT (virt-customize), nen:
#    - KHONG duoc dung systemctl start/restart (bi bo qua im lang)
#    - MariaDB khong chay -> phai khoi dong truc tiep neu can truy van DB
# =============================================================================
set -euo pipefail

trap 'echo "[ERROR] lcoj-customize.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2' ERR

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

ADMIN_USER="admin"
ADMIN_PASS="lcoj2026"
DJ_VERSION_ETC="/etc/domjudge"
WEBAPP_DIR="/usr/share/domjudge/webapp"
PUBLIC_DIR="${WEBAPP_DIR}/public"
CLIENT_DIR="${PUBLIC_DIR}/client"
PAYLOAD="/root/lcoj"

step() {
    echo ""
    echo "############################################################"
    echo "## $*"
    echo "############################################################"
}

step "LCOJ-1. Kiem tra base image"

if [ ! -x "${WEBAPP_DIR}/bin/console" ]; then
    echo "LOI: khong thay ${WEBAPP_DIR}/bin/console." >&2
    echo "     Image nay khong phai base-domjudge.qcow2 da cai DOMjudge." >&2
    echo "     Chay build-base-domjudge.yml truoc." >&2
    exit 1
fi
echo "DOMjudge: OK"

if [ ! -d "$PAYLOAD" ]; then
    echo "LOI: khong thay payload $PAYLOAD" >&2
    exit 1
fi
echo "Payload: $(du -sh "$PAYLOAD" | cut -f1)"
ls -la "$PAYLOAD" | sed 's/^/  /'

# -----------------------------------------------------------------------------
step "LCOJ-2. Nhung giao dien custom-ui/"

if [ -d "${PAYLOAD}/custom-ui/public" ]; then
    # DOMjudge tu dong nap moi file trong css/custom va js/custom
    mkdir -p "${PUBLIC_DIR}/css/custom" "${PUBLIC_DIR}/js/custom"

    if [ -f "${PAYLOAD}/custom-ui/public/css/custom/lcoj-theme.css" ]; then
        cp "${PAYLOAD}/custom-ui/public/css/custom/lcoj-theme.css" \
           "${PUBLIC_DIR}/css/custom/lcoj-theme.css"
        echo "  [OK] css/custom/lcoj-theme.css"
    fi

    if [ -d "${PAYLOAD}/custom-ui/public/js" ]; then
        find "${PAYLOAD}/custom-ui/public/js" -type f -name '*.js' \
            -exec cp {} "${PUBLIC_DIR}/js/custom/" \; 2>/dev/null || true
        ls -1 "${PUBLIC_DIR}/js/custom/" 2>/dev/null | sed 's/^/  [JS] /' || true
    fi

    if [ -d "${PAYLOAD}/custom-ui/templates" ]; then
        # Template override (neu repo co)
        mkdir -p "${WEBAPP_DIR}/templates/lcoj"
        cp -a "${PAYLOAD}/custom-ui/templates/." "${WEBAPP_DIR}/templates/lcoj/" 2>/dev/null || true
    fi

    if [ -d "${PAYLOAD}/custom-ui/public/images" ]; then
        find "${PAYLOAD}/custom-ui/public/images" -type f \
            -exec cp {} "${PUBLIC_DIR}/images/" \; 2>/dev/null || true
    fi

    chown -R www-data:www-data "${PUBLIC_DIR}/css/custom" "${PUBLIC_DIR}/js/custom" 2>/dev/null || true
else
    echo "CANH BAO: payload khong co custom-ui/public - bo qua."
fi

# -----------------------------------------------------------------------------
step "LCOJ-3. Bo cai phong thi cho hoc sinh -> /client/"

mkdir -p "$CLIENT_DIR"

if [ -d "${PAYLOAD}/exam-client" ] && [ -n "$(ls -A "${PAYLOAD}/exam-client" 2>/dev/null)" ]; then
    rm -rf "${CLIENT_DIR:?}"/*
    cp -a "${PAYLOAD}/exam-client/." "${CLIENT_DIR}/"
    echo "Da chep exam-client:"
    find "$CLIENT_DIR" -type f | sed 's/^/  /' | head -30

    # Kiem tra file quan trong
    if [ -f "${CLIENT_DIR}/1_VAO_PHONG_THI.bat" ]; then
        echo "  [OK] 1_VAO_PHONG_THI.bat"
    else
        echo "  [CANH BAO] thieu 1_VAO_PHONG_THI.bat"
    fi
    if [ -f "${CLIENT_DIR}/LCOJ-Contest.seb" ]; then
        echo "  [OK] LCOJ-Contest.seb"
    else
        echo "  [CANH BAO] thieu LCOJ-Contest.seb"
    fi

    chown -R www-data:www-data "$CLIENT_DIR"

    # Tao zip de hoc sinh tai ve
    if command -v zip >/dev/null 2>&1; then
        rm -f "${CLIENT_DIR}/LCOJ-Client.zip"
        ( cd "${PAYLOAD}/exam-client" && zip -r -q -X "${CLIENT_DIR}/LCOJ-Client.zip" . )
        chown www-data:www-data "${CLIENT_DIR}/LCOJ-Client.zip"
        echo "Da tao LCOJ-Client.zip: $(du -h "${CLIENT_DIR}/LCOJ-Client.zip" | cut -f1)"
    else
        echo "CANH BAO: khong co lenh zip - bo qua LCOJ-Client.zip"
    fi

    # index.html de bieu /client/ tra ve huong dan thay vi 403
    if [ ! -f "${CLIENT_DIR}/index.html" ]; then
        cat > "${CLIENT_DIR}/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="vi">
<head><meta charset="utf-8"><title>LCOJ - Bo cai phong thi</title></head>
<body>
<h1>Bo cai phong thi LCOJ</h1>
<p><a href="LCOJ-Client.zip">Tai LCOJ-Client.zip</a></p>
<p>Giai nen, sau do chay <code>1_VAO_PHONG_THI.bat</code>.</p>
</body>
</html>
HTML
        chown www-data:www-data "${CLIENT_DIR}/index.html"
    fi
else
    echo "CANH BAO: payload khong co exam-client - /client/ se trong."
fi

# -----------------------------------------------------------------------------
step "LCOJ-4. Dat mat khau quan tri co dinh: ${ADMIN_USER} / ${ADMIN_PASS}"

DBPASS_FILE="${DJ_VERSION_ETC}/dbpasswords.secret"
if [ ! -f "$DBPASS_FILE" ]; then
    echo "LOI: khong thay $DBPASS_FILE trong base image." >&2
    exit 1
fi

# Dinh dang: dummy:<host>:<db>:<user>:<password>[:<port>]
DB_USER="$(awk -F: '!/^#/ && NF>=5 {print $4}' "$DBPASS_FILE" | tail -1)"
DB_PASS="$(awk -F: '!/^#/ && NF>=5 {print $5}' "$DBPASS_FILE" | tail -1)"
DB_NAME="$(awk -F: '!/^#/ && NF>=5 {print $3}' "$DBPASS_FILE" | tail -1)"
echo "DB: name=${DB_NAME} user=${DB_USER} (mat khau an)"

if [ -z "$DB_USER" ] || [ -z "$DB_PASS" ]; then
    echo "LOI: khong doc duoc thong tin DB tu $DBPASS_FILE" >&2
    exit 1
fi

# MariaDB KHONG chay trong chroot -> phai khoi dong truc tiep.
# Day la ngoai le duy nhat cua "khong workaround chroot": ta can DB de
# chay console. Khong co cach nao khac vi console can ket noi DB.
echo "Khoi dong MariaDB truc tiep de chay console..."
mkdir -p /run/mysqld
chown mysql:mysql /run/mysqld 2>/dev/null || true

MARIADB_PID=""
cleanup_mariadb() {
    if [ -n "$MARIADB_PID" ]; then
        mariadb-admin --socket=/run/mysqld/mysqld.sock shutdown >/dev/null 2>&1 \
            || kill "$MARIADB_PID" 2>/dev/null \
            || true
        wait "$MARIADB_PID" 2>/dev/null || true
    fi
}
trap 'cleanup_mariadb; echo "[ERROR] lcoj-customize.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2' ERR

mariadbd --user=mysql --datadir=/var/lib/mysql --socket=/run/mysqld/mysqld.sock &
MARIADB_PID=$!

DB_READY=0
for _ in $(seq 1 60); do
    if mariadb-admin --socket=/run/mysqld/mysqld.sock ping --silent >/dev/null 2>&1; then
        DB_READY=1
        echo "MariaDB san sang."
        break
    fi
    sleep 1
done
if [ "$DB_READY" -ne 1 ]; then
    echo "LOI: MariaDB khong khoi dong duoc de chay console." >&2
    exit 1
fi

DB_URL="mysql://${DB_USER}:${DB_PASS}@localhost:3306/${DB_NAME}"

# Chay console bang www-data de khong tao file cache cua root trong var/
su -s /bin/sh www-data -c \
    "cd ${WEBAPP_DIR} && DATABASE_URL='${DB_URL}' php bin/console domjudge:reset-user-password ${ADMIN_USER} '${ADMIN_PASS}' -n"

echo "Da dat mat khau ${ADMIN_USER} / ${ADMIN_PASS}"

# Ghi mat khau ro rang de giao vien doc duoc tren may that
echo "${ADMIN_PASS}" > "${DJ_VERSION_ETC}/lcoj-admin-password.txt"
chmod 600 "${DJ_VERSION_ETC}/lcoj-admin-password.txt"

cleanup_mariadb
MARIADB_PID=""
trap 'echo "[ERROR] lcoj-customize.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2' ERR

# Don cache sau khi console chay
rm -rf /var/cache/domjudge/* 2>/dev/null || true
chown -R domjudge:www-data /var/cache/domjudge 2>/dev/null || true
chmod 0770 /var/cache/domjudge 2>/dev/null || true

# -----------------------------------------------------------------------------
step "LCOJ-5. Don dep"

apt-get -y clean 2>/dev/null || true
rm -rf /var/lib/apt/lists/* 2>/dev/null || true
rm -rf /tmp/* 2>/dev/null || true
find /var/log -type f -name '*.log' -delete 2>/dev/null || true

cat > /root/LCOJ-THONG-TIN.txt <<EOF
LCOJ - DOMjudge portable
=========================
Tai khoan quan tri : ${ADMIN_USER} / ${ADMIN_PASS}
Duong dan web      : http://localhost/  (tu may that: http://localhost:8080/)
Client hoc sinh    : http://<IP_MAY_THAY>:8080/client/LCOJ-Client.zip
Nhat ky judgehost  : /var/log/domjudge/judgehost/
Kiem tra dich vu  : systemctl status nginx php8.2-fpm mariadb domjudge-judgehost.target
EOF
chmod 600 /root/LCOJ-THONG-TIN.txt

echo ""
echo "############################################################"
echo "## CA NHAN HOA LCOJ HOAN TAT"
echo "############################################################"
cat /root/LCOJ-THONG-TIN.txt
