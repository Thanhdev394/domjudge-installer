#!/usr/bin/env python3
"""Kiem tra thu tu tham so cua cac lenh libguestfs (virt-customize, virt-ls,
virt-cat, virt-df, virt-sparsify...).

LY DO TON TAI:
    virt-customize bao:
        error: --format parameter must appear before -a parameter
    va khong lam gi ca. Loi nay tung lot ra CI va lam mat mot lan chay ~15
    phut chi vi mot tham so dat sai cho. Kiem tra tinh o day re hon nhieu.

Quy tac: trong MOT lenh, moi tham so cua virt-* phai dung TRUOC '-a'/'--add'.
Ngoai le: các tham số của chính -a (tức là ngay sau -a) không tính.
"""

import re
import sys

LIBGUESTFS_CMDS = (
    "virt-customize", "virt-ls", "virt-cat", "virt-df", "virt-sparsify",
    "virt-sysprep", "virt-tail", "virt-diff", "virt-edit", "virt-copy-in",
    "virt-copy-out", "guestfish", "guestmount",
)

# Tham so phai dung truoc -a.
# LUU Y: --no-network va --network LA tham so doc lap, dung SAU -a van hop le;
# chi --format (va --add/--domain) moi co rang buoc thu tu. Danh sach duoi day
# chi gom nhung thu THUC SU bi virt-customize tu choi khi dat sau -a.
MUST_PRECEDE_A = ("--format",)


def logical_lines(path):
    """Gop cac dong noi tiep bang '\\' thanh mot lenh logic, giu so dong goc."""
    with open(path, encoding="utf-8", errors="replace") as fh:
        raw = fh.readlines()

    buf, start, in_heredoc = [], 0, None
    for i, line in enumerate(raw, 1):
        stripped = line.strip()

        # Bo qua heredoc cua shell (SHIM, PYCHECK...)
        if in_heredoc:
            if stripped == in_heredoc:
                in_heredoc = None
            continue
        m = re.search(r"<<-?\s*'?([A-Za-z_][A-Za-z0-9_]*)'?\s*$", line)
        if m:
            in_heredoc = m.group(1)
            continue

        if not buf:
            start = i
        if stripped.endswith("\\"):
            buf.append(stripped[:-1].strip())
        else:
            buf.append(stripped)
            yield start, " ".join(buf)
            buf = []
    if buf:
        yield start, " ".join(buf)


def check_file(path):
    problems = []
    for lineno, cmd in logical_lines(path):
        if cmd.lstrip().startswith("#"):
            continue
        for tool in LIBGUESTFS_CMDS:
            if not re.search(r"(^|[\s;&|(])" + re.escape(tool) + r"\b", cmd):
                continue

            # Tim vi tri cua -a / --add
            m = re.search(r"(?:^|\s)(-a|--add)(?:\s|=)", cmd)
            if not m:
                continue
            a_pos = m.start()

            for opt in MUST_PRECEDE_A:
                for om in re.finditer(r"(?:^|\s)" + re.escape(opt) + r"(?:\s|=|$)",
                                      cmd):
                    if om.start() > a_pos:
                        problems.append(
                            (lineno, tool, opt,
                             "phai dung TRUOC -a/--add, dang nam SAU"))
    return problems


def main(argv):
    targets = argv[1:] or [
        "portable/build-vm/guest-install.sh",
        "portable/build-vm/lcoj-customize.sh",
    ]
    total = 0
    for path in targets:
        print(f"== {path} ==")
        probs = check_file(path)
        for lineno, tool, opt, msg in probs:
            print(f"  [FAIL] dong {lineno}: '{tool}': {opt} {msg}")
            total += 1
        if not probs:
            print("  [PASS] thu tu tham so libguestfs hop le")
    print()
    if total:
        print(f"[FAIL] {total} loi thu tu tham so")
        print("Sua: dat cac tham so nhu --format/--network TRUOC -a, vi du:")
        print("  virt-customize --format qcow2 -a disk.qcow2 --run-command true")
        return 1
    print("[PASS] tat ca lenh libguestfs dung thu tu")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
