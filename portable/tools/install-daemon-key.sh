#!/usr/bin/env bash
# =============================================================================
#  LCOJ - Cai key SSH CHI DE CHAN DOAN (dung trong CI, KHONG vao ban phat hanh)
# =============================================================================
#
#  Van de: muon doc /proc/cmdline, journalctl, cgroup, restapi.secret ben
#  trong guest thi phai co shell. Tren may giao vien khong co. Trong CI thi
#  co the, nhung image khong co san key.
#
#  Script nay mo mot "cua sau" TAM THOI vao image de diagnose-image.sh dung
#  duoc: dat /root/.ssh/authorized_keys + bat sshd.
#
#  AN TOAN:
#    - Chi chay tren BAN SAO staging/. Ban phat hanh KHONG bao gio di qua
#      script nay (workflow goi no tren file rieng, xem ghi chu trong yml).
#    - Key sinh moi lan chay trong CI, khong commit vao repo.
#    - Neu sau nay co ai lo chay nham len image phat hanh thi key la cua
#      CI-run do, het han khi job ket thuc - nhung van phai nho go.
#
#  CACH DUNG:
#    bash portable/tools/install-daemon-key.sh <image.qcow2> <key.pub>
# =============================================================================
set -euo pipefail

IMAGE="${1:-}"
PUBKEY="${2:-}"

if [ -z "$IMAGE" ] || [ -z "$PUBKEY" ]; then
    echo "CACH DUNG: $0 <image.qcow2> <key.pub>" >&2
    exit 2
fi
if [ ! -f "$IMAGE" ]; then
    echo "LOI: khong thay image $IMAGE" >&2
    exit 1
fi
if [ ! -f "$PUBKEY" ]; then
    echo "LOI: khong thay public key $PUBKEY" >&2
    exit 1
fi

KEY=$(cat "$PUBKEY")
if [ -z "$KEY" ]; then
    echo "LOI: file public key rong" >&2
    exit 1
fi

echo "Cai key chan doan vao $IMAGE"

# --ssh-inject: libguestfs tu lo /root/.ssh, quyen 0700/0600, SELinux context.
# Dung --ssh-inject thay vi tu viet file: no xu ly dung moi chi tiet quyen,
# va khong phu thuoc phien ban sshd.
#
# Bat sshd: Debian 12 khong bat sshd mac dinh trong image cloud.
# `systemctl enable ssh` = tao symlink cho lan boot sau (ta can dieu nay vi
# guest boot lai trong diagnose-image.sh).
# `--run-command` chay trong chroot cua virt-customize, KHONG phai he thong
# dang boot - nen `systemctl enable` chi tao symlink, khong start duoc. Dung
# `ssh-keygen -A` de sinh host key (thieu host key thi sshd khong khoi dong).
# ⚠ set -e + --verbose: neu virt-customize that bai thi phai DUNG NGAY voi
# ma loi khac 0. Truoc day no im lang that bai trong run 48315608979 lam
# toan bo buoc chan doan bi bo qua ma khong ai biet.
set -e
RC=0
virt-customize -a "$IMAGE" \
    --memsize 2048 \
    --verbose \
    --ssh-inject "root:file:$PUBKEY" \
    --run-command "ssh-keygen -A" \
    --run-command "systemctl enable ssh || systemctl enable sshd" \
    --run-command "sed -i 's/^#\\?PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config" \
    --no-logfile || RC=$?

if [ "$RC" -ne 0 ]; then
    echo "LOI: virt-customize that bai (rc=$RC)." >&2
    echo "     Khong cai duoc key chan doan -> khong the doc log trong guest." >&2
    exit "$RC"
fi

# KIEM CHUNG: key PHAI nam trong image that su. Khong tin loi "thanh cong".
# virt-cat doc file truc tiep tu image ma KHONG can boot.
echo "--- Kiem chung key trong image ---"
KEY_CHK=$(mktemp)
if virt-cat -a "$IMAGE" /root/.ssh/authorized_keys > "$KEY_CHK" 2>/dev/null; then
    if grep -qF "$(awk '{print $2}' "$PUBKEY")" "$KEY_CHK"; then
        echo "[OK] authorized_keys co trong image, key khop"
    else
        echo "LOI: authorized_keys co ton tai nhung KHONG chua key cua ta." >&2
        echo "     Noi dung (che bot):" >&2
        cut -c1-40 "$KEY_CHK" >&2
        rm -f "$KEY_CHK"
        exit 1
    fi
else
    echo "LOI: khong doc duoc /root/.ssh/authorized_keys trong image." >&2
    echo "     --ssh-inject co the that bai im lang." >&2
    rm -f "$KEY_CHK"
    exit 1
fi
rm -f "$KEY_CHK"

# Kiem chung sshd se duoc bat: phai co symlink trong multi-user.target.wants.
if virt-ls -a "$IMAGE" /etc/systemd/system/multi-user.target.wants 2>/dev/null | grep -qx 'ssh.service'; then
    echo "[OK] ssh.service da duoc enable (co symlink)"
else
    echo "CANH BAO: khong thay symlink ssh.service - guest co the khong mo SSH." >&2
fi

echo "[OK] da cai key + bat sshd (CHI cho chan doan)"
