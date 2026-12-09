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
virt-customize -a "$IMAGE" \
    --memsize 2048 \
    --ssh-inject "root:file:$PUBKEY" \
    --run-command "ssh-keygen -A || true" \
    --run-command "systemctl enable ssh 2>&1 || systemctl enable sshd 2>&1 || true" \
    --run-command "sed -i 's/^#\\?PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config" \
    --no-logfile

echo "[OK] da cai key + bat sshd (CHI cho chan doan)"
