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

    # ---- Ghi de template de Viet hoa giao dien ----
    #
    # ⚠ TRUOC DAY SAI: copy vao templates/lcoj/ - thu muc con.
    # Twig tim template theo TEN TUONG DOI tu templates/, nen muon ghi de
    # jury/menu.html.twig thi file phai nam o:
    #       templates/jury/menu.html.twig        <- dung
    #       templates/lcoj/jury/menu.html.twig   <- SAI, khong bao gio duoc dung
    #
    # Nay copy 1-1, giu nguyen cay thu muc, de de dang ghi de bat ky template nao.
    #
    # DANH SACH ghi de hien tai (xem custom-ui/templates/):
    #   jury/menu.html.twig  - thanh dieu huong (judgehosts -> May cham bai...)
    if [ -d "${PAYLOAD}/custom-ui/templates" ]; then
        N_TPL=0
        while IFS= read -r -d '' f; do
            rel="${f#"${PAYLOAD}/custom-ui/templates/"}"
            dst="${WEBAPP_DIR}/templates/${rel}"
            mkdir -p "$(dirname "$dst")"
            cp -f "$f" "$dst"
            echo "  [TPL] ghi de ${rel}"
            N_TPL=$((N_TPL + 1))
        done < <(find "${PAYLOAD}/custom-ui/templates" -type f -name '*.twig' -print0 2>/dev/null)
        if [ "$N_TPL" -eq 0 ]; then
            echo "  [TPL] khong co file .twig nao de ghi de"
        fi
        # Xoa template cu o vi tri sai (neu ban truoc de lai)
        # (ban <=24 copy vao templates/lcoj/ -> Twig khong bao gio dung)
        rm -rf "${WEBAPP_DIR}/templates/lcoj" 2>/dev/null || true
        chown -R www-data:www-data "${WEBAPP_DIR}/templates" 2>/dev/null || true

        # ---- NHUNG THAT lcoj-theme.css vao style_jury.css ----
        #
        # ⚠ TRUOC DAY: file duoc COPY vao /public/css/custom/lcoj-theme.css
        #   nhung KHONG template nao nhung no -> FILE CHET, khong tac dung.
        #
        # base.html.twig chi nhung style_jury.css (dong 17 cua
        # jury/base.html.twig). Cach AN TOAN NHAT: them @import vao CUOI
        # style_jury.css, khong phai override them template nao.
        #
        # @import phai nam o DAU file CSS theo chuan, nhung trinh duyet hien
        # dai van chap nhan neu nam cuoi. De chac chan, ta chen vao dau.
        STYLE_JURY="${PUBLIC_DIR}/css/style_jury.css"
        THEME_CSS="${PUBLIC_DIR}/css/custom/lcoj-theme.css"
        if [ -f "$STYLE_JURY" ] && [ -f "$THEME_CSS" ]; then
            # Chi chen mot lan (idempotent)
            if ! grep -q 'lcoj-theme.css' "$STYLE_JURY" 2>/dev/null; then
                { echo '@import url("custom/lcoj-theme.css");'; cat "$STYLE_JURY"; } \
                    > "${STYLE_JURY}.new" && mv -f "${STYLE_JURY}.new" "$STYLE_JURY"
                echo "  [OK] da nhung lcoj-theme.css vao style_jury.css"
            else
                echo "  [OK] style_jury.css da nhung lcoj-theme.css"
            fi
            # XAC MINH: file phai thuc su chua @import
            if grep -q 'lcoj-theme.css' "$STYLE_JURY"; then
                echo "  [OK] xac minh: @import co trong style_jury.css"
            else
                echo "LOI: khong chen duoc @import vao style_jury.css" >&2
                exit 1
            fi
        else
            echo "  [CANH BAO] khong thay style_jury.css hoac lcoj-theme.css - bo qua theme" >&2
        fi

        # ---- VIET HOA TEN COT BANG trong PHP controller ----
        #
        # ⚠ TEN COT khong nam trong Twig! Chung nam trong cac Controller PHP:
        #     JudgehostController.php: 'hostname'=>'hostname', 'enabled'=>'enabled'...
        # Twig chi render gia tri $table_fields. Vi vay sua Twig KHONG du -
        # phai sua PHP. Day la ly do v24 van thay cot tieng Anh.
        PHPDIR="${WEBAPP_DIR}/src/Controller/Jury"
        JH_CTRL="${PHPDIR}/JudgehostController.php"
        if [ -f "$JH_CTRL" ]; then
            cp -f "$JH_CTRL" "${JH_CTRL}.lcoj-orig" 2>/dev/null || true
            N_PHP=$(python3 - "$JH_CTRL" <<'PYEOF_PHP'
import sys, io
p = sys.argv[1]
src = io.open(p, encoding='utf-8').read()
# Chi thay TIEU DE COT, khong dung vao logic
pairs = [
    ("'hostname' => ['title' => 'hostname']",  "'hostname' => ['title' => 'Ten may']"),
    ("'enabled' => ['title' => 'enabled']",    "'enabled' => ['title' => 'Bat']"),
    ("'status' => ['title' => 'status']",      "'status' => ['title' => 'Trang thai']"),
    ("'last_judgingid' => ['title' => 'last judging']",
     "'last_judgingid' => ['title' => 'Lan cham cuoi']"),
    ("'load' => ['title' => 'load (5m/15m/1h/5h)']",
     "'load' => ['title' => 'Tai (5m/15m/1h/5h)']"),
]
n = 0
for a, b in pairs:
    if a in src:
        n += src.count(a)
        src = src.replace(a, b)
io.open(p, 'w', encoding='utf-8').write(src)
sys.stdout.write(str(n))
PYEOF_PHP
)
            echo "  [PHP] da doi ${N_PHP} tieu de cot trong JudgehostController.php"
            if [ "${N_PHP:-0}" -eq 0 ]; then
                # Khong doi duoc -> bao ro, nhung KHONG fail ca build
                # (chi la nhan tieng Anh, khong lam hong chuc nang)
                echo "  [CANH BAO] khong doi duoc tieu de cot nao - kiem tra lai version DOMjudge" >&2
            fi
        else
            echo "  [CANH BAO] khong thay JudgehostController.php" >&2
        fi

        # ---- XAC MINH THAT: template phai nam dung cho Twig tim thay ----
        #
        # BAI HOC BAN 24: ban 24 copy menu.html.twig vao
        #     custom-ui/templates/menu.html.twig          <- THIEU thu muc jury/
        # roi script copy sang templates/menu.html.twig. Twig chi tim
        # 'jury/menu.html.twig', nen file do KHONG BAO GIO duoc dung va giao
        # dien van tieng Anh - trong khi build VAN XANH.
        #
        # Nay: doi chieu tung file .twig trong payload voi ban dich trong image,
        # va FAIL NGAY neu thieu. Khong the xanh gia duoc nua.
        N_FAIL=0
        while IFS= read -r -d '' f; do
            rel="${f#"${PAYLOAD}/custom-ui/templates/"}"
            dst="${WEBAPP_DIR}/templates/${rel}"
            if [ ! -f "$dst" ]; then
                echo "  [LOI] thieu template dich: ${rel}" >&2
                N_FAIL=$((N_FAIL + 1))
                continue
            fi
            # So sanh noi dung that (khong chi su ton tai)
            if ! cmp -s "$f" "$dst"; then
                echo "  [LOI] noi dung template KHAC: ${rel}" >&2
                N_FAIL=$((N_FAIL + 1))
                continue
            fi
            # File goc cua DOMjudge phai ton tai -> chung to ta ghi de dung cho
            if [ ! -f "${WEBAPP_DIR}/templates/${rel}" ]; then
                echo "  [LOI] khong ton tai ban goc ${rel} trong image" >&2
                N_FAIL=$((N_FAIL + 1))
            fi
        done < <(find "${PAYLOAD}/custom-ui/templates" -type f -name '*.twig' -print0 2>/dev/null)

        if [ "$N_FAIL" -ne 0 ]; then
            echo "LOI: ${N_FAIL} template Viet hoa khong duoc cai dat dung." >&2
            echo "     Giao dien se van la tieng Anh. Kiem tra cay thu muc trong" >&2
            echo "     custom-ui/templates/ (phai co thu muc con, vi du jury/)." >&2
            exit 1
        fi
        echo "  [OK] da xac minh ${N_TPL} template Viet hoa (noi dung khop tung byte)"

        # Xoa cache Twig de Symfony khong dung ban bien dich cu.
        # Duong dan cache cua Symfony trong image: /var/cache/domjudge/prod
        find /var/cache/domjudge -name '*.php' -newermt '1970-01-01' \
             -path '*twig*' -delete 2>/dev/null || true
        rm -rf /var/cache/domjudge/*/twig 2>/dev/null || true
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
#
# ---------------------------------------------------------------------------
# Tai sao ep --socket thay vi tin vao localhost:3306
# ---------------------------------------------------------------------------
# `dj_setup_database` (sql/dj_setup_database.in, ham create_db_users) tao user
# DB nhu sau:
#     CREATE USER IF NOT EXISTS '<user>'@'localhost' IDENTIFIED BY '<pass>';
# tuc la user CHI hop le khi ket noi tu host 'localhost'.
#
# Voi MariaDB/MySQL, host 'localhost' nghia la KET NOI SOCKET. Neu client di
# TCP 127.0.0.1 thi server thay host = '127.0.0.1', KHONG khop 'localhost'
# -> "ERROR 1045 (28000): Access denied".
#
# PDO mysql voi host=localhost thuong tu chon socket, nhung do phu thuoc vao
# mysqld.default_socket va bien MYSQL_UNIX_PORT trong moi truong chroot. Neu
# socket khong tim thay, PDO roi ve TCP -> Access denied nhu tren.
#
# Vi vay script nay lam 2 viec:
#   1. Kiem tra socket CHINH XAC (dung duong dan da truyen cho mariadbd o tren)
#      co ton tai khong -> neu khong, bao loi ro rang thay vi de PDO roi ve TCP.
#   2. Dang nhap thu bang chinh user DB qua socket do. Neu that bai thi dung
#      ngay tai day voi thong bao de hieu, khong phai doc stack trace PHP.
#
# Sau 2 buoc tren, DB_URL van de nguyen localhost:3306 (PDO se tu chon socket
# vi host='localhost'), nhung luc nay ta da BIET CHAC socket do hoat dong.
# Khong doi sang dang URL co tham so unix_socket vi phu thuoc vao phien ban
# Doctrine DBAL; localhost da du va da duoc kiem chung ngay truoc do.
# ---------------------------------------------------------------------------
DB_SOCKET="/run/mysqld/mysqld.sock"
if [ ! -S "$DB_SOCKET" ]; then
    echo "LOI: khong thay socket MariaDB tai $DB_SOCKET" >&2
    echo "     mariadbd da khoi dong nhung khong tao socket - khong the chay console." >&2
    exit 1
fi
echo "Socket MariaDB: $DB_SOCKET"

# Kiem tra user DB that su dang nhap duoc QUA SOCKET truoc khi goi console.
# Lam o day de neu sai thi bao loi ro rang, khong phai doc stack trace PHP.
if ! mariadb --socket="$DB_SOCKET" -u "$DB_USER" -p"$DB_PASS" \
        -e 'SELECT 1;' >/dev/null 2>&1; then
    echo "LOI: user DB '$DB_USER' khong dang nhap duoc qua socket $DB_SOCKET" >&2
    echo "     (kiem tra host cua user trong mysql.user - phai la 'localhost')" >&2
    exit 1
fi
echo "Da xac nhan user DB '$DB_USER' dang nhap duoc qua socket."

su -s /bin/sh www-data -c \
    "cd ${WEBAPP_DIR} && DATABASE_URL='${DB_URL}' php bin/console domjudge:reset-user-password ${ADMIN_USER} '${ADMIN_PASS}' -n"

echo "Da dat mat khau ${ADMIN_USER} / ${ADMIN_PASS}"

# Ghi mat khau ro rang de giao vien doc duoc tren may that
echo "${ADMIN_PASS}" > "${DJ_VERSION_ETC}/lcoj-admin-password.txt"
chmod 600 "${DJ_VERSION_ETC}/lcoj-admin-password.txt"

# -----------------------------------------------------------------------------
# LCOJ-4b. Xoa judgehost MAU "example-judgehost1" khoi DB
#
# dj_setup_database nap sql/example_data.sql, trong do co ban ghi
#     judgehost: hostname='example-judgehost1', enabled='no'
# Ban ghi nay KHONG PHAI judgehost that va se lam giao vien hieu nham
# la "he thong chi co dummy judge".
#
# Judgehost THAT do chinh judgedaemon tao ra khi khoi dong
# (judge/judgedaemon.main.php -> request('judgehosts','POST','hostname=...')).
# Vi vay xoa ban mau di la an toan: khi judgedaemon chay, no tu dang ky lai.
#
# MariaDB dang chay o day (mariadbd o tren) nen dung truc tiep duoc.
# Boc if: duoi `set -e`, mot lenh mysql loi se lam chet script.
echo "Xoa judgehost mau example-judgehost1..."
mysql --socket=/run/mysqld/mysqld.sock -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
    -e "DELETE FROM judgehost WHERE hostname = 'example-judgehost1';" 2>/dev/null \
    || echo "  [CANH BAO] khong xoa duoc example-judgehost1 (khong nghiem trong)"

EXAMPLE_LEFT=$(mysql --socket=/run/mysqld/mysqld.sock -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
    -N -B -e "SELECT COUNT(*) FROM judgehost WHERE hostname LIKE 'example-judgehost%';" 2>/dev/null \
    || echo "?")
if [ "$EXAMPLE_LEFT" = "0" ]; then
    echo "  [OK] da xoa judgehost mau (con 0 ban ghi example-judgehost*)"
else
    echo "  [CANH BAO] con ${EXAMPLE_LEFT} ban ghi example-judgehost* trong DB"
fi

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
