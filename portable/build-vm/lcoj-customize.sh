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
# --- LCOJ: nginx / systemd / timezone ---------------------------------------
# Cac duong dan nay doc tu IMAGE THAT (base-domjudge), khong doan.
NGINX_CONF=''
for c in /etc/domjudge/nginx-conf /etc/nginx/sites-available/domjudge \
         /etc/nginx/sites-enabled/domjudge; do
    if [ -f "$c" ]; then NGINX_CONF="$c"; break; fi
done
LCOJ_WEB_PORT=8080

step() {
    echo ""
    echo "############################################################"
    echo "## $*"
    echo "############################################################"
}

# safe_mkdir: tao thu muc, chiu duoc truong hop duong dan da ton tai nhung
# KHONG phai thu muc (file thuong hoac symlink hong). mkdir -p trong truong
# hop do bao "File exists" va thoat - da lam hong buoc Bom LCOJ:
#   mkdir: cannot create directory '.../public/doc': File exists
safe_mkdir() {
    # Chuyen sang duong dan TUYET DOI truoc khi tach tung cap: neu tach tren
    # duong dan tuong doi "public/doc", vong lap se tao "/public" o goc o dia.
    local dir
    case "$1" in
        /*) dir="$1" ;;
        *)  dir="$(pwd)/$1" ;;
    esac
    # Bo dau / thua o cuoi (truoc "/" la goc)
    while [ "${dir%/}" != "$dir" ] && [ "$dir" != "/" ]; do
        dir="${dir%/}"
    done

    local cur=""
    local IFS_OLD="$IFS"
    local part
    IFS='/'
    set -f
    for part in $dir; do
        [ -n "$part" ] || continue
        cur="${cur}/${part}"
        if [ -L "$cur" ] && [ ! -d "$cur" ]; then
            echo "  [FIX] $cur la symlink hong - xoa"
            rm -f "$cur"
        elif [ -e "$cur" ] && [ ! -d "$cur" ]; then
            echo "  [FIX] $cur la file thuong - xoa"
            rm -f "$cur"
        fi
        if ! mkdir -p "$cur" 2>/dev/null; then
            echo "  [LOI] khong tao duoc $cur" >&2
            set +f
            IFS="$IFS_OLD"
            return 1
        fi
    done
    set +f
    IFS="$IFS_OLD"
    return 0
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
    safe_mkdir "${PUBLIC_DIR}/css/custom"
safe_mkdir "${PUBLIC_DIR}/js/custom"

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
    # [LUU Y] TRUOC DAY SAI: copy vao templates/lcoj/ - thu muc con.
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

        # ---- lcoj-theme.css: DOMjudge TU NAP, khong can lam gi ----
        #
        # [LUU Y] TOI DA SUA SAI O DAY (va da go ra). Truoc do toi cho rang file
        #   css/custom/lcoj-theme.css bi copy nhung khong template nao nhung
        #   -> "file chet". SU THAT KHONG PHAI VAY.
        #
        # webapp/templates/base.html.twig (template GOC cua DOMjudge) co san:
        #
        #     {% for file in customAssetFiles('css') %}
        #         <link rel="stylesheet" href="{{ asset('css/custom/' ~ file) }}">
        #     {% endfor %}
        #
        # customAssetFiles() -> DjController::getAssetFiles("css/custom")
        #   -> quet MOI file trong public/css/custom/ va tu sinh the <link>.
        #
        # => Chi can COPY file vao public/css/custom/ la xong. DOMjudge lo
        #    phan nhung. Them @import nua se nap 2 LAN (ton bang thong, co
        #    the lam CSS bi override sai thu tu).
        #
        # Xac minh: file co ton tai o dung cho khong (chong copy nham).
        if [ -f "${PUBLIC_DIR}/css/custom/lcoj-theme.css" ]; then
            echo "  [OK] css/custom/lcoj-theme.css co trong image (DOMjudge tu nap)"
        else
            echo "  [CANH BAO] khong thay css/custom/lcoj-theme.css" >&2
        fi
        if [ -d "${PUBLIC_DIR}/js/custom" ]; then
            n_js=$(find "${PUBLIC_DIR}/js/custom" -name '*.js' -type f 2>/dev/null | wc -l)
            echo "  [OK] ${n_js} file .js trong js/custom (DOMjudge tu nap)"
        fi

        # ---- VIET HOA TEN COT BANG trong PHP controller ----
        #
        # [LUU Y] TEN COT khong nam trong Twig! Chung nam trong cac Controller PHP:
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

safe_mkdir "$CLIENT_DIR"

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

# -----------------------------------------------------------------------------
# LCOJ-4a. Kiem tra judgedaemon service, restapi.secret va dong bo user MariaDB
# -----------------------------------------------------------------------------
step "LCOJ-4a. Kiem tra judgedaemon + restapi.secret + dong bo user MariaDB"

JD_UNIT_FILE=""
for u in /etc/systemd/system/domjudge-judgedaemon@.service \
         /lib/systemd/system/domjudge-judgedaemon@.service \
         /usr/lib/systemd/system/domjudge-judgedaemon@.service; do
    if [ -f "$u" ]; then
        JD_UNIT_FILE="$u"
        break
    fi
done

JD_EXEC_BIN=""
JD_ENV_FILE=""
JD_ETC_FROM_BIN=""
if [ -n "$JD_UNIT_FILE" ]; then
    echo "Unit file: $JD_UNIT_FILE"
    grep -E '^(ExecStart|EnvironmentFile|Environment|User|Group)=' "$JD_UNIT_FILE" \
        2>/dev/null | sed 's/^/  /' || true
    JD_EXEC_LINE=$(sed -n 's/^ExecStart=//p' "$JD_UNIT_FILE" | head -1 || true)
    JD_EXEC_BIN=$(printf '%s' "$JD_EXEC_LINE" | awk '{print $1}' | sed 's/^-//')
    JD_ENV_FILE=$(sed -n 's/^EnvironmentFile=//p' "$JD_UNIT_FILE" | head -1 | sed 's/^-//' || true)
else
    echo "  [CANH BAO] khong tim thay domjudge-judgedaemon@.service trong /etc|/lib|/usr/lib" >&2
fi

if [ -n "$JD_ENV_FILE" ] && [ -f "$JD_ENV_FILE" ]; then
    echo "EnvironmentFile ($JD_ENV_FILE):"
    sed 's/^/  /' "$JD_ENV_FILE" || true
fi

# User/Group THAT cua daemon. Template upstream co the dung "domjudge" hoac
# chi la UID (image nay co uid 1001). Phai doc tu unit file, khong doan.
JD_RUN_USER=""
JD_RUN_GROUP=""
if [ -n "$JD_UNIT_FILE" ] && [ -f "$JD_UNIT_FILE" ]; then
    JD_RUN_USER=$(sed -n 's/^User=//p' "$JD_UNIT_FILE" | head -1 | tr -d ' ' || true)
    JD_RUN_GROUP=$(sed -n 's/^Group=//p' "$JD_UNIT_FILE" | head -1 | tr -d ' ' || true)
fi
if [ -z "$JD_RUN_USER" ] && id domjudge >/dev/null 2>&1; then
    JD_RUN_USER="domjudge"
    JD_RUN_GROUP="domjudge"
fi
echo "User daemon (tu unit): ${JD_RUN_USER:-(khong co -> root)} / ${JD_RUN_GROUP:-(khong co)}"

if [ -n "$JD_EXEC_BIN" ] && [ -f "$JD_EXEC_BIN" ]; then
    echo "ExecStart binary: $JD_EXEC_BIN"
    JD_ETC_FROM_BIN=$(python3 - "$JD_EXEC_BIN" <<'PYEOF_JD'
import os, re, sys

paths = [sys.argv[1]]
seen = set()
found_etc = ""
candidates = [
    "/etc/domjudge/judgehost-static.php",
    "/etc/domjudge/common-config.php",
    "/usr/share/domjudge/etc/judgehost-static.php",
    "/usr/share/domjudge/etc/common-config.php",
    "/usr/lib/domjudge/judge/judgedaemon.main.php",
    "/usr/lib/domjudge/lib/init.php",
]
for p in candidates:
    if os.path.isfile(p):
        paths.append(p)

for p in paths:
    if p in seen or not os.path.isfile(p):
        continue
    seen.add(p)
    try:
        txt = open(p, encoding="utf-8", errors="ignore").read()
    except OSError:
        continue
    m = re.search(r"define\(\s*['\"]ETCDIR['\"]\s*,\s*['\"]([^'\"]+)['\"]", txt)
    if m:
        found_etc = m.group(1)
        break
    m2 = re.search(r"require(?:_once)?\s*\(?\s*['\"]([^'\"]*etc[^'\"]*\.php)['\"]", txt)
    if m2:
        cand_dir = os.path.dirname(m2.group(1))
        if os.path.isdir(cand_dir):
            found_etc = cand_dir
            break

sys.stdout.write(found_etc)
PYEOF_JD
)
    echo "  ETCDIR doc tu judgedaemon: ${JD_ETC_FROM_BIN:-(khong xac dinh)}"
fi

RA_CANDIDATES=()
add_ra_candidate() {
    _p="$1"
    [ -n "$_p" ] || return 0
    for _existing in "${RA_CANDIDATES[@]}"; do
        [ "$_existing" = "$_p" ] && return 0
    done
    RA_CANDIDATES+=("$_p")
}

if [ -n "$JD_ETC_FROM_BIN" ]; then
    add_ra_candidate "${JD_ETC_FROM_BIN}/restapi.secret"
fi
add_ra_candidate "${DJ_VERSION_ETC}/restapi.secret"
add_ra_candidate "/usr/share/domjudge/etc/restapi.secret"
add_ra_candidate "/usr/etc/domjudge/restapi.secret"
add_ra_candidate "/opt/domjudge/judgehost/etc/restapi.secret"

while IFS= read -r found_ra; do
    [ -n "$found_ra" ] || continue
    add_ra_candidate "$found_ra"
done < <(find /etc /usr/share/domjudge /usr/etc /opt -maxdepth 5 -name 'restapi.secret' 2>/dev/null || true)

RA_PRIMARY=""
for f in "${DJ_VERSION_ETC}/restapi.secret" "${RA_CANDIDATES[@]}"; do
    [ -f "$f" ] || continue
    if awk '!/^[[:space:]]*#/ && NF>=4 {ok=1; exit} END{exit !ok}' "$f" 2>/dev/null; then
        RA_PRIMARY="$f"
        break
    fi
done

if [ -z "$RA_PRIMARY" ]; then
    echo "LOI: khong tim thay file restapi.secret hop le nao trong image." >&2
    exit 1
fi
echo "File restapi.secret chuan: $RA_PRIMARY"

RA_USER="$(awk '!/^[[:space:]]*#/ && NF>=4 {print $3; exit}' "$RA_PRIMARY")"
RA_PASS="$(awk '!/^[[:space:]]*#/ && NF>=4 {print $4; exit}' "$RA_PRIMARY")"
if [ -z "$RA_USER" ] || [ -z "$RA_PASS" ]; then
    echo "LOI: khong doc duoc username/password tu $RA_PRIMARY" >&2
    exit 1
fi
echo "API user trong restapi.secret: ${RA_USER} (mat khau an)"

# Cap nhat URL -> http://127.0.0.1:8080/api/ trong file chuan va dong bo moi ban sao
RA_TMP="$(mktemp)"
awk -v url="http://127.0.0.1:${LCOJ_WEB_PORT}/api/" '
    BEGIN { FS="[ \t]+"; OFS="\t" }
    /^[[:space:]]*#/ || NF==0 { print; next }
    NF>=4 { print $1, url, $3, $4; next }
    { print }
' "$RA_PRIMARY" > "$RA_TMP"

RA_SYNCED=0
for f in "${RA_CANDIDATES[@]}"; do
    if [ -f "$f" ] || { [ -n "$JD_ETC_FROM_BIN" ] && [ "$f" = "${JD_ETC_FROM_BIN}/restapi.secret" ] && [ -d "$JD_ETC_FROM_BIN" ]; }; then
        cp -f "$RA_TMP" "$f"
        # KHONG "|| true": nuot loi chown chinh la ly do daemon khong doc duoc
        # restapi.secret (file giu owner 1001:1001 tu ban sao).
        RA_OWNER_SET=0
        if [ -n "$JD_RUN_USER" ] && id "$JD_RUN_USER" >/dev/null 2>&1; then
            if chown "${JD_RUN_USER}:${JD_RUN_GROUP:-$JD_RUN_USER}" "$f" 2>/dev/null; then
                RA_OWNER_SET=1
            fi
        elif id domjudge >/dev/null 2>&1; then
            if chown domjudge:domjudge "$f" 2>/dev/null; then
                RA_OWNER_SET=1
            fi
        fi
        if [ "$RA_OWNER_SET" -ne 1 ]; then
            echo "  [CANH BAO] khong chown duoc $f" >&2
        fi
        chmod 0640 "$f" 2>/dev/null || true
        RA_URL_NOW="$(awk '!/^[[:space:]]*#/ && NF>=4 {print $2; exit}' "$f")"
        echo "  [OK] dong bo $f -> ${RA_URL_NOW} ($(stat -c '%U:%G %a' "$f" 2>/dev/null || echo '?'))"
        TEST_USER="${JD_RUN_USER:-domjudge}"
        if [ "$TEST_USER" != "root" ] && id "$TEST_USER" >/dev/null 2>&1; then
            if ! su -s /bin/sh "$TEST_USER" -c "test -r '$f'" 2>/dev/null; then
                echo "  [LOI] user $TEST_USER khong doc duoc $f" >&2
                echo "        quyen hien tai: $(stat -c '%U:%G %a' "$f" 2>/dev/null || echo '?')" >&2
                rm -f "$RA_TMP"
                exit 1
            fi
            echo "  [OK] user $TEST_USER doc duoc $f"
        fi
        RA_SYNCED=$((RA_SYNCED + 1))
    fi
done
rm -f "$RA_TMP"

if [ "$RA_SYNCED" -eq 0 ]; then
    echo "LOI: khong cap nhat duoc file restapi.secret nao." >&2
    exit 1
fi

# Dong bo mat khau va trang thai cua user judgehost trong MariaDB khop voi restapi.secret
echo "Dong bo tai khoan '${RA_USER}' trong MariaDB voi restapi.secret..."
RA_USER_ESC="$(printf '%s' "$RA_USER" | sed "s/'/''/g")"
RA_DB_COUNT=$(mysql --socket=/run/mysqld/mysqld.sock -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
    -N -B -e "SELECT COUNT(*) FROM user WHERE username = '${RA_USER_ESC}';" 2>/dev/null || echo "0")

if [ "${RA_DB_COUNT:-0}" -ge 1 ] 2>/dev/null; then
    mysql --socket=/run/mysqld/mysqld.sock -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
        -e "UPDATE user SET enabled = 1 WHERE username = '${RA_USER_ESC}';" 2>/dev/null || true
    RA_PASS_TMP="$(mktemp)"
    printf '%s' "$RA_PASS" > "$RA_PASS_TMP"
    chown root:www-data "$RA_PASS_TMP" 2>/dev/null || true
    chmod 0640 "$RA_PASS_TMP"
    su -s /bin/sh www-data -c \
        "cd '${WEBAPP_DIR}' && DATABASE_URL='${DB_URL}' php bin/console domjudge:reset-user-password '${RA_USER}' \"\$(cat '${RA_PASS_TMP}')\" -n"
    rm -f "$RA_PASS_TMP"
    echo "  [OK] da kich hoat va dong bo mat khau user '${RA_USER}' trong MariaDB"
    mysql --socket=/run/mysqld/mysqld.sock -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
        -e "SELECT u.userid, u.username, u.enabled, GROUP_CONCAT(r.dj_role) AS roles
              FROM user u
              LEFT JOIN userrole ur ON u.userid = ur.userid
              LEFT JOIN role r ON ur.roleid = r.roleid
             WHERE u.username = '${RA_USER_ESC}'
             GROUP BY u.userid;" 2>/dev/null | sed 's/^/  /' || true
else
    echo "  [CANH BAO] khong thay user '${RA_USER}' trong bang user cua MariaDB" >&2
fi

# ---- 4a.2 Du lieu cham bai mau cho CI (problem + testcase) -----------------
# CI phai chung minh chuoi "nop bai -> compile -> chay -> so sanh -> verdict"
# hoat dong that. Du lieu toi thieu: contest, team, category, problem,
# contestproblem, testcase va testcase_content (noi dung in/out nam trong DB,
# khong phai file - xem Entity/TestcaseContent.php). Tao bang SQL truc tiep
# vi API import problem doi upload ZIP.
echo "--- 4a.2 Du lieu cham bai mau (problem 'lcoj-smoke') ---"

DBQ() {
    mysql --socket="$DB_SOCKET" -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" "$@"
}

# Chan doan: in thong tin ket noi THAT truoc khi INSERT de biet neu fail
echo "     DB: socket=$DB_SOCKET user=$DB_USER db=$DB_NAME"
DB_PROBE=$(DBQ -N -B -e "SELECT CONCAT('ok ', VERSION(), ' db=', DATABASE());" 2>&1 || true)
echo "     probe: ${DB_PROBE}"
DB_TABLES=$(DBQ -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB_NAME' AND table_name IN ('contest','problem','team','testcase','testcase_content','executable','language');" 2>&1 || echo "?")
echo "     so bang can thiet tim thay: ${DB_TABLES}/7"
# In schema THAT cua DB trong image. Khong doan tu source: ban cai trong
# base image co the khac tag ma ta dang doc, va loi 1364/1054 chi lo ra
# tung cai mot qua moi lan build. Biet truoc thi sua mot lan.
echo "--- Schema THAT (cot NOT NULL khong co DEFAULT) ---"
DBQ -N -B -e "SELECT CONCAT(table_name,'.',column_name,' : ',column_type)
  FROM information_schema.columns
 WHERE table_schema='$DB_NAME'
   AND table_name IN ('contest','problem','team','testcase','testcase_content',
                      'contestproblem','team_category','language','executable')
   AND is_nullable='NO' AND column_default IS NULL AND extra NOT LIKE '%auto_increment%'
 ORDER BY table_name, ordinal_position;" 2>/dev/null | sed 's/^/     /' || true

echo "--- Cot cua testcase va contestproblem (kiem tra ten that) ---"
for t in testcase contestproblem; do
    echo "     [$t] $(DBQ -N -B -e "SELECT GROUP_CONCAT(column_name ORDER BY ordinal_position)
        FROM information_schema.columns WHERE table_schema='$DB_NAME' AND table_name='$t';" 2>/dev/null || echo '?')"
done

SQL_ERR=$(DBQ 2>&1 <<'SQL_CONTEST'
INSERT INTO contest
    (externalid, name, shortname,
     activatetime, starttime, endtime,
     activatetime_string, starttime_string, endtime_string,
     starttime_enabled, enabled, process_balloons, public, b)
SELECT 'lcoj-smoke-contest', 'LCOJ Smoke Contest', 'lcojsmoke',
       UNIX_TIMESTAMP(DATE_SUB(NOW(), INTERVAL 2 HOUR)),
       UNIX_TIMESTAMP(DATE_SUB(NOW(), INTERVAL 1 HOUR)),
       UNIX_TIMESTAMP(DATE_ADD(NOW(), INTERVAL 6 HOUR)),
       DATE_FORMAT(DATE_SUB(NOW(), INTERVAL 2 HOUR), '%Y-%m-%d %H:%i:%s'),
       DATE_FORMAT(DATE_SUB(NOW(), INTERVAL 1 HOUR), '%Y-%m-%d %H:%i:%s'),
       DATE_FORMAT(DATE_ADD(NOW(), INTERVAL 6 HOUR), '%Y-%m-%d %H:%i:%s'),
       1, 1, 0, 0, 0
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM contest WHERE externalid = 'lcoj-smoke-contest');
SQL_CONTEST
) || true
[ -n "$SQL_ERR" ] && echo "  [SQL contest] $SQL_ERR"

SMOKE_CID=$(DBQ -N -B -e "SELECT cid FROM contest WHERE externalid='lcoj-smoke-contest' LIMIT 1;" 2>/dev/null || echo "")
if [ -n "$SMOKE_CID" ]; then
    echo "  [OK] contest lcoj-smoke-contest cid=$SMOKE_CID"
else
    echo "  [CANH BAO] khong tao duoc contest smoke" >&2
fi

DBQ <<'SQL_CAT' || echo "  [SQL sql_cat] loi khi insert"
INSERT INTO team_category (categoryid, name, sortorder, color, visible)
SELECT 90, 'LCOJ Smoke', 90, '#000000', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM team_category WHERE categoryid = 90);
SQL_CAT

DBQ <<'SQL_TEAM' || echo "  [SQL sql_team] loi khi insert"
INSERT INTO team (teamid, externalid, name, categoryid, enabled)
SELECT 90, 'lcoj-smoke-team', 'LCOJ Smoke Team', 90, 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM team WHERE teamid = 90);
SQL_TEAM

DBQ <<'SQL_PROB' || echo "  [SQL sql_prob] loi khi insert"
-- types=1 la TYPE_PASS_FAIL (Problem::TYPE_PASS_FAIL). Migration
-- Version20250323190305 them cot nay dang INT NOT NULL KHONG DEFAULT,
-- nen bat buoc phai truyen, khong thi INSERT loi 1364.
INSERT INTO problem (probid, externalid, name, timelimit, memlimit, outputlimit,
                     special_run, special_compare, types)
SELECT 90, 'lcoj-smoke', 'LCOJ Smoke A+B', 5, 262144, 4096,
       'run', 'compare', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM problem WHERE probid = 90);
SQL_PROB

DBQ <<'SQL_CP' || echo "  [SQL sql_cp] loi khi insert"
-- lazy_eval_results: ban goc DEFAULT NULL, nhung mot so ban DB dat NOT NULL
-- (loi 1364 da gap that). Truyen tuong minh 0 de an toan ca hai truong hop.
INSERT INTO contestproblem (cid, probid, shortname, points, allow_submit, allow_judge, color, lazy_eval_results)
SELECT c.cid, 90, 'A', 1, 1, 1, '#4b4bff', 0
FROM contest c WHERE c.externalid = 'lcoj-smoke-contest'
  AND NOT EXISTS (SELECT 1 FROM contestproblem cp WHERE cp.cid = c.cid AND cp.probid = 90);
SQL_CP

# testcase: ten cot la "rank" (khong phai ranknumber), KHONG co orig_input_filename
DBQ <<'SQL_TC' || echo "  [SQL sql_tc] loi khi insert"
-- Cot ten la ranknumber (migration Version20201122080505 doi tu 'rank')
INSERT INTO testcase (testcaseid, probid, ranknumber, description, sample)
SELECT 90, 90, 1, 'lcoj smoke 1', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM testcase WHERE testcaseid = 90);
SQL_TC

# Noi dung testcase: bang testcase_content, PK la testcaseid
SQL_ERR2=$(DBQ 2>&1 <<'SQL_TCC'
INSERT INTO testcase_content (testcaseid, input, output)
SELECT 90, '2 3', '5' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM testcase_content WHERE testcaseid = 90);
SQL_TCC
) || true
[ -n "$SQL_ERR2" ] && echo "  [SQL testcase_content] $SQL_ERR2"

# md5sum phai khop noi dung that (tinh bang printf, khong co newline thua)
SMOKE_MD5_IN=$(printf '2 3' | md5sum | cut -d' ' -f1)
SMOKE_MD5_OUT=$(printf '5' | md5sum | cut -d' ' -f1)
DBQ -e "UPDATE testcase SET md5sum_input='${SMOKE_MD5_IN}', md5sum_output='${SMOKE_MD5_OUT}' WHERE testcaseid=90;" 2>&1 | sed 's/^/     /' || true

# Kiem chung du lieu phai that su ton tai
SMOKE_TC=$(DBQ -N -B -e "SELECT COUNT(*) FROM testcase_content WHERE testcaseid=90;" 2>/dev/null || echo "0")
SMOKE_IN=$(DBQ -N -B -e "SELECT input FROM testcase_content WHERE testcaseid=90 LIMIT 1;" 2>/dev/null || echo "")
SMOKE_MD5_DB=$(DBQ -N -B -e "SELECT md5sum_input FROM testcase WHERE testcaseid=90 LIMIT 1;" 2>/dev/null || echo "")
SMOKE_CP=$(DBQ -N -B -e "SELECT COUNT(*) FROM contestproblem cp JOIN contest c ON c.cid=cp.cid WHERE c.externalid='lcoj-smoke-contest' AND cp.probid=90;" 2>/dev/null || echo "0")
SMOKE_TEAM=$(DBQ -N -B -e "SELECT COUNT(*) FROM team WHERE externalid='lcoj-smoke-team';" 2>/dev/null || echo "0")
if [ "${SMOKE_TC:-0}" -ge 1 ] 2>/dev/null && [ "${SMOKE_CP:-0}" -ge 1 ] 2>/dev/null \
        && [ "${SMOKE_TEAM:-0}" -ge 1 ] 2>/dev/null; then
    echo "  [OK] testcase_content=${SMOKE_TC}, input='${SMOKE_IN}', md5=${SMOKE_MD5_DB}"
    echo "  [OK] contestproblem cid=${SMOKE_CID} probid=90 ('A'), team lcoj-smoke-team"
    if [ "$SMOKE_MD5_DB" != "$SMOKE_MD5_IN" ]; then
        echo "  [CANH BAO] md5 trong DB ($SMOKE_MD5_DB) khac md5 noi dung ($SMOKE_MD5_IN)" >&2
    fi
else
    echo "LOI: du lieu cham bai mau khong day du (tc=${SMOKE_TC}, cp=${SMOKE_CP}, team=${SMOKE_TEAM})" >&2
    exit 1
fi

echo "--- Ngon ngu co san trong DB ---"
DBQ -N -B -e "SELECT langid, name, allow_submit, allow_judge FROM language ORDER BY langid;" 2>/dev/null \
    | sed 's/^/     /' || echo "     (khong doc duoc bang language)"

# Phai co it nhat mot ngon ngu bien dich duoc (cpp/c) VA executable 'compile'
# trong DB. Neu thieu, bai nop se khong bao gio duoc cham: judgehost se bao
# "no valid compile script" hoac "language not found", va smoke S4d se fail
# sau 60s voi thong bao kho hieu. Kiem ngay tai day.
SMOKE_LANG=$(DBQ -N -B -e "SELECT COUNT(*) FROM language WHERE langid IN ('cpp','cpp20','cpp17','c') AND allow_submit=1 AND allow_judge=1;" 2>/dev/null || echo "0")
# execid la TEN script (cpp, java...), type moi la LOAI (compile/run/compare).
# Kiem theo type, va kiem them: ngon ngu C++ phai tro toi mot compile script
# CO THAT trong bang executable - day moi la dieu kien de cham duoc bai.
SMOKE_COMPILE_SCRIPT=$(DBQ -N -B -e "SELECT COUNT(*) FROM executable WHERE type='compile';" 2>/dev/null || echo "0")
SMOKE_CPP_SCRIPT=$(DBQ -N -B -e "SELECT l.compile_script FROM language l WHERE l.langid='cpp';" 2>/dev/null || echo "")
# compile_script co ton tai trong executable?
SMOKE_CPP_OK=0
if [ -n "$SMOKE_CPP_SCRIPT" ]; then
    SMOKE_CPP_OK=$(DBQ -N -B -e "SELECT COUNT(*) FROM executable WHERE execid='${SMOKE_CPP_SCRIPT}' AND type='compile';" 2>/dev/null || echo "0")
fi
echo "  ngon ngu C/C++ nop duoc : ${SMOKE_LANG}"
echo "  executable type=compile : ${SMOKE_COMPILE_SCRIPT}"
echo "  compile_script cua cpp : '${SMOKE_CPP_SCRIPT}' (co trong executable: ${SMOKE_CPP_OK})"
echo "--- Danh sach executable trong DB (execid|type) ---"
EXE_LIST=$(DBQ -N -B -e "SELECT CONCAT(execid,'|',type) FROM executable ORDER BY type, execid LIMIT 40;" 2>&1 | tr '\\n' ' ' || true)
echo "     ${EXE_LIST:-(trong / loi)}"
echo "--- Type cua executable ---"
DBQ -N -B -e "SELECT CONCAT('type=',type,' count=',COUNT(*)) FROM executable GROUP BY type;" 2>&1 | sed 's/^/     /' || true
# Chi can 1 ngon ngu nop duoc + co executable 'compile'. run/compare co the
# nam trong chinh zip cua compile tren ban DOMjudge moi (execid khac ten).
if [ "${SMOKE_LANG:-0}" -ge 1 ] 2>/dev/null \
        && [ "${SMOKE_COMPILE_SCRIPT:-0}" -ge 1 ] 2>/dev/null \
        && [ "${SMOKE_CPP_OK:-0}" -ge 1 ] 2>/dev/null; then
    echo "  [OK] du dieu kien cham bai (language cpp -> compile script co that)"
else
    echo "LOI: khong cham duoc bai" >&2
    echo "     language=${SMOKE_LANG} compile(type)=${SMOKE_COMPILE_SCRIPT} cpp_script_ok=${SMOKE_CPP_OK}" >&2
    exit 1
fi

cleanup_mariadb
MARIADB_PID=""
trap 'echo "[ERROR] lcoj-customize.sh that bai tai dong $LINENO: $BASH_COMMAND" >&2' ERR

# Don cache sau khi console chay
rm -rf /var/cache/domjudge/* 2>/dev/null || true
chown -R domjudge:www-data /var/cache/domjudge 2>/dev/null || true
chmod 0770 /var/cache/domjudge 2>/dev/null || true

# -----------------------------------------------------------------------------
# LCOJ-4b. SUA 3 LOI GOC TRONG IMAGE
# -----------------------------------------------------------------------------
# Vi sao can khoi nay:
#   portable/build-vm/guest-install.sh (build tu dau) da co 6.3c/8.4c/8.5b,
#   NHUNG workflow build-portable-windows.yml KHONG chay guest-install.sh -
#   no tai base-domjudge-v1 da cai san roi chay CHINH script nay (chroot).
# -----------------------------------------------------------------------------
step "LCOJ-4b. Sua 3 loi goc (nginx 8080 / judgehost / mui gio)"

# ---- 4b.1 nginx nghe 8080 + absolute_redirect off --------------------------
echo "--- 4b.1 nginx: listen 80 -> ${LCOJ_WEB_PORT} ---"
if [ -z "$NGINX_CONF" ]; then
    echo "LOI: khong tim thay file cau hinh nginx cua domjudge trong image." >&2
    echo "     Da thu: /etc/domjudge/nginx-conf, /etc/nginx/sites-available/domjudge" >&2
    exit 1
fi
echo "     file: $NGINX_CONF"

if grep -qE '^[[:space:]]*listen[[:space:]]+80;' "$NGINX_CONF"; then
    sed -i -E "s|^([[:space:]]*)listen[[:space:]]+80;|\\1listen ${LCOJ_WEB_PORT};|" "$NGINX_CONF"
    echo "  [OK] listen 80 -> listen ${LCOJ_WEB_PORT}"
elif grep -qE "^[[:space:]]*listen[[:space:]]+${LCOJ_WEB_PORT};" "$NGINX_CONF"; then
    echo "  [OK] da o cong ${LCOJ_WEB_PORT} tu truoc"
else
    echo "LOI: khong thay dong 'listen 80;' lan 'listen ${LCOJ_WEB_PORT};'" >&2
    grep -nE '^[[:space:]]*listen' "$NGINX_CONF" >&2 || true
    exit 1
fi

if grep -qE '^[[:space:]]*listen[[:space:]]+\[::\]:80;' "$NGINX_CONF"; then
    sed -i -E "s|^([[:space:]]*)listen[[:space:]]+\\[::\\]:80;|\\1listen [::]:${LCOJ_WEB_PORT};|" "$NGINX_CONF"
    echo "  [OK] listen [::]:80 -> [::]:${LCOJ_WEB_PORT}"
fi

# absolute_redirect off: nginx tra Location TUONG DOI -> trinh duyet giu
# nguyen host:port hien tai -> khong bao gio mat cong.
if ! grep -q 'absolute_redirect off;' "$NGINX_CONF"; then
    sed -i '0,/^[[:space:]]*server[[:space:]]*{/s||&\n\tabsolute_redirect off;|' "$NGINX_CONF"
fi
if grep -q 'absolute_redirect off;' "$NGINX_CONF"; then
    echo "  [OK] absolute_redirect off"
else
    echo "  [CANH BAO] khong chen duoc absolute_redirect off" >&2
fi

LISTEN_LINE=$(grep -nE '^[[:space:]]*listen' "$NGINX_CONF" | head -3 | tr '\n' ' ')
echo "     listen hien tai: ${LISTEN_LINE}"
if ! grep -qE "^[[:space:]]*listen[[:space:]]+${LCOJ_WEB_PORT};" "$NGINX_CONF"; then
    echo "LOI: nginx KHONG nghe ${LCOJ_WEB_PORT} - QEMU forward se that bai." >&2
    exit 1
fi

# ---- 4b.2 HTTP_HOST + SERVER_PORT cho moi khoi fastcgi --------------------
echo "--- 4b.2 fastcgi: HTTP_HOST + SERVER_PORT ---"

NGINX_INNER=''
for c in /etc/domjudge/nginx-conf-inner /etc/nginx/snippets/domjudge-inner; do
    if [ -f "$c" ]; then NGINX_INNER="$c"; break; fi
done

FCGI_TARGETS=""
for f in "$NGINX_INNER" "$NGINX_CONF"; do
    [ -n "$f" ] || continue
    [ -f "$f" ] || continue
    grep -q 'include[[:space:]]\+fastcgi_params;' "$f" || continue
    FCGI_TARGETS="$FCGI_TARGETS $f"
done

if [ -z "$FCGI_TARGETS" ]; then
    echo "  [CANH BAO] khong file nao co 'include fastcgi_params;'" >&2
    echo "             -> khong ghi de duoc HTTP_HOST/SERVER_PORT." >&2
else
    for f in $FCGI_TARGETS; do
        if ! grep -qE '^[[:space:]]*fastcgi_param[[:space:]]+SERVER_PORT[[:space:]]+\$server_port;' "$f"; then
            sed -i -E 's|^([[:space:]]*)include[[:space:]]+fastcgi_params;|\1include fastcgi_params;\n\1fastcgi_param HTTP_HOST $http_host;\n\1fastcgi_param SERVER_PORT $server_port;|' "$f"
        fi
        echo "     $f"
        grep -nE '^[[:space:]]*(include[[:space:]]+fastcgi_params|fastcgi_param[[:space:]]+(HTTP_HOST|SERVER_PORT))' "$f" | sed 's/^/       /'
    done
fi

# ---- 4b.3 Bo site default + bat site domjudge -----------------------------
echo "--- 4b.3 bat site nginx ---"
rm -f /etc/nginx/sites-enabled/default
ln -sfn "$NGINX_CONF" /etc/nginx/sites-enabled/domjudge 2>/dev/null || true

# ---- 4b.4 Xac nhan lai restapi.secret -------------------------------------
echo "--- 4b.4 restapi.secret ---"
for f in "${RA_CANDIDATES[@]}"; do
    [ -f "$f" ] || continue
    echo "     $f -> $(awk '!/^[[:space:]]*#/ && NF>=4 {print $2, $3; exit}' "$f") ($(stat -c '%U:%G %a' "$f" 2>/dev/null || echo '?'))"
done

# ---- 4b.5 DROP-IN systemd: thu tu boot + tu khoi phuc ---------------------
echo "--- 4b.5 drop-in cho domjudge-judgedaemon@.service ---"
JD_DROPIN_DIR='/etc/systemd/system/domjudge-judgedaemon@.service.d'
mkdir -p "$JD_DROPIN_DIR"

# Tim unit php-fpm THUC TE trong image (khong gia dinh 8.2).
PHPFPM_UNIT=''
for u in /lib/systemd/system/php*-fpm.service /usr/lib/systemd/system/php*-fpm.service; do
    if [ -f "$u" ]; then PHPFPM_UNIT=$(basename "$u"); break; fi
done
if [ -z "$PHPFPM_UNIT" ]; then
    PHPFPM_UNIT='php8.2-fpm.service'
    echo "  [CANH BAO] khong thay unit php-fpm; dung mac dinh $PHPFPM_UNIT" >&2
fi
echo "     php-fpm unit: $PHPFPM_UNIT"

cat > "${JD_DROPIN_DIR}/override.conf" <<DROPIN_EOF
[Unit]
After=network-online.target mariadb.service nginx.service ${PHPFPM_UNIT}
Wants=network-online.target mariadb.service nginx.service ${PHPFPM_UNIT}
StartLimitIntervalSec=0

[Service]
TimeoutStartSec=150
ExecStartPre=/bin/sh -c 'for i in \$\$(seq 1 120); do code=\$\$(curl -s -o /dev/null -w "%%{http_code}" -m 3 http://127.0.0.1:${LCOJ_WEB_PORT}/login || true); [ "\$\$code" = "200" ] && exit 0; sleep 1; done; exit 1'
Restart=always
RestartSec=5
# Ghi ca ra console (serial) de khi QEMU bi kill van con dau vet trong
# file -serial, khong phu thuoc vao journald flush.
StandardOutput=journal+console
StandardError=journal+console
DROPIN_EOF

if [ ! -s "${JD_DROPIN_DIR}/override.conf" ]; then
    echo "LOI: khong ghi duoc ${JD_DROPIN_DIR}/override.conf" >&2
    exit 1
fi
echo "  [OK] da ghi ${JD_DROPIN_DIR}/override.conf"
sed 's/^/     /' "${JD_DROPIN_DIR}/override.conf"

# Dam bao symlink enable cho instance @0 ton tai trong multi-user.target.wants
if [ -n "$JD_UNIT_FILE" ] && [ ! -e /etc/systemd/system/multi-user.target.wants/domjudge-judgedaemon@0.service ]; then
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sf "$JD_UNIT_FILE" /etc/systemd/system/multi-user.target.wants/domjudge-judgedaemon@0.service
    echo "  [OK] da tao symlink multi-user.target.wants/domjudge-judgedaemon@0.service -> $JD_UNIT_FILE"
fi

# ---- 4b.6 Mui gio: Asia/Ho_Chi_Minh --------------------------------------
echo "--- 4b.6 hostname + mui gio ---"
echo 'lcoj-base' > /etc/hostname
if grep -q '^127.0.1.1' /etc/hosts 2>/dev/null; then
    sed -i 's/^127\.0\.1\.1.*/127.0.1.1\tlcoj-base/' /etc/hosts
else
    echo '127.0.1.1	lcoj-base' >> /etc/hosts
fi
echo "     /etc/hostname  : $(cat /etc/hostname)"
echo "     /etc/hosts     : $(grep -E '^127.0.1.1' /etc/hosts)"

echo "--- 4b.6b mui gio Asia/Ho_Chi_Minh ---"
echo 'Asia/Ho_Chi_Minh' > /etc/timezone
ln -sfn /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
echo "     /etc/timezone  : $(cat /etc/timezone)"
echo "     /etc/localtime : $(readlink -f /etc/localtime)"

# -----------------------------------------------------------------------------
# LCOJ-4b.7. Group/user sandbox cho runguard (loi "invalid groupname")
# -----------------------------------------------------------------------------
# LOI THAT (Internal error e1, "building failed with exitcode 255"):
#   /usr/bin/runguard: invalid groupname or ID specified: `domjudge-run'
#
# configure.ac dong 154-156: khi khong truyen --with-rungroup thi
#   RUNGROUP = RUNUSER            -> RUNGROUP = "domjudge-run"
# guest-install.sh lai tao user domjudge-run-N voi "-g nogroup" va CO TINH
# khong tao group "domjudge-run". Hau qua:
#   - judgedaemon dat RUNUSER="domjudge-run-0", RUNGROUP="domjudge-run"
#   - version_check.sh / compile.sh goi runguard voi -u "$RUNUSER"
#     (mot so loi goi khong kem -g)
#   - runguard.cc dong 1296-1304: neu co -u ma thieu -g thi lay group =
#     ten user, roi groupid() tra -1 -> "invalid groupname or ID"
#   - runguard thoat 255 -> "Building executable ... failed"
#   - DOMjudge ghi Internal error e1, bai nop treo PENDING
#
# Sua: tao group he thong domjudge-run, dua MOI user sandbox vao group do,
# va kiem tra lai bang chinh cac lenh ma runguard dung (getent group/user).
step "LCOJ-4b.7. Group va user sandbox cho runguard (domjudge-run)"

SANDBOX_CORES=4
JD_SANDBOX_GROUP="domjudge-run"

# 1. Group he thong domjudge-run
if getent group "$JD_SANDBOX_GROUP" >/dev/null 2>&1; then
    echo "  [OK] group $JD_SANDBOX_GROUP da ton tai: $(getent group "$JD_SANDBOX_GROUP")"
else
    if groupadd --system "$JD_SANDBOX_GROUP"; then
        echo "  [OK] da tao group he thong $JD_SANDBOX_GROUP: $(getent group "$JD_SANDBOX_GROUP")"
    else
        echo "LOI: khong tao duoc group $JD_SANDBOX_GROUP" >&2
        exit 1
    fi
fi
JD_RUN_GID="$(getent group "$JD_SANDBOX_GROUP" | cut -d: -f3)"
if [ -z "$JD_RUN_GID" ]; then
    echo "LOI: group $JD_SANDBOX_GROUP khong co GID" >&2
    exit 1
fi
echo "     GID cua $JD_SANDBOX_GROUP = $JD_RUN_GID"

# 2. User sandbox domjudge-run-0..SANDBOX_CORES-1, moi user thuoc group tren
i=0
while [ "$i" -lt "$SANDBOX_CORES" ]; do
    U="domjudge-run-$i"
    if id -u "$U" >/dev/null 2>&1; then
        CUR_GID="$(id -g "$U")"
        if [ "$CUR_GID" = "$JD_RUN_GID" ]; then
            echo "  [OK] $U da thuoc group $JD_SANDBOX_GROUP (gid=$CUR_GID)"
        else
            if usermod -g "$JD_SANDBOX_GROUP" "$U"; then
                echo "  [OK] $U: doi group $CUR_GID -> $JD_SANDBOX_GROUP (gid=$JD_RUN_GID)"
            else
                echo "LOI: khong doi duoc group cua $U" >&2
                exit 1
            fi
        fi
    else
        if useradd --system --no-create-home --home-dir /nonexistent \
                --shell /usr/sbin/nologin -g "$JD_SANDBOX_GROUP" "$U"; then
            echo "  [OK] da tao user $U (group $JD_SANDBOX_GROUP)"
        else
            echo "LOI: khong tao duoc user $U" >&2
            exit 1
        fi
    fi
    # Shell khai bao phai ton tai, neu khong runguard/exec se fail kho hieu
    if [ ! -x /usr/sbin/nologin ] && [ ! -x /bin/false ]; then
        echo "LOI: khong co /usr/sbin/nologin lan /bin/false" >&2
        exit 1
    fi
    i=$((i + 1))
done

# 3. Kiem tra lai bang dung cac ham ma runguard dung (groupid/userid =
#    getgrnam/getpwnam). Neu thieu, dung NGAY tai day thay vi de CI phat
#    hien sau 20 phut boot.
MISSING=0
if ! getent group "$JD_SANDBOX_GROUP" >/dev/null 2>&1; then
    echo "  [FAIL] getent group $JD_SANDBOX_GROUP that bai" >&2
    MISSING=1
fi
i=0
while [ "$i" -lt "$SANDBOX_CORES" ]; do
    U="domjudge-run-$i"
    if ! getent passwd "$U" >/dev/null 2>&1; then
        echo "  [FAIL] getent passwd $U that bai (runguard se bao invalid username)" >&2
        MISSING=1
    fi
    if ! id -Gn "$U" 2>/dev/null | tr ' ' '\n' | grep -qx "$JD_SANDBOX_GROUP"; then
        echo "  [FAIL] $U khong thuoc group $JD_SANDBOX_GROUP" >&2
        MISSING=1
    fi
    i=$((i + 1))
done
if [ "$MISSING" -ne 0 ]; then
    echo "LOI: cau hinh user/group sandbox chua dung - runguard se fail" >&2
    exit 1
fi
echo "  [OK] ca $SANDBOX_CORES user sandbox thuoc group $JD_SANDBOX_GROUP"

# 4. Bang chung ro rang trong log build
echo "     getent group  $JD_SANDBOX_GROUP : $(getent group "$JD_SANDBOX_GROUP")"
i=0
while [ "$i" -lt "$SANDBOX_CORES" ]; do
    U="domjudge-run-$i"
    printf '     %-16s uid=%s gid=%s groups=%s\n' "$U" "$(id -u "$U")" "$(id -g "$U")" "$(id -Gn "$U" | tr ' ' ',')"
    i=$((i + 1))
done

# -----------------------------------------------------------------------------
# LCOJ-4b.8. Thu muc chroot va quyen cho runguard
# -----------------------------------------------------------------------------
# runguard chay compile.sh / testcase_run.sh trong chroot. Thu muc chroot phai
# ton tai, thuoc domjudge:domjudge, va co /proc de mount bind. Thieu quyen o
# day cung sinh "Building executable ... failed" voi exitcode khac 255.
CHROOT_DIR="/chroot/domjudge"
step "LCOJ-4b.8. Thu muc chroot va quyen cho runguard (${CHROOT_DIR})"

safe_mkdir "$CHROOT_DIR"
safe_mkdir "${CHROOT_DIR}/proc"
safe_mkdir "${CHROOT_DIR}/tmp"
safe_mkdir "${CHROOT_DIR}/dev"
# KHONG dung "chown -R": cay chroot co the chua file setuid (runguard/chroot
# binaries) va thu muc he thong ma viec doi owner hang loat se pha quyen.
# chroot-startstop.sh cung khong chown vao chroot, nen chi can thư muc goc
# thuoc domjudge va 3 thu muc mount point ton tai.
chown domjudge:domjudge "$CHROOT_DIR" 2>/dev/null || true
chmod 755 "$CHROOT_DIR" 2>/dev/null || true
echo "  [OK] $CHROOT_DIR: $(stat -c '%U:%G %a' "$CHROOT_DIR" 2>/dev/null || echo '?')"
echo "     chroot/proc   : $(stat -c '%U:%G %a' "${CHROOT_DIR}/proc" 2>/dev/null || echo '?')"
echo "     chroot/tmp    : $(stat -c '%U:%G %a' "${CHROOT_DIR}/tmp" 2>/dev/null || echo '?')"

# compile.sh/run scripts phai thuc thi duoc boi user sandbox qua sudo runguard
JD_LIBJUDGEDIR="/usr/lib/domjudge/judge"
JD_BINDIR="/usr/bin"
echo "--- Cong cu bien dich trong chroot ---"
for tool in "${JD_BINDIR}/runguard" "${JD_BINDIR}/judgedaemon"; do
    if [ -x "$tool" ]; then
        echo "  [OK] $tool (thuc thi duoc)"
    else
        echo "  [CANH BAO] $tool khong ton tai hoac khong thuc thi duoc" >&2
    fi
done
for script in "${JD_LIBJUDGEDIR}/compile.sh" "${JD_LIBJUDGEDIR}/testcase_run.sh" \
              "${JD_LIBJUDGEDIR}/version_check.sh" "${JD_LIBJUDGEDIR}/chroot-startstop.sh"; do
    if [ -f "$script" ]; then
        chmod 755 "$script" 2>/dev/null || true
        echo "  [OK] $script (chmod 755)"
    else
        echo "  [CANH BAO] thieu $script" >&2
    fi
done

# sudoers: runguard phai duoc domjudge chay bang root khong mat khau
SUDOERS_JD="/etc/sudoers.d/domjudge"
if [ -f "$SUDOERS_JD" ]; then
    echo "  [OK] $SUDOERS_JD: $(stat -c '%U:%G %a' "$SUDOERS_JD")"
else
    echo "  [CANH BAO] thieu $SUDOERS_JD - runguard se khong chay duoc" >&2
fi

# -----------------------------------------------------------------------------
# LCOJ-4c. Quyen ghi affiliations/upload + va loi ten file rong /.png khi add
# -----------------------------------------------------------------------------
step "LCOJ-4c. Quyen thu muc upload affiliations va controller logo"

safe_mkdir "${PUBLIC_DIR}/images/affiliations"
safe_mkdir "${PUBLIC_DIR}/images/teams"
chown -R www-data:www-data "${PUBLIC_DIR}/images/affiliations" "${PUBLIC_DIR}/images/teams"
chmod -R 775 "${PUBLIC_DIR}/images/affiliations" "${PUBLIC_DIR}/images/teams"
echo "  [OK] ${PUBLIC_DIR}/images/affiliations: $(stat -c '%U:%G %a' "${PUBLIC_DIR}/images/affiliations")"

if [ -d "${WEBAPP_DIR}/var" ]; then
    chown -R www-data:www-data "${WEBAPP_DIR}/var"
    chmod -R 775 "${WEBAPP_DIR}/var"
    echo "  [OK] ${WEBAPP_DIR}/var: $(stat -c '%U:%G %a' "${WEBAPP_DIR}/var")"
fi

# Kiem tra quyen ghi thuc te duoi user www-data
if ! su -s /bin/sh www-data -c "test -w '${PUBLIC_DIR}/images/affiliations'" 2>/dev/null; then
    echo "LOI: user www-data KHONG co quyen ghi vao ${PUBLIC_DIR}/images/affiliations" >&2
    exit 1
fi
echo "  [OK] da xac minh www-data ghi duoc vao ${PUBLIC_DIR}/images/affiliations"

# Kiem tra va va truong hop upload logo o /jury/affiliations/add sinh ten file rong /.png
AFF_CTRL="${WEBAPP_DIR}/src/Controller/Jury/TeamAffiliationController.php"
BASE_CTRL="${WEBAPP_DIR}/src/Controller/BaseController.php"
echo "--- Kiem tra luong upload logo trong TeamAffiliationController ---"
if [ -f "$AFF_CTRL" ]; then
    cp -f "$AFF_CTRL" "${AFF_CTRL}.lcoj-orig" 2>/dev/null || true
    python3 - "$AFF_CTRL" "$BASE_CTRL" <<'PYEOF_AFF'
import os, re, sys

aff_path, base_path = sys.argv[1], sys.argv[2]
src = open(aff_path, encoding="utf-8").read()
base_src = open(base_path, encoding="utf-8").read() if os.path.isfile(base_path) else ""

# In cac dong lien quan de chan doan trong log build
lines = src.splitlines()
print("  [INFO] TeamAffiliationController.php (%d dong):" % len(lines))
for idx, ln in enumerate(lines, 1):
    low = ln.lower()
    if any(k in low for k in ("addaction", "editaction", "logo", "affiliation", "saveentity", "flush", "persist", "copy", "asset")):
        print("    L%d: %s" % (idx, ln))

# Tim them noi nao goi ->copy( hoac assetPath(..., 'affiliation', ...) trong src/
webapp_src = os.path.dirname(os.path.dirname(os.path.dirname(aff_path)))
for root_dir, _, files in os.walk(webapp_src):
    for fn in sorted(files):
        if not fn.endswith(".php"):
            continue
        fp = os.path.join(root_dir, fn)
        try:
            ftxt = open(fp, encoding="utf-8", errors="ignore").read()
        except OSError:
            continue
        if "affiliation" in ftxt.lower() and ("->copy(" in ftxt or "logo" in ftxt.lower() or "assetpath" in ftxt.lower()):
            for i, fln in enumerate(ftxt.splitlines(), 1):
                low = fln.lower()
                if "->copy(" in low or ("affiliation" in low and ("asset" in low or "logo" in low or "images/" in low)):
                    rel = os.path.relpath(fp, webapp_src)
                    print("  [SCAN] %s:%d: %s" % (rel, i, fln.strip()))

orig_src = src
patched = False

# Kiem tra $this->em co truy cap duoc tu TeamAffiliationController khong
has_this_em = (
    "$this->em" in src
    or bool(re.search(r"(protected|public)\s+(?:readonly\s+)?\??[A-Za-z_\\]*EntityManagerInterface\s+\$em\b", base_src))
    or bool(re.search(r"(protected|public)\s+\$em\b", base_src))
)

m_add = re.search(
    r'(public\s+function\s+addAction\s*\([^)]*\)[^{]*\{)(.*?)(\n\s*public\s+function\s+|\n\s*private\s+function\s+|\n\s*protected\s+function\s+|\Z)',
    src, re.S
)
if m_add and 'LCOJ_FLUSH_AFFIL_ID' not in src:
    body = m_add.group(2)
    new_body = body
    m_var = re.search(r'(\$[A-Za-z_]*[Aa]ffiliation[A-Za-z_]*)\s*=\s*new\s+TeamAffiliation', new_body)
    ent_var = m_var.group(1) if m_var else '$teamAffiliation'
    m_em_param = re.search(r'EntityManagerInterface\s+(\$[A-Za-z_]+)', m_add.group(1))
    em_expr = '$this->em' if has_this_em else (m_em_param.group(1) if m_em_param else '')

    if em_expr:
        m_save = re.search(r'([^\n]*\$this->saveEntity\s*\([^;]*\)\s*;)', new_body)
        m_logo = re.search(r'([^\n]*(?:logo|asset|->copy\()[^\n]*)', new_body, re.I)
        if m_save and m_logo and m_logo.start() > m_save.end():
            # saveEntity chay truoc, logo xu ly sau -> chi can dam bao externalid khong rong sau saveEntity
            inject = (
                "\n            // LCOJ_FLUSH_AFFIL_ID: dam bao externalid co gia tri sau khi flush"
                "\n            if (method_exists(" + ent_var + ", 'getExternalid') && empty(" + ent_var + "->getExternalid())"
                "\n                && method_exists(" + ent_var + ", 'setExternalid') && method_exists(" + ent_var + ", 'getAffilid') && " + ent_var + "->getAffilid() !== null) {"
                "\n                " + ent_var + "->setExternalid((string)" + ent_var + "->getAffilid());"
                "\n                " + em_expr + "->flush();"
                "\n            }"
            )
            pos = m_save.end()
            new_body = new_body[:pos] + inject + new_body[pos:]
            patched = True
            print("  [PATCH] da them fallback externalid sau saveEntity cho %s" % ent_var)
        elif m_logo:
            m_valid = re.search(r'(if\s*\(\s*\$form->isSubmitted\(\)\s*&&\s*\$form->isValid\(\)\s*\)\s*\{)', new_body)
            if m_valid:
                inject = (
                    "\n            // LCOJ_FLUSH_AFFIL_ID: flush ID va externalid truoc khi xu ly logo"
                    "\n            " + em_expr + "->persist(" + ent_var + ");"
                    "\n            " + em_expr + "->flush();"
                    "\n            if (method_exists(" + ent_var + ", 'getExternalid') && empty(" + ent_var + "->getExternalid())"
                    "\n                && method_exists(" + ent_var + ", 'setExternalid') && method_exists(" + ent_var + ", 'getAffilid') && " + ent_var + "->getAffilid() !== null) {"
                    "\n                " + ent_var + "->setExternalid((string)" + ent_var + "->getAffilid());"
                    "\n                " + em_expr + "->flush();"
                    "\n            }"
                )
                pos = m_valid.end()
                new_body = new_body[:pos] + inject + new_body[pos:]
                patched = True
                print("  [PATCH] da them flush ID + fallback externalid dau khoi valid trong addAction cho %s" % ent_var)

    if new_body != body:
        src = src[:m_add.start(2)] + new_body + src[m_add.end(2):]

if patched and src != orig_src:
    open(aff_path, "w", encoding="utf-8").write(src)
    print("  [OK] da ghi ban va %s" % aff_path)
else:
    print("  [INFO] khong thay doi %s (giu nguyen ban goc)" % aff_path)
PYEOF_AFF

    if command -v php >/dev/null 2>&1; then
        if ! php -l "$AFF_CTRL" >/dev/null 2>&1; then
            echo "  [LOI] php -l that bai cho $AFF_CTRL - khoi phuc ban goc" >&2
            cp -f "${AFF_CTRL}.lcoj-orig" "$AFF_CTRL"
            exit 1
        fi
        echo "  [OK] php -l $AFF_CTRL hop le"
    fi
else
    echo "  [CANH BAO] khong thay $AFF_CTRL" >&2
fi

# -----------------------------------------------------------------------------
# LCOJ-4c.2. Va loi that trong AssetUpdateService (bug "/.png" o goc FS)
# -----------------------------------------------------------------------------
# AssetUpdateService::updateAssets() chay TRUOC ExternalIdAssigner (listener
# postPersist). Luc do externalid con NULL:
#   DOMJudgeService::fullAssetPath() -> assetPath(null,'affiliation',true,'png')
#   -> assetPath tra ve null (vi null.'.png' khong nam trong getAssetFiles())
#   -> $assetPaths['image/png'] = null
#   -> $fs->copy($file->getRealPath(), null)
# Filesystem::copy() voi dich null se ghi vao "/.png" o goc filesystem, va
# logo khong bao gio nam trong images/affiliations.
AUS_FILE="${WEBAPP_DIR}/src/Service/AssetUpdateService.php"
echo "--- Va loi AssetUpdateService: copy() voi dich null ---"
if [ -f "$AUS_FILE" ]; then
    cp -f "$AUS_FILE" "${AUS_FILE}.lcoj-orig" 2>/dev/null || true
    python3 - "$AUS_FILE" <<'PYEOF_AUS'
import re, sys

path = sys.argv[1]
src = open(path, encoding="utf-8").read()

# Da va roi thi bo qua (idempotent)
if "LCOJ_ASSET_GUARD" in src:
    print("  [INFO] %s da duoc va truoc do" % path)
    sys.exit(0)

old = """            } elseif ($entity->getAssetFile($assetProperty)) {
                $assetPath = $assetPaths[$entity->getAssetFile($assetProperty)->getMimeType()];
                $fs->copy($entity->getAssetFile($assetProperty)->getRealPath(), $assetPath);
            }"""

new = """            } elseif ($entity->getAssetFile($assetProperty)) {
                // LCOJ_ASSET_GUARD: assetPath() co the tra null khi externalid
                // chua duoc sinh (no chay postPersist, sau updateAssets).
                // Copy toi null se ghi vao "/.png" o goc filesystem.
                $assetPath = $assetPaths[$entity->getAssetFile($assetProperty)->getMimeType()] ?? null;
                if ($assetPath === null || $assetPath === '' || basename($assetPath) === '.png') {
                    // Uu tien externalid; neu chua co thi lay affilid that tu
                    // entity (affiliation da duoc flush boi saveEntity truoc do
                    // trong mot so luong, hoac con null -> dung ten tam on dinh).
                    $id = method_exists($entity, 'getExternalid')
                        ? (string)($entity->getExternalid() ?? '')
                        : '';
                    if ($id === '' && method_exists($entity, 'getAffilid')) {
                        $affilid = $entity->getAffilid();
                        if ($affilid !== null) {
                            $id = 'dj-' . $affilid;
                            // Ghi lai externalid de buoc hien thi tim thay file
                            if (method_exists($entity, 'setExternalid')) {
                                $entity->setExternalid($id);
                            }
                        }
                    }
                    if ($id === '' || $id === 'dj-') {
                        $id = 'lcoj-logo-' . substr(sha1(spl_object_id($entity) . microtime()), 0, 12);
                    }
                    $assetPath = $this->dj->getDomjudgeWebappDir()
                        . '/public/images/affiliations/' . $id . '.png';
                }
                $assetDir = dirname($assetPath);
                if (!is_dir($assetDir)) {
                    mkdir($assetDir, 0775, true);
                }
                $fs->copy($entity->getAssetFile($assetProperty)->getRealPath(), $assetPath);
            }"""

if old not in src:
    print("  [CANH BAO] khong khop mau trong %s - giu nguyen" % path)
    sys.exit(0)

src = src.replace(old, new, 1)
open(path, "w", encoding="utf-8").write(src)
print("  [PATCH] da them LCOJ_ASSET_GUARD vao %s" % path)
PYEOF_AUS

    if command -v php >/dev/null 2>&1; then
        if ! php -l "$AUS_FILE" >/dev/null 2>&1; then
            echo "  [LOI] php -l that bai cho $AUS_FILE - khoi phuc ban goc" >&2
            cp -f "${AUS_FILE}.lcoj-orig" "$AUS_FILE"
            exit 1
        fi
        echo "  [OK] php -l $AUS_FILE hop le"
    fi
else
    echo "  [CANH BAO] khong thay $AUS_FILE" >&2
fi

# Nhat ky ben vung: judgedaemon ghi log ra stdout -> journald. Tren Debian,
# journald mac dinh la VOLATILE (/run/log/journal) nen khi may tat la mat sach
# dau vet. Bat persistent storage de lan sau con doc duoc loi that.
JD_LOG_USER="${JD_RUN_USER:-domjudge}"
safe_mkdir /var/log/domjudge/judgehost
safe_mkdir /var/log/journal
chown root:systemd-journal /var/log/journal 2>/dev/null || chown root:root /var/log/journal 2>/dev/null || true
chmod 2755 /var/log/journal 2>/dev/null || true
# systemd-tmpfiles se dat quyen dung chuan (root:systemd-journal 2755)
systemd-tmpfiles --create --prefix /var/log/journal >/dev/null 2>&1 || true
if id "$JD_LOG_USER" >/dev/null 2>&1; then
    chown -R "${JD_LOG_USER}:${JD_RUN_GROUP:-$JD_LOG_USER}" /var/log/domjudge 2>/dev/null || true
fi
chmod -R 775 /var/log/domjudge 2>/dev/null || true
echo "  [OK] /var/log/domjudge: $(stat -c '%U:%G %a' /var/log/domjudge 2>/dev/null || echo '?')"
echo "  [OK] /var/log/journal : $(stat -c '%U:%G %a' /var/log/journal 2>/dev/null || echo '?') (persistent)"

# /var/run/domjudge: judgedaemon mo lockfile /var/run/domjudge/judge.<host>.lock
# o dong 598 cua judgedaemon.main.php. Thu muc nay KHONG duoc tao boi goi cai
# dat nao ca -> fopen() fail -> daemon chet ngay, systemd restart vo han,
# khong bao gio register voi server. Dung systemd-tmpfiles (chuan cho /run,
# /run la tmpfs nen phai tao lai moi lan khoi dong).
safe_mkdir /usr/lib/tmpfiles.d
cat > /usr/lib/tmpfiles.d/lcoj-domjudge.conf <<'TMPFEOF'
# LCOJ: lockfile dir cho judgedaemon (bat buoc, neu thieu daemon se chet)
d /run/domjudge 0775 domjudge domjudge -
TMPFEOF
echo "  [OK] /usr/lib/tmpfiles.d/lcoj-domjudge.conf"
# Tao ngay trong image de lan build nay dung duoc luon
safe_mkdir /var/run/domjudge
if id domjudge >/dev/null 2>&1; then
    chown domjudge:domjudge /var/run/domjudge 2>/dev/null || true
fi
chmod 0775 /var/run/domjudge 2>/dev/null || true
systemd-tmpfiles --create /usr/lib/tmpfiles.d/lcoj-domjudge.conf >/dev/null 2>&1 || true
echo "  [OK] /var/run/domjudge: $(stat -c '%U:%G %a' /var/run/domjudge 2>/dev/null || echo '?')"

# Ep journald ghi xuong dia moi 1 giay. Mac dinh journald chi copy tu
# /run (volatile) sang /var/log/journal khi rotate (5 phut) hoac tat may sach.
# Smoke QEMU bi kill nen khong bao gio flush -> mat het log.
safe_mkdir /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/lcoj.conf <<'JRLEOF'
[Journal]
Storage=persistent
SyncIntervalSec=1
Seal=no
JRLEOF
echo "  [OK] journald: Storage=persistent, SyncIntervalSec=1"
systemctl restart systemd-journald >/dev/null 2>&1 || true

# Don lai cache Symfony prod sau khi kiem tra/va PHP
rm -rf /var/cache/domjudge/* 2>/dev/null || true
chown -R domjudge:www-data /var/cache/domjudge 2>/dev/null || true
chmod 0770 /var/cache/domjudge 2>/dev/null || true

# -----------------------------------------------------------------------------
# LCOJ-4d. Tai lieu huong dan thi sinh (HTML + PDF tieng Viet)
# -----------------------------------------------------------------------------
step "LCOJ-4d. Tao tai lieu huong dan DOMjudge va doi thi (/doc/manual/)"

echo "--- Kiem tra cau hinh Nginx cho /doc/manual/ ---"
for f in "$NGINX_CONF" "$NGINX_INNER"; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    echo "  $f:"
    grep -nE 'root |alias |doc|manual|try_files' "$f" 2>/dev/null | sed 's/^/    /' || true
done

DOC_MANUAL_DIR="${PUBLIC_DIR}/doc/manual"
DOC_HTML_DIR="${DOC_MANUAL_DIR}/html"

# mkdir -p KHONG "khong lam gi" khi duong dan da ton tai nhung KHONG phai
# thu muc (symlink hong, hoac file thuong). Khi do no bao:
#   mkdir: cannot create directory '.../public/doc': File exists
# Da xay ra that o buoc Bom LCOJ:
#   [ERROR] lcoj-customize.sh that bai tai dong 955: mkdir -p "$DOC_HTML_DIR"
# Xu ly: neu tone tai ma khong phai thu muc -> xoa roi tao lai.
if ! safe_mkdir "$DOC_HTML_DIR"; then
    echo "LOI: khong tao duoc $DOC_HTML_DIR" >&2
    ls -ld "${PUBLIC_DIR}/doc" "$DOC_MANUAL_DIR" 2>&1 | sed 's/^/     /' >&2 || true
    exit 1
fi

cat > "${DOC_HTML_DIR}/index.html" <<'DOC_HTML_EOF'
<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>LCOJ - Huong dan su dung he thong thi</title>
  <style>
    * { box-sizing: border-box; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif;
      line-height: 1.65;
      color: #1f2937;
      background: #f3f4f6;
      margin: 0;
      padding: 24px 16px;
    }
    .container {
      max-width: 920px;
      margin: 0 auto;
      background: #ffffff;
      border-radius: 10px;
      box-shadow: 0 2px 10px rgba(0, 0, 0, 0.08);
      padding: 32px 36px;
    }
    h1 {
      margin-top: 0;
      color: #0f172a;
      border-bottom: 2px solid #2563eb;
      padding-bottom: 10px;
      font-size: 1.75rem;
    }
    h2 {
      color: #1d4ed8;
      margin-top: 28px;
      font-size: 1.25rem;
      border-left: 4px solid #2563eb;
      padding-left: 10px;
    }
    .note {
      background: #eff6ff;
      border: 1px solid #bfdbfe;
      border-radius: 6px;
      padding: 12px 16px;
      margin: 14px 0;
    }
    .warn {
      background: #fef2f2;
      border: 1px solid #fecaca;
      border-radius: 6px;
      padding: 12px 16px;
      margin: 14px 0;
    }
    table {
      width: 100%;
      border-collapse: collapse;
      margin: 14px 0;
    }
    th, td {
      border: 1px solid #d1d5db;
      padding: 9px 12px;
      text-align: left;
      vertical-align: top;
    }
    th {
      background: #f9fafb;
      font-weight: 600;
    }
    code, pre {
      font-family: Consolas, "Courier New", monospace;
      background: #f1f5f9;
      border-radius: 4px;
    }
    code { padding: 2px 5px; }
    pre {
      padding: 12px 14px;
      overflow-x: auto;
      border: 1px solid #e2e8f0;
    }
    .badge {
      display: inline-block;
      padding: 2px 8px;
      border-radius: 4px;
      font-weight: 600;
      font-size: 0.85rem;
      color: #ffffff;
    }
    .ok { background: #16a34a; }
    .wa { background: #dc2626; }
    .tle { background: #d97706; }
    .re { background: #9333ea; }
    .ce { background: #4b5563; }
    .footer {
      margin-top: 32px;
      padding-top: 14px;
      border-top: 1px solid #e5e7eb;
      font-size: 0.9rem;
      color: #6b7280;
    }
  </style>
</head>
<body>
  <div class="container">
    <h1>HƯỚNG DẪN SỬ DỤNG HỆ THỐNG THI LCOJ (DOMjudge)</h1>
    <p>Tài liệu hướng dẫn thí sinh các thao tác cơ bản trong phòng thi lập trình LCOJ chạy trên nền tảng DOMjudge.</p>
    <p><a href="../domjudge-team-manual.pdf">Tải bản PDF: Cẩm nang đội thi (domjudge-team-manual.pdf)</a></p>

    <h2>1. Đăng nhập hệ thống</h2>
    <ol>
      <li>Mở trình duyệt hoặc ứng dụng phòng thi theo hướng dẫn của giám thị.</li>
      <li>Nhập <strong>Tên đăng nhập (Username)</strong> và <strong>Mật khẩu (Password)</strong> được cấp trên phiếu dự thi.</li>
      <li>Sau khi đăng nhập, kiểm tra đúng tên đội/thí sinh ở góc trên bên phải màn hình.</li>
    </ol>

    <h2>2. Đọc đề bài</h2>
    <ul>
      <li>Chọn mục <strong>Đề bài (Problems)</strong> trên thanh điều hướng để xem danh sách các bài trong kỳ thi.</li>
      <li>Nhấn vào tên bài hoặc biểu tượng PDF để xem nội dung đề, định dạng dữ liệu vào/ra, ví dụ mẫu, <strong>giới hạn thời gian (Time limit)</strong> và <strong>giới hạn bộ nhớ (Memory limit)</strong>.</li>
      <li>Nếu có thắc mắc về đề bài, dùng chức năng <strong>Hỏi đáp (Clarifications)</strong> để gửi câu hỏi cho ban giám khảo.</li>
    </ul>

    <h2>3. Chọn ngôn ngữ C++ / Python và chuẩn bị mã nguồn</h2>
    <div class="note">
      <strong>Quan trọng:</strong> Hệ thống chấm tự động đọc dữ liệu từ <strong>luồng nhập chuẩn (stdin)</strong> và xuất kết quả ra <strong>luồng xuất chuẩn (stdout)</strong>. Không mở file bằng <code>freopen</code> hay đọc/ghi file cục bộ trên ổ đĩa trừ khi đề bài quy định khác.
    </div>
    <p><strong>Ví dụ mẫu C++ (C++17 / C++20):</strong></p>
    <pre>#include &lt;iostream&gt;
using namespace std;

int main() {
    ios::sync_with_stdio(false);
    cin.tie(nullptr);
    long long a, b;
    if (cin &gt;&gt; a &gt;&gt; b) {
        cout &lt;&lt; (a + b) &lt;&lt; '\n';
    }
    return 0;
}</pre>
    <p><strong>Ví dụ mẫu Python (Python 3):</strong></p>
    <pre>import sys

data = sys.stdin.read().split()
if len(data) &gt;= 2:
    a, b = int(data[0]), int(data[1])
    print(a + b)</pre>

    <h2>4. Nộp bài (Submit)</h2>
    <ol>
      <li>Nhấn nút <strong>Nộp bài (Submit)</strong> trên thanh menu hoặc ngay tại trang bài toán.</li>
      <li>Chọn <strong>File mã nguồn</strong> từ máy tính (ví dụ <code>main.cpp</code> hoặc <code>main.py</code>).</li>
      <li>Kiểm tra đúng <strong>Bài toán (Problem)</strong> và <strong>Ngôn ngữ (Language)</strong> tương ứng (ví dụ <code>C++</code> hoặc <code>Python 3</code>).</li>
      <li>Nhấn <strong>Submit</strong> và chờ kết quả trả về trong danh sách bài nộp.</li>
    </ol>

    <h2>5. Ý nghĩa các trạng thái chấm</h2>
    <table>
      <thead>
        <tr><th>Trạng thái</th><th>Ý nghĩa</th><th>Hướng xử lý</th></tr>
      </thead>
      <tbody>
        <tr>
          <td><span class="badge ok">CORRECT</span></td>
          <td>Bài làm vượt qua tất cả bộ test.</td>
          <td>Hoàn thành bài toán, có thể chuyển sang bài tiếp theo.</td>
        </tr>
        <tr>
          <td><span class="badge wa">WRONG-ANSWER</span></td>
          <td>Kết quả in ra không khớp đáp án chuẩn ở một hoặc nhiều test.</td>
          <td>Kiểm tra lại thuật toán, trường hợp biên, tràn số (dùng <code>long long</code>), định dạng khoảng trắng/xuống dòng.</td>
        </tr>
        <tr>
          <td><span class="badge tle">TIMELIMIT</span></td>
          <td>Chương trình chạy quá thời gian cho phép.</td>
          <td>Tối ưu độ phức tạp thuật toán hoặc tốc độ nhập/xuất (<code>ios::sync_with_stdio(false); cin.tie(nullptr);</code>).</td>
        </tr>
        <tr>
          <td><span class="badge re">RUN-ERROR</span></td>
          <td>Chương trình gặp lỗi khi chạy (chia cho 0, truy cập ngoài mảng, tràn bộ nhớ, đệ quy quá sâu).</td>
          <td>Kiểm tra kích thước mảng, điều kiện dừng, ngoại lệ và giới hạn bộ nhớ.</td>
        </tr>
        <tr>
          <td><span class="badge ce">COMPILER-ERROR</span></td>
          <td>Mã nguồn không biên dịch được.</td>
          <td>Nhấn vào chi tiết bài nộp để đọc thông báo lỗi trình biên dịch và kiểm tra lại ngôn ngữ đã chọn.</td>
        </tr>
      </tbody>
    </table>

    <h2>6. Xem bảng điểm (Scoreboard)</h2>
    <ul>
      <li>Chọn mục <strong>Bảng điểm (Scoreboard)</strong> để theo dõi thứ hạng hiện tại của các thí sinh/đội thi.</li>
      <li>Trong thời gian đóng băng cuối giờ (nếu kỳ thi có bật), bảng điểm sẽ giữ nguyên trạng thái trước thời điểm đóng băng cho đến khi công bố kết quả.</li>
    </ul>

    <h2>7. Quy định phòng thi Safe Exam Browser (SEB)</h2>
    <div class="warn">
      <ul>
        <li>Không tự ý đóng ứng dụng Safe Exam Browser hoặc chuyển sang phần mềm không được phép trong giờ làm bài.</li>
        <li>Không sử dụng tổ hợp phím thoát hệ thống, không cắm thiết bị lưu trữ ngoài hoặc mở tài liệu trái phép.</li>
        <li>Chỉ sử dụng trình soạn thảo/IDE đã được phòng thi mở sẵn và trình duyệt thi.</li>
        <li>Nếu gặp sự cố kỹ thuật (mất kết nối, treo máy), báo ngay cho giám thị để được hỗ trợ kịp thời.</li>
      </ul>
    </div>

    <div class="footer">
      LCOJ - He thong cham thi lap trinh tu dong tren nen DOMjudge.
    </div>
  </div>
</body>
</html>
DOC_HTML_EOF

# Tao file PDF cam nang doi thi
if [ -s "${PAYLOAD}/doc/domjudge-team-manual.pdf" ]; then
    cp -f "${PAYLOAD}/doc/domjudge-team-manual.pdf" "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf"
    echo "  [OK] da chep domjudge-team-manual.pdf tu payload"
else
    echo "  [INFO] khong co PDF san trong payload - sinh PDF bang Python thuan..."
    python3 - "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf" <<'PYEOF_PDF'
import sys

out_path = sys.argv[1]

def pdf_escape(s):
    return s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")

pages_data = [
    [
        ("B", 16, "LCOJ - CAM NANG DOI THI (DOMJUDGE)"),
        ("R", 10, "Tai lieu huong dan thi sinh phong thi lap trinh LCOJ"),
        ("R", 10, "----------------------------------------------------------------------"),
        ("B", 12, "1. DANG NHAP VA CHUAN BI"),
        ("R", 10, "- Mo trinh duyet thi / Safe Exam Browser theo huong dan cua giam thi."),
        ("R", 10, "- Dang nhap bang Username va Password duoc cap tren phieu du thi."),
        ("R", 10, "- Kiem tra dung ten doi thi va ten ky thi o thanh dieu huong phia tren."),
        ("B", 12, "2. HUONG DAN DOC / GHI CHUAN (STDIN / STDOUT)"),
        ("R", 10, "- He thong cham bai doc du lieu tu stdin va kiem tra ket qua tren stdout."),
        ("R", 10, "- Khong dung freopen(...) hay mo file cung tren o dia neu de khong yeu cau."),
        ("R", 10, "- C++ khuyen nghi: ios::sync_with_stdio(false); cin.tie(nullptr);"),
        ("R", 10, "- Python 3 khuyen nghi: sys.stdin.read() hoac sys.stdin.readline()."),
        ("B", 12, "3. GIOI HAN BO NHO, THOI GIAN VA MA NGUON"),
        ("R", 10, "- Moi bai deu ghi ro Time Limit (giay) va Memory Limit (MB) trong de PDF."),
        ("R", 10, "- Vuot qua gioi han bo nho se bi bao RUN-ERROR hoac Memory Limit."),
        ("R", 10, "- Khong khai bao mang qua lon vuot Memory Limit; tranh de quy qua sau."),
        ("R", 10, "- Chon dung ngon ngu (C++ / Python 3) truoc khi nhan nut Submit."),
    ],
    [
        ("B", 12, "4. GIAI THICH CAC TRANG THAI CHAM BAI"),
        ("B", 10, "[CORRECT]"),
        ("R", 10, "  Bai lam dung tat ca cac test cham. Duoc tinh diem va cong thoi gian."),
        ("B", 10, "[WRONG-ANSWER]"),
        ("R", 10, "  Ket qua khong khop dap an. Kiem tra lai thuat toan, kieu so long long,"),
        ("R", 10, "  cac truong hop bien (N=0, N=1, gia tri am) va dinh dang xuong dong."),
        ("B", 10, "[TIMELIMIT]"),
        ("R", 10, "  Chuong trinh chay qua thoi gian cho phep. Can toi uu do phuc tap,"),
        ("R", 10, "  tranh vong lap vo han va dung nhap xuat nhanh."),
        ("B", 10, "[RUN-ERROR]"),
        ("R", 10, "  Loi khi thuc thi: chia cho 0, truy cap ngoai chi so mang, tran stack,"),
        ("R", 10, "  tran bo nho, hoac Python nem exception khong duoc xu ly."),
        ("B", 10, "[COMPILER-ERROR]"),
        ("R", 10, "  Ma nguon khong bien dich duoc (sai cu phap, thieu #include, chon nham"),
        ("R", 10, "  ngon ngu). Bam vao bai nop de xem chi tiet thong bao loi."),
        ("B", 12, "5. QUY DINH PHONG THI SAFE EXAM BROWSER"),
        ("R", 10, "- Khong thoat Safe Exam Browser, khong su dung USB hoac tai lieu ngoai."),
        ("R", 10, "- Moi thac mac ve de bai gui qua muc Hoi dap (Clarifications)."),
        ("R", 10, "- Su co may tinh hay bao ngay cho giam thi coi thi."),
    ],
]

objects = []

def add_obj(body):
    objects.append(body)
    return len(objects)

font_r = add_obj("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
font_b = add_obj("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")

page_ids = []
pages_placeholder_idx = add_obj("")

for page_lines in pages_data:
    cmds = ["BT"]
    y = 780
    for style, size, text in page_lines:
        fref = "/F2" if style == "B" else "/F1"
        cmds.append(f"{fref} {size} Tf")
        cmds.append(f"1 0 0 1 54 {y} Tm")
        cmds.append(f"({pdf_escape(text)}) Tj")
        y -= (size + 10 if style == "B" else size + 8)
    cmds.append("ET")
    stream_data = "\n".join(cmds)
    content_id = add_obj(
        f"<< /Length {len(stream_data.encode('latin-1'))} >>\nstream\n{stream_data}\nendstream"
    )
    page_id = add_obj(
        f"<< /Type /Page /Parent {pages_placeholder_idx} 0 R "
        f"/MediaBox [0 0 595 842] "
        f"/Resources << /Font << /F1 {font_r} 0 R /F2 {font_b} 0 R >> >> "
        f"/Contents {content_id} 0 R >>"
    )
    page_ids.append(page_id)

kids = " ".join(f"{pid} 0 R" for pid in page_ids)
objects[pages_placeholder_idx - 1] = f"<< /Type /Pages /Kids [{kids}] /Count {len(page_ids)} >>"
catalog_id = add_obj(f"<< /Type /Catalog /Pages {pages_placeholder_idx} 0 R >>")

buf = bytearray(b"%PDF-1.4\n")
offsets = [0]
for idx, body in enumerate(objects, 1):
    offsets.append(len(buf))
    buf.extend(f"{idx} 0 obj\n{body}\nendobj\n".encode("latin-1"))

xref_pos = len(buf)
buf.extend(f"xref\n0 {len(objects) + 1}\n".encode("latin-1"))
buf.extend(b"0000000000 65535 f \n")
for off in offsets[1:]:
    buf.extend(f"{off:010d} 00000 n \n".encode("latin-1"))
buf.extend(
    f"trailer\n<< /Size {len(objects) + 1} /Root {catalog_id} 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("latin-1")
)
open(out_path, "wb").write(buf)
PYEOF_PDF
fi

chown -R www-data:www-data "$DOC_MANUAL_DIR"
chmod -R 755 "$DOC_MANUAL_DIR"
chmod 644 "${DOC_HTML_DIR}/index.html" "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf"

# Neu nginx co alias rieng cho /doc hoac /doc/manual, dong bo them vao thu muc do
for f in "$NGINX_CONF" "$NGINX_INNER"; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    ALIAS_DOC=$(awk '/location[[:space:]]+\/doc/{flag=1} flag && /alias[[:space:]]+/{gsub(/;/,"",$2); print $2; exit}' "$f" || true)
    if [ -n "$ALIAS_DOC" ] && [ "$ALIAS_DOC" != "${PUBLIC_DIR}/doc/" ] && [ "$ALIAS_DOC" != "${PUBLIC_DIR}/doc/manual/" ]; then
        echo "  [INFO] phat hien nginx alias /doc -> $ALIAS_DOC, dong bo them..."
        safe_mkdir "${ALIAS_DOC%/}/manual/html"
        cp -f "${DOC_HTML_DIR}/index.html" "${ALIAS_DOC%/}/manual/html/index.html"
        cp -f "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf" "${ALIAS_DOC%/}/manual/domjudge-team-manual.pdf"
        chown -R www-data:www-data "${ALIAS_DOC%/}"
        chmod -R 755 "${ALIAS_DOC%/}"
    fi
done

echo "  [OK] ${DOC_HTML_DIR}/index.html ($(stat -c %s "${DOC_HTML_DIR}/index.html") bytes)"
echo "  [OK] ${DOC_MANUAL_DIR}/domjudge-team-manual.pdf ($(stat -c %s "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf") bytes)"

# ---- 4b.7 Kiem chung bang chinh file that ---------------------------------
echo "--- 4b.7 kiem chung ---"
CHK_FAIL=0
grep -qE "^[[:space:]]*listen[[:space:]]+${LCOJ_WEB_PORT};" "$NGINX_CONF" \
    && echo "  [OK] nginx $NGINX_CONF nghe ${LCOJ_WEB_PORT}" || { echo "  [FAIL] nginx cong" >&2; CHK_FAIL=1; }
grep -q 'absolute_redirect off;' "$NGINX_CONF" \
    && echo "  [OK] absolute_redirect off" || { echo "  [FAIL] absolute_redirect" >&2; CHK_FAIL=1; }
[ -s "${JD_DROPIN_DIR}/override.conf" ] \
    && echo "  [OK] drop-in co noi dung" || { echo "  [FAIL] drop-in rong" >&2; CHK_FAIL=1; }
[ -e /etc/systemd/system/multi-user.target.wants/domjudge-judgedaemon@0.service ] \
    && echo "  [OK] judgedaemon@0 da enable" || { echo "  [FAIL] judgedaemon@0 chua enable" >&2; CHK_FAIL=1; }
[ "$(cat /etc/timezone)" = 'Asia/Ho_Chi_Minh' ] \
    && echo "  [OK] timezone Asia/Ho_Chi_Minh" || { echo "  [FAIL] timezone" >&2; CHK_FAIL=1; }
[ "$(cat /etc/hostname)" = 'lcoj-base' ] \
    && echo "  [OK] hostname lcoj-base" || { echo "  [FAIL] hostname" >&2; CHK_FAIL=1; }

SP_TOTAL=0
for f in $FCGI_TARGETS; do
    [ -n "$f" ] || continue
    grep -qE '^[[:space:]]*fastcgi_param[[:space:]]+SERVER_PORT[[:space:]]+\$server_port;' "$f" \
        && SP_TOTAL=$((SP_TOTAL + 1))
done
if [ "$SP_TOTAL" -gt 0 ]; then
    echo "  [OK] SERVER_PORT \$server_port da ghi de o ${SP_TOTAL} file"
else
    echo "  [FAIL] SERVER_PORT chua duoc ghi de" >&2
    CHK_FAIL=1
fi

HH_TOTAL=0
for f in $FCGI_TARGETS; do
    [ -n "$f" ] || continue
    grep -qE '^[[:space:]]*fastcgi_param[[:space:]]+HTTP_HOST[[:space:]]+\$http_host;' "$f" \
        && HH_TOTAL=$((HH_TOTAL + 1))
done
if [ "$HH_TOTAL" -gt 0 ]; then
    echo "  [OK] HTTP_HOST \$http_host da ghi de o ${HH_TOTAL} file"
else
    echo "  [FAIL] HTTP_HOST chua duoc ghi de" >&2
    CHK_FAIL=1
fi

RA_BAD=0
RA_OK=0
for f in "${RA_CANDIDATES[@]}"; do
    [ -f "$f" ] || continue
    if grep -qE "http://127\.0\.0\.1:${LCOJ_WEB_PORT}/" "$f"; then
        RA_OK=$((RA_OK + 1))
    else
        RA_BAD=$((RA_BAD + 1))
        echo "  [FAIL] $f chua tro 127.0.0.1:${LCOJ_WEB_PORT}" >&2
        grep -oE 'https?://[^[:space:]]+' "$f" | sed 's/^/         hien tai: /' >&2 || true
    fi
done
if [ "$RA_BAD" -eq 0 ] && [ "$RA_OK" -gt 0 ]; then
    echo "  [OK] restapi.secret tro http://127.0.0.1:${LCOJ_WEB_PORT}/ (${RA_OK} file)"
else
    echo "  [FAIL] restapi.secret khong hop le (ok=${RA_OK}, bad=${RA_BAD})" >&2
    CHK_FAIL=1
fi

if su -s /bin/sh www-data -c "test -w '${PUBLIC_DIR}/images/affiliations'" 2>/dev/null; then
    echo "  [OK] www-data ghi duoc ${PUBLIC_DIR}/images/affiliations"
else
    echo "  [FAIL] www-data KHONG ghi duoc ${PUBLIC_DIR}/images/affiliations" >&2
    CHK_FAIL=1
fi

if [ -s "${DOC_HTML_DIR}/index.html" ] && [ "$(head -c 5 "${DOC_MANUAL_DIR}/domjudge-team-manual.pdf" 2>/dev/null)" = '%PDF-' ]; then
    echo "  [OK] doc/manual/html/index.html va domjudge-team-manual.pdf hop le"
else
    echo "  [FAIL] thieu hoac loi doc/manual/" >&2
    CHK_FAIL=1
fi

if [ "$CHK_FAIL" -ne 0 ]; then
    echo "LOI: kiem chung 4b that bai - KHONG dong goi image nay." >&2
    exit 1
fi

step "LCOJ-5. Don dep"

apt-get -y clean 2>/dev/null || true
rm -rf /var/lib/apt/lists/* 2>/dev/null || true
rm -rf /tmp/* 2>/dev/null || true
find /var/log -type f -name '*.log' -delete 2>/dev/null || true

cat > /root/LCOJ-THONG-TIN.txt <<EOF
LCOJ - DOMjudge portable
=========================
Tai khoan quan tri : ${ADMIN_USER} / ${ADMIN_PASS}
Duong dan web      : http://localhost:8080/  (nginx trong image nghe 8080)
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
