#!/bin/bash
# =============================================================================
#  LCOJ - tao image may ao DOMjudge (lcoj-domjudge.qcow2)
# =============================================================================
#  Chay tren runner Ubuntu (GitHub Actions ubuntu-latest) HOAC tren mot may
#  Linux co libguestfs. Can: qemu-utils, libguestfs-tools, curl, zip.
#
#  LUU Y VE KVM:
#      GitHub Actions runner KHONG expose /dev/kvm. Script tu phat hien va
#      chuyen libguestfs sang che do TCG (phan mem). Chay cham hon nhieu
#      nhung van hoat dong. Neu co /dev/kvm (may that) thi dung KVM.
#
#  Su dung:
#      ./build-domjudge-vm.sh --out /duong/dan/lcoj-domjudge.qcow2 \
#                             --exam-client /duong/dan/exam-client \
#                             --custom-ui   /duong/dan/custom-ui
#
#  Bien moi truong:
#      DISK_SIZE=20G        kich thuoc dia (mac dinh 20G)
#      KEEP_WORK=1          giu thu muc tam de debug
# =============================================================================
set -euo pipefail

# ------------------------------------------------------------------ tham so
OUT_IMAGE=""
EXAM_CLIENT_DIR=""
CUSTOM_UI_DIR=""
DISK_SIZE="${DISK_SIZE:-20G}"
DOMJUDGE_VERSION="${DOMJUDGE_VERSION:-9.0.2}"
CHECK_ONLY="${CHECK_ONLY:-0}"

IMAGE_URL="https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2"
# Cache base image giua cac buoc trong cung job (buoc --check va buoc build
# deu can no). GitHub Actions khong giu /tmp giua cac job, nhung trong CUNG
# mot job thi co -> dat o RUNNER_TEMP de tranh tai 340 MB hai lan.
BASE_IMAGE_CACHE="${RUNNER_TEMP:-/var/tmp}/lcoj-debian-base.qcow2"
# UU TIEN tarball RELEASE CHINH THUC cua domjudge.org: no da kem san
# ./configure, webapp/vendor/ va tai lieu da build -> khong phai bootstrap
# trong may ao (nhanh hon nhieu va it rui ro hon).
# Du phong: tarball tu GitHub (git-export, KHONG co configure/vendor).
# guest-install.sh xu ly duoc CA HAI kieu (xem phan bootstrap o do), nen
# du dung link nao thi build van chay - chi khac thoi gian.
SRC_TARBALL_PRIMARY="https://www.domjudge.org/releases/domjudge-${DOMJUDGE_VERSION}.tar.gz"
SRC_TARBALL_FALLBACK="https://codeload.github.com/DOMjudge/domjudge/tar.gz/refs/tags/${DOMJUDGE_VERSION}"
SRC_TARBALL="$SRC_TARBALL_PRIMARY"

usage() {
    cat <<EOF
Usage: $0 --out <file.qcow2> --exam-client <dir> --custom-ui <dir> [options]

  --out          Duong dan file .qcow2 xuat ra (bat buoc)
  --exam-client  Thu muc exam-client/ trong repo (bat buoc)
  --custom-ui    Thu muc custom-ui/ trong repo (bat buoc)
  --disk-size    Kich thuoc dia, mac dinh 20G
  --check        Chi kiem tra libguestfs + quyen doc kernel host roi thoat
                 (dung de test nhanh, khong build may ao)
  -h, --help     Hien tro giup
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --out)          OUT_IMAGE="$2"; shift 2 ;;
        --exam-client)  EXAM_CLIENT_DIR="$2"; shift 2 ;;
        --custom-ui)    CUSTOM_UI_DIR="$2"; shift 2 ;;
        --disk-size)    DISK_SIZE="$2"; shift 2 ;;
        --check)        CHECK_ONLY=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        *) echo "Tham so khong hop le: $1" >&2; usage; exit 2 ;;
    esac
done

if [ "$CHECK_ONLY" = "1" ]; then
    # Che do --check: chi can chay duoc libguestfs, khong build gi ca.
    OUT_IMAGE="${OUT_IMAGE:-/tmp/lcoj-check.qcow2}"
else
    [ -n "$OUT_IMAGE" ]      || { echo "Thieu --out" >&2; exit 2; }
    [ -n "$EXAM_CLIENT_DIR" ] || { echo "Thieu --exam-client" >&2; exit 2; }
    [ -n "$CUSTOM_UI_DIR" ]   || { echo "Thieu --custom-ui" >&2; exit 2; }
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUEST_SCRIPT="${SCRIPT_DIR}/guest-install.sh"

# --check chi kiem tra moi truong libguestfs -> khong doi hoi cac thu muc nay.
if [ "$CHECK_ONLY" != "1" ]; then
    [ -d "$EXAM_CLIENT_DIR" ] || { echo "Khong thay thu muc exam-client: $EXAM_CLIENT_DIR" >&2; exit 2; }
    [ -d "$CUSTOM_UI_DIR" ]   || { echo "Khong thay thu muc custom-ui: $CUSTOM_UI_DIR" >&2; exit 2; }
fi
[ -f "$GUEST_SCRIPT" ]    || { echo "Khong thay guest-install.sh canh script nay" >&2; exit 2; }

log() { echo ""; echo ">>> $*"; return 0; }

# ------------------------------------------------------------------ che do KVM
# /dev/kvm ton tai tren runner. Don gian nhat: kiem tra doc/ghi duoc khong.
# Workflow da chay `sudo chmod 666 /dev/kvm` o buoc cai goi, nen sau do
# `[ -r ] && [ -w ]` se dung. Neu quyen van khong cho, ta roi ve TCG.
#
# KHONG con kiem tra group / usermod: group kvm chi co tac dung sau khi
# dang nhap lai, khong dung duoc trong cung mot job CI, va chi lam log roi.
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    ACCEL="kvm"
    echo "Phat hien /dev/kvm doc/ghi duoc ($(ls -l /dev/kvm)) -> dung KVM."
else
    ACCEL="tcg"
    if [ -e /dev/kvm ]; then
        echo "/dev/kvm co nhung KHONG doc/ghi duoc: $(ls -l /dev/kvm)"
        echo "-> dung TCG (phan mem, cham). Kiem tra buoc chmod 666 /dev/kvm."
    else
        echo "Khong co /dev/kvm -> dung TCG (phan mem, cham)."
    fi
fi
echo "Tang toc: $ACCEL"

# BACKEND=direct: libguestfs goi thang qemu-system-x86_64, khong qua libvirt.
# TUYET DOI KHONG dat LIBGUESTFS_HV: bien nay la DUONG DAN TOI BINARY hypervisor
# (vd /usr/bin/qemu-system-x86_64), KHONG phai ten backend. Dat nham
# LIBGUESTFS_HV=direct se lam libguestfs bao loi kieu
#   "libguestfs: error: direct: command not found" / khong tim thay hypervisor
# va toan bo virt-customize that bai. Ta chi dat duy nhat BACKEND.
export LIBGUESTFS_BACKEND=direct
unset LIBGUESTFS_HV || true

# ------------------------------------------------------------------ thu muc tam
WORK_DIR="$(mktemp -d -t lcoj-vm-XXXXXX)"
# Thu muc chua shim (vd passt) de vo hieu hoa backend mang khong dung duoc.
SHIM_DIR="$WORK_DIR/shim"
mkdir -p "$SHIM_DIR"
echo "Thu muc lam viec: $WORK_DIR"

cleanup() {
    local rc=$?
    if [ "${KEEP_WORK:-0}" = "1" ]; then
        echo "KEEP_WORK=1 -> giu lai $WORK_DIR"
        return
    fi
    echo "Don dep $WORK_DIR ..."
    rm -rf "$WORK_DIR"
    exit "$rc"
}
trap cleanup EXIT

# ------------------------------------------------------------------ kiem tra tools
log "Kiem tra cong cu"
MISSING=""
# virt-resize / virt-filesystems: can de mo rong THAT SU partition ben trong
# (qemu-img resize chi mo rong container, khong dung toi /dev/sda1).
for tool in qemu-img virt-customize virt-resize virt-filesystems guestfish curl tar zip unzip; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        MISSING="$MISSING $tool"
    fi
done
if [ -n "$MISSING" ]; then
    echo "Thieu cong cu:$MISSING" >&2
    echo "Cai bang: sudo apt-get install -y qemu-utils libguestfs-tools curl zip unzip" >&2
    exit 1
fi
qemu-img --version | head -1
virt-customize --version | head -1

# ------------------------------------------------------------------ kernel host
# LOI da gap tren GitHub Actions runner:
#     virt-customize: error: libguestfs error: /usr/bin/supermin exited
#     with error status 1.
#
# supermin phai DOC kernel cua HOST (/boot/vmlinuz-*) de dung appliance
# (mot may ao nho chay chinh cai kernel do). Tren Ubuntu, /boot/vmlinuz-*
# mac dinh la 0600 root:root -> user 'runner' khong doc duoc -> supermin
# chet voi status 1. Phai chmod 0644 truoc khi goi bat cu thu gi cua
# libguestfs (KE CA libguestfs-test-tool).
log "Kiem tra quyen doc kernel host (dieu kien de supermin dung appliance)"
KERNELS_FOUND=0
for k in /boot/vmlinuz-*; do
    [ -e "$k" ] || continue
    KERNELS_FOUND=$((KERNELS_FOUND + 1))
    if [ ! -r "$k" ]; then
        echo "  $k : KHONG doc duoc boi user hien tai ($(id -un)) -> chmod 0644"
        if sudo -n true 2>/dev/null; then
            sudo chmod 0644 "$k"
        else
            chmod 0644 "$k" 2>/dev/null || {
                echo "LOI: khong the chmod 0644 $k va cung khong co sudo." >&2
                exit 1
            }
        fi
    else
        echo "  $k : doc duoc"
    fi
done
if [ "$KERNELS_FOUND" -eq 0 ]; then
    echo "CANH BAO: khong thay /boot/vmlinuz-* - supermin se phai tu tim kernel."
fi

# Chmod la day du: khong duoc de mode 0600 quay lai. Kiem tra lai cho chac.
for k in /boot/vmlinuz-*; do
    [ -e "$k" ] || continue
    [ -r "$k" ] || { echo "LOI: van khong doc duoc $k sau khi chmod." >&2; exit 1; }
done
echo "Quyen doc kernel: OK"

# ------------------------------------------------------- mang cho appliance
# LOI da gap tren runner (kernel 7.0):
#     ip a            -> eth0: inet 169.254.62.131/16   (link-local, DHCP hong)
#     /etc/resolv.conf-> "# Generated by dhcpcd"        (KHONG co nameserver)
#     Err:3 https://deb.debian.org/... Temporary failure resolving
#     virt-customize: error: /root/lcoj/guest-install.sh: command exited
#                      with an error
#
# Nguyen nhan: libguestfs chon 'passt' lam backend mang khi co passt trong
# PATH. Tren kernel 7.0 cua GitHub Actions runner, passt khong truyen duoc
# frame -> DHCP trong appliance that bai -> khong co DNS -> apt khong phan
# giai duoc ten mien -> bao "Unable to locate package" cho moi goi.
#
# Cach sua (2 phan, phai lam CA HAI):
#   1. Bo 'passt' khoi PATH -> libguestfs roi ve mang user-mode cua QEMU
#      (slirp), thu hoat dong dung tren runner.
#   2. Cai 'isc-dhcp-client': Ubuntu 24.04 tro di chi co dhcpcd-base, trong
#      khi danh sach goi cua supermin cho appliance van ghi isc-dhcp-client.
#      Thieu no thi /init cua appliance roi ve dhcpcd khong ton tai, eth0
#      khong co dia chi, va apt van khong co mang.
setup_guest_network() {
    log "Chuan bi mang cho appliance libguestfs"

    # --- 1. Vo hieu hoa passt -------------------------------------------
    # KHONG go cai (tranh anh huong goi khac tren runner): chi dat mot shim
    # tra ve 127 o dau PATH. libguestfs kiem tra passt bang cach chay no; shim
    # tra 127 -> coi nhu passt khong dung duoc -> roi ve slirp cua QEMU.
    if command -v passt >/dev/null 2>&1; then
        echo "  Co passt ($(command -v passt)) -> vo hieu hoa de dung slirp cua QEMU"
        mkdir -p "$SHIM_DIR"
        cat > "$SHIM_DIR/passt" <<'SHIM'
#!/bin/sh
# Shim: bao cho libguestfs biet passt khong dung duoc, de no roi ve
# mang user-mode (slirp) cua QEMU - thu hoat dong dung tren runner.
exit 127
SHIM
        chmod +x "$SHIM_DIR/passt"
        export PATH="$SHIM_DIR:$PATH"
    else
        echo "  Khong co passt -> libguestfs da dung slirp cua QEMU"
    fi
    # Chi bao cao resolver that cua host de doi chieu khi loi. KHONG dat
    # them bien moi truong nao cho libguestfs: co che shim passt da du.
    if [ -r /run/systemd/resolve/resolv.conf ] && grep -qs '^nameserver' /run/systemd/resolve/resolv.conf; then
        echo "  DNS that cua host: $(grep -m2 '^nameserver' /run/systemd/resolve/resolv.conf | tr '\n' ' ')"
    else
        echo "  DNS that cua host: (khong doc duoc /run/systemd/resolve/resolv.conf)"
    fi

    # --- 2. Cai dhcp client ma appliance can -----------------------------
    if command -v dhclient >/dev/null 2>&1; then
        echo "  dhclient: da co"
    elif command -v apt-get >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        echo "  dhclient: chua co -> cai isc-dhcp-client (appliance can no)"
        # --no-install-recommends: tranh keo them goi khong can tren runner.
        if sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
                --no-install-recommends isc-dhcp-client >/dev/null 2>&1; then
            echo "  dhclient: da cai xong ($(command -v dhclient || echo 'khong thay'))"
        else
            echo "  CANH BAO: khong cai duoc isc-dhcp-client."
            echo "           Appliance co the khong lay duoc DHCP -> kiem tra se bao loi."
        fi
    else
        echo "  CANH BAO: khong co dhclient va khong co sudo de cai."
    fi
}

# ------------------------------------------------------------------ appliance
# libguestfs can mot appliance; xay/lay no truoc de biet chac chan hoat dong.
# LUU Y: 'virt-customize --help' KHONG dung appliance nao ca - no chi in tro
# giup roi thoat 0. Vi vay buoc "kiem tra" cu luon bao "san sang" trong khi
# loi that chi lo ra luc build. Dung libguestfs-test-tool: no THUC SU
# khoi dong appliance va chay mot lenh trong do.
setup_guest_network

log "Chuan bi libguestfs appliance (co the mat 1-3 phut)"
if [ "$ACCEL" = "tcg" ]; then
    # TCG: khong duoc qua tham tham; giam memory appliance
    export LIBGUESTFS_MEMSIZE=2048
fi

appliance_selftest() {
    if command -v libguestfs-test-tool >/dev/null 2>&1; then
        libguestfs-test-tool
    else
        # Fallback khi goi libguestfs-tools khong kem test tool.
        #
        # KHONG dung virt-customize tren dia rong: no phai inspect guest de
        # tim OS nen se chet voi
        #     "no operating systems were found in the guest image".
        # guestfish voi `-a /dev/null` chi can khoi dong appliance - dung
        # thu ta muon kiem tra - va khong doi guest OS.
        guestfish -a /dev/null run : debug sh 'true'
    fi
}

if ! appliance_selftest; then
    {
        echo ""
        echo "=============================================================="
        echo "LOI: libguestfs khong khoi dong duoc appliance."
        echo "Thuong gap tren runner va cach xu ly:"
        echo "  1. Kernel host khong doc duoc (supermin exited with status 1):"
        echo "       sudo chmod 0644 /boot/vmlinuz-*   # da tu dong lam o tren"
        echo "  2. Thieu /dev/kvm: da tu chuyen sang TCG, chi cham hon."
        echo "  3. Appliance hong: xoa cache roi thu lai:"
        echo "       sudo rm -rf /var/tmp/.guestfs-* ~/.guestfs-*"
        echo "  4. Thieu goi: sudo apt-get install -y libguestfs-tools"
        echo "=============================================================="
    } >&2
    exit 1
fi
echo "libguestfs san sang (appliance da khoi dong thanh cong)."

# --check: kiem tra moi truong roi thoat, khong build may ao.
# Quan trong: kiem tra CA MANG cua appliance. Lan chay truoc da qua duoc
# buoc "appliance khoi dong" nhung van chet vi trong appliance KHONG CO DNS.
# Chi kiem tra "boot duoc" la chua du.
if [ "$CHECK_ONLY" = "1" ]; then
    log "Kiem tra mang/DNS THUC SU trong appliance"

    # DUNG guestfish, KHONG dung virt-customize.
    #
    # Ly do: virt-customize phai INSPECT guest de tim he dieu hanh roi moi
    # mount/chroot vao do ma chay lenh. Vi vay no doi mot image CO OS that:
    #   - dia qcow2 rong     -> "no operating systems were found in the
    #                           guest image"
    #   - image Debian that  -> chay duoc, nhung phai tai 340 MB chi de test
    #                           mang, va van phu thuoc viec inspect thanh cong.
    #
    # guestfish voi `-a /dev/null` KHONG can guest OS: no chi can khoi dong
    # appliance (dung thu ta dang muon test) va chay lenh trong do. `--network`
    # bat mang user-mode cua QEMU cho appliance - dung thu ma apt ben trong
    # guest-install.sh se dung sau nay.
    #
    # Day la idiom chinh thuc cua libguestfs, vi du:
    #   guestfish --network -a /dev/null run
    NET_LOG="$WORK_DIR/netcheck.log"
    if ! guestfish --network -a /dev/null run : debug sh '
            set -e
            echo "=== ip -brief a ==="
            ip -brief a
            echo "=== /etc/resolv.conf ==="
            cat /etc/resolv.conf
            echo "=== getent hosts deb.debian.org ==="
            getent hosts deb.debian.org
        ' >"$NET_LOG" 2>&1; then
        echo "  Loi mang/DNS trong appliance - xem $NET_LOG"
        cat "$NET_LOG"
        {
            echo ""
            echo "=============================================================="
            echo "LOI: appliance khong co mang/DNS."
            echo ""
            echo "Nguyen nhan thuong gap tren GitHub Actions runner:"
            echo "  libguestfs chon 'passt' lam backend mang, nhung passt khong"
            echo "  truyen duoc frame tren kernel 7.0 cua runner -> DHCP that bai"
            echo "  -> khong co nameserver -> apt se bao 'Temporary failure"
            echo "  resolving' khi cai goi."
            echo ""
            echo "  setup_guest_network() da dat shim passt va cai dhcp client."
            echo "  Neu van loi: go han passt bang 'sudo apt-get remove -y passt'."
            echo "=============================================================="
        } >&2
        exit 1
    fi

    echo "Mang/DNS appliance: OK"
    echo ""
    echo "[PASS] Moi truong libguestfs + mang OK (che do --check, khong build may ao)."
    exit 0
fi

# ------------------------------------------------------------------ tai du lieu
log "Tai Debian 12 cloud image (genericcloud, ~340 MB)"
if [ -s "$BASE_IMAGE_CACHE" ]; then
    echo "  Dung lai base image da tai: $BASE_IMAGE_CACHE"
    cp "$BASE_IMAGE_CACHE" "${WORK_DIR}/base.qcow2"
else
    mkdir -p "$(dirname "$BASE_IMAGE_CACHE")"
    curl -fsSL --retry 3 --retry-delay 5 -o "${BASE_IMAGE_CACHE}.part" "$IMAGE_URL"
    mv "${BASE_IMAGE_CACHE}.part" "$BASE_IMAGE_CACHE"
    cp "$BASE_IMAGE_CACHE" "${WORK_DIR}/base.qcow2"
fi
ls -l "${WORK_DIR}/base.qcow2"

# Tai tarball release chinh thuc truoc; neu that bai (mang, 404, phien ban
# chua phat hanh) thi roi ve tarball GitHub. Ca hai deu giai nen ra cung mot
# ten thu muc 'domjudge-<VERSION>'.
mkdir -p "${WORK_DIR}/payload"
SRC_OK=0
log "Tai source DOMjudge ${DOMJUDGE_VERSION} tu domjudge.org (release chinh thuc)"
if curl -fsSL --retry 2 --retry-delay 5 -o "${WORK_DIR}/domjudge.tar.gz" \
        "$SRC_TARBALL_PRIMARY"; then
    SRC_OK=1
else
    echo "  (khong tai duoc tu domjudge.org - thu GitHub)"
fi
if [ "$SRC_OK" != "1" ]; then
    log "Tai source DOMjudge ${DOMJUDGE_VERSION} tu GitHub (git-export, can bootstrap)"
    SRC_TARBALL="$SRC_TARBALL_FALLBACK"
    curl -fsSL --retry 3 --retry-delay 5 -o "${WORK_DIR}/domjudge.tar.gz" "$SRC_TARBALL"
fi
echo "  tarball: ${SRC_TARBALL}"
tar -xzf "${WORK_DIR}/domjudge.tar.gz" -C "${WORK_DIR}/payload"
mv "${WORK_DIR}/payload/domjudge-${DOMJUDGE_VERSION}" "${WORK_DIR}/payload/domjudge-src"

# Bao truoc trong log la se phai bootstrap hay khong - de doc log la biet
# ngay, khong phai doi den luc make moi ro.
if [ -f "${WORK_DIR}/payload/domjudge-src/configure" ]; then
    echo "  co ./configure  -> khong can bootstrap"
else
    echo "  KHONG co ./configure -> guest-install.sh se bootstrap (make configure)"
fi
if [ -d "${WORK_DIR}/payload/domjudge-src/webapp/vendor" ]; then
    echo "  co webapp/vendor -> khong can composer install"
else
    echo "  KHONG co webapp/vendor -> guest-install.sh se chay composer"
fi
echo "Source DOMjudge: $(du -sh "${WORK_DIR}/payload/domjudge-src" | cut -f1)"

# ------------------------------------------------------------------ payload
log "Chuan bi payload cho virt-customize"
mkdir -p "${WORK_DIR}/payload/exam-client" "${WORK_DIR}/payload/custom-ui"

# Chep exam-client, loai bo file rac cua Windows neu co
if command -v rsync >/dev/null 2>&1; then
    rsync -a --exclude='.DS_Store' --exclude='Thumbs.db' --exclude='*.log' \
          "${EXAM_CLIENT_DIR}/" "${WORK_DIR}/payload/exam-client/"
else
    cp -a "${EXAM_CLIENT_DIR}/." "${WORK_DIR}/payload/exam-client/"
fi

# Chep custom-ui
cp -a "${CUSTOM_UI_DIR}/." "${WORK_DIR}/payload/custom-ui/"

# Script cai dat
cp "$GUEST_SCRIPT" "${WORK_DIR}/payload/guest-install.sh"
chmod +x "${WORK_DIR}/payload/guest-install.sh"

# Cau tra loi debconf bo sung (de trong cung duoc)
if [ -f "${SCRIPT_DIR}/lcoj-debconf.txt" ]; then
    cp "${SCRIPT_DIR}/lcoj-debconf.txt" "${WORK_DIR}/payload/lcoj-debconf.txt"
fi

echo "Payload:"
find "${WORK_DIR}/payload" -maxdepth 2 -type d -printf '  %p\n' | head -20

# ------------------------------------------------------------------ tao dia
# QUAN TRONG: qemu-img resize CHI mo rong CONTAINER qcow2 (kich thuoc file
# ao), KHONG dung toi phan vung ben trong. Partition /dev/sda1 van la 2.9 GB
# cua cloud image, va `x-systemd.growfs` trong /etc/fstab KHONG chay duoc -
# no chi chay khi systemd thuc su boot, ma virt-customize khong boot guest
# (chi mount filesystem roi chroot).
#
# Hau qua truoc day: chep payload 66 MB + cai DOMjudge bang apt lam day
# /dev/sda1 2.9 GB -> build chet giua chung.
#
# virt-resize mo rong THAT SU partition + filesystem ben trong, nen phai lam
# TRUOC khi chep bat cu thu gi vao image.
log "Mo rong dia len ${DISK_SIZE} bang virt-resize (mo rong ca partition)"
RESIZED_IMG="${WORK_DIR}/lcoj-domjudge.qcow2"
rm -f "$RESIZED_IMG"

# virt-resize can dia dich CHUA ton tai hoac rong. Tao khung qcow2 dung kich
# thuoc, preallocation=metadata de ghi nhanh va khong ton disk that.
qemu-img create -f qcow2 -o preallocation=metadata "$RESIZED_IMG" "$DISK_SIZE" >/dev/null

# --expand /dev/sda1: mo rong partition root (device dau tien, phan vung 1)
# cua Debian cloud image. virt-resize tu phat hien ext4 mo rong sau do.
if ! virt-resize --expand /dev/sda1 "${WORK_DIR}/base.qcow2" "$RESIZED_IMG"; then
    {
        echo ""
        echo "=============================================================="
        echo "LOI: virt-resize khong mo rong duoc /dev/sda1."
        echo ""
        echo "Kiem tra partition thuc te cua base image:"
        echo "     virt-filesystems -a .../base.qcow2 --all --long -h"
        echo "Neu partition root khong phai /dev/sda1 (vd /dev/vda1 hoac do"
        echo "GPT khac), sua tham so --expand cho dung."
        echo "=============================================================="
    } >&2
    exit 1
fi
qemu-img info "$RESIZED_IMG" | head -6

# Xac nhan ben trong: partition + filesystem phai thay kich thuoc MOI.
log "Xac nhan kich thuoc ben trong image"
virt-filesystems -a "$RESIZED_IMG" --all --long -h || true

# ------------------------------------------------------------------ customize
log "virt-customize: chep payload + chay guest-install.sh (buoc lau nhat)"

# TAT VERBOSE. Truoc day ta bat -v de thay lenh nao ben trong bi loi, nhung
# khi chep payload 66 MB thi libguestfs in hang nghin dong kieu
#     guestfsd: receive_file ...
# lam log GitHub Actions bi cat giua chung -> mat luon phan output that su
# co ich: output cua guest-install.sh (apt, debootstrap...).
#
# Log nhieu hon khong co nghia la de chan doan hon. Ta CAN output cua
# guest-install.sh, khong can trace noi bo cua libguestfs. Vi vay:
#   - khong truyen -v cho virt-customize
#   - unset cac bien moi truong debug/trace neu runner/nguoi dung dat san
#     (LIBGUESTFS_TRACE se in TUNG loi goi API, rat nhieu dong)
unset LIBGUESTFS_DEBUG LIBGUESTFS_TRACE

# --memsize tang RAM cho appliance (apt can RAM).
# KHONG dat --smp khi chay TCG: tren runner khong co /dev/kvm, nhieu vCPU
#   gia lap thuong CON CHAM HON 1 vCPU vi chi phi dong bo, va de gay loi
#   nguon luc. Chi dung --smp khi co KVM.
if [ "$ACCEL" = "kvm" ]; then
    SMP_ARGS=(--smp 2)
else
    SMP_ARGS=()
fi

virt-customize \
    -a "${WORK_DIR}/lcoj-domjudge.qcow2" \
    --memsize 3072 \
    ${SMP_ARGS[@]+"${SMP_ARGS[@]}"} \
    --copy-in "${WORK_DIR}/payload:/root/" \
    --run-command "chmod +x /root/payload/guest-install.sh" \
    --run-command "mv /root/payload /root/lcoj" \
    --run-command "/root/lcoj/guest-install.sh" \
    --run-command "rm -rf /root/lcoj" \
    --firstboot-command "systemctl enable --now create-cgroups.service domjudge-judgehost.target apache2 mariadb || true" \
    --truncate /etc/machine-id \
    --no-logfile

echo "virt-customize xong."

# ------------------------------------------------------------------ don rac
log "Nen lai image (sparse)"
mkdir -p "$(dirname "$OUT_IMAGE")"

# virt-sparsify giup giam kich thuoc rat nhieu sau khi apt cai hang tram MB
if command -v virt-sparsify >/dev/null 2>&1; then
    virt-sparsify --compress "${WORK_DIR}/lcoj-domjudge.qcow2" "$OUT_IMAGE"
else
    echo "Khong co virt-sparsify (libguestfs-tools khong day du) -> chep thang."
    cp "${WORK_DIR}/lcoj-domjudge.qcow2" "$OUT_IMAGE"
fi

log "Ket qua"
qemu-img info "$OUT_IMAGE" | head -8
ls -lh "$OUT_IMAGE"
echo ""
echo "HOAN TAT: $OUT_IMAGE"
