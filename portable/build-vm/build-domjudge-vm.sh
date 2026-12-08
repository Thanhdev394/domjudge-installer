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
SRC_TARBALL="https://codeload.github.com/DOMjudge/domjudge/tar.gz/refs/tags/${DOMJUDGE_VERSION}"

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

log() { echo ""; echo ">>> $*"; }

# ------------------------------------------------------------------ che do KVM
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    ACCEL="kvm"
    echo "Phat hien /dev/kvm -> dung tang toc phan cung (nhanh)."
else
    ACCEL="tcg"
    echo "KHONG co /dev/kvm -> dung TCG (phan mem, cham). Day la truong hop"
    echo "binh thuong tren GitHub Actions runner."
fi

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
for tool in qemu-img virt-customize curl tar zip unzip; do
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

# ------------------------------------------------------------------ appliance
# libguestfs can mot appliance; xay/lay no truoc de biet chac chan hoat dong.
# LUU Y: 'virt-customize --help' KHONG dung appliance nao ca - no chi in tro
# giup roi thoat 0. Vi vay buoc "kiem tra" cu luon bao "san sang" trong khi
# loi that chi lo ra luc build. Dung libguestfs-test-tool: no THUC SU
# khoi dong appliance va chay mot lenh trong do.
log "Chuan bi libguestfs appliance (co the mat 1-3 phut)"
if [ "$ACCEL" = "tcg" ]; then
    # TCG: khong duoc qua tham tham; giam memory appliance
    export LIBGUESTFS_MEMSIZE=2048
fi

appliance_selftest() {
    if command -v libguestfs-test-tool >/dev/null 2>&1; then
        libguestfs-test-tool
    else
        # Fallback khi goi libguestfs-tools khong kem test tool: bat
        # virt-customize chay tren mot image rong de no buoc phai dung appliance.
        local probe
        probe="$(mktemp -u -t lcoj-probe-XXXXXX.qcow2)"
        qemu-img create -f qcow2 "$probe" 64M >/dev/null
        # --no-network: khong can mang cho buoc thu; --format qcow2 cho ro rang
        virt-customize -a "$probe" --format qcow2 --no-network --run-command true
        local rc=$?
        rm -f "$probe"
        return $rc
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

# --check: chi kiem tra moi truong roi thoat, khong build may ao.
if [ "$CHECK_ONLY" = "1" ]; then
    echo ""
    echo "[PASS] Moi truong libguestfs OK (che do --check, khong build may ao)."
    exit 0
fi

# ------------------------------------------------------------------ tai du lieu
log "Tai Debian 12 cloud image (genericcloud, ~340 MB)"
curl -fsSL --retry 3 --retry-delay 5 -o "${WORK_DIR}/base.qcow2" "$IMAGE_URL"
ls -l "${WORK_DIR}/base.qcow2"

log "Tai source DOMjudge ${DOMJUDGE_VERSION} (~7 MB)"
curl -fsSL --retry 3 --retry-delay 5 -o "${WORK_DIR}/domjudge.tar.gz" "$SRC_TARBALL"
mkdir -p "${WORK_DIR}/payload"
tar -xzf "${WORK_DIR}/domjudge.tar.gz" -C "${WORK_DIR}/payload"
mv "${WORK_DIR}/payload/domjudge-${DOMJUDGE_VERSION}" "${WORK_DIR}/payload/domjudge-src"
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
log "Tao dia ${DISK_SIZE} tu base image"
cp "${WORK_DIR}/base.qcow2" "${WORK_DIR}/lcoj-domjudge.qcow2"
qemu-img resize "${WORK_DIR}/lcoj-domjudge.qcow2" "$DISK_SIZE"
qemu-img info "${WORK_DIR}/lcoj-domjudge.qcow2" | head -6

# ------------------------------------------------------------------ customize
log "virt-customize: chep payload + chay guest-install.sh (buoc lau nhat)"
# -v (--verbose): in chi tiet tien trinh ben trong VM. Rat can khi apt /
#   debootstrap ben trong that bai - neu khong co -v thi libguestfs chi tra
#   ve "error status 1" ma khong cho biet lenh nao hong.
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
    -v \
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
