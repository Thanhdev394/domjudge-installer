#!/usr/bin/env python3
"""Kiem tra encoding cua cac file se duoc dong goi cho Windows.

Windows rat khong kien nhan voi encoding sai:
  * .bat  : phai CRLF. Neu dung LF, CMD noi sai dong, hong goto/nhan.
  * .ps1  : phai CRLF (Windows PowerShell 5.1 nghien cuu CRLF va BOM).
  * .txt  : phai co BOM UTF-8 + CRLF thi Notepad moi hien tieng Viet dung.
  * .seb  : khong duoc co comment XML.
  * .sh   : phai LF (chay tren Linux, CRLF se gay "bad interpreter").
  * .yml  : LF.

Chay: python3 tools/check-encoding.py
"""
import glob
import sys

BOM = b"\xef\xbb\xbf"

# (glob, bat buoc CRLF, bat buoc BOM, mo ta)
RULES = [
    ("exam-client/*.bat",            True,  False, "batch"),
    # PowerShell 5.1 tren Windows doc file .ps1 theo codepage he thong (thuong
    # la Windows-1258 hoac 1252) neu KHONG co BOM. Chuoi tieng Viet co dau
    # trong script se bi doc sai -> WinForms hien ky tu rac / dau hoi.
    # BAT BUOC: UTF-8 + BOM (va van phai CRLF).
    ("exam-client/*.ps1",            True,  True,  "powershell"),
    ("portable/teacher/*.bat",       True,  False, "batch"),
    ("portable/teacher/*.txt",       True,  True,  "huong dan (Notepad)"),
    ("exam-client/*.seb",            False, False, "plist SEB"),
    ("exam-client/*.md",             False, False, "tai lieu"),
    ("exam-client/*.zip",            False, False, "nhi phan"),  # bo qua
    ("portable/build-vm/*.sh",       False, False, "bash"),
]


# Ky tu ngoai ASCII ma ta muon CAM trong .ps1 (emoji, pictograph).
# Ly do: Windows PowerShell 5.1 + WinForms khong co glyph -> o vuong / loi font.
_EMOJI_RANGES = [
    (0x1F300, 0x1FAFF),   # emoji / symbol
    (0x2600, 0x27BF),     # misc symbols + dingbats
    (0xFE0F, 0xFE0F),     # variation selector-16
    (0x2190, 0x21FF),     # arrows
]


def _has_emoji(text: str) -> list:
    """Tra ve danh sach (vi tri, ky tu) cua ky tu emoji trong text."""
    hits = []
    for idx, ch in enumerate(text):
        cp = ord(ch)
        for lo, hi in _EMOJI_RANGES:
            if lo <= cp <= hi:
                hits.append((idx, ch))
                break
    return hits


def check(path: str, want_crlf: bool, want_bom: bool, kind: str) -> list:
    problems = []
    raw = open(path, "rb").read()

    # --- valid UTF-8
    try:
        raw.decode("utf-8-sig")
    except UnicodeDecodeError as exc:
        problems.append(f"khong phai UTF-8 hop le: {exc}")
        return problems

    # --- BOM
    has_bom = raw.startswith(BOM)
    if want_bom and not has_bom:
        problems.append("thieu BOM UTF-8 (Notepad tren Windows can BOM)")

    # --- line endings
    lf_total = raw.count(b"\n")
    crlf_total = raw.count(b"\r\n")
    bare_lf = lf_total - crlf_total
    if want_crlf:
        if bare_lf > 0:
            problems.append(f"co {bare_lf} dong chi dung LF (can CRLF)")
    else:
        if crlf_total > 0:
            problems.append(f"co {crlf_total} dong CRLF (can LF)")

    # --- XML comment trong .seb
    if path.endswith(".seb") and b"<!--" in raw:
        problems.append("chua comment XML (SEB tu choi parse)")

    # --- .ps1: CAM emoji / ky tu ngoai ASCII trong chuoi hien thi
    #
    # Windows PowerShell 5.1 + WinForms khong co glyph emoji -> hien o vuong
    # hoac lam lech font ca thanh HUD. Yeu cau cua de bai: "TUYET DOI khong
    # dung emoji/icon Unicode".
    #
    # Chi canh bao chu khong fail ca build, vi comment tieng Viet co dau van
    # chap nhan duoc (no khong hien ra UI). Nhung neu emoji nam trong CHUOI
    # (giua dau nhay) thi moi la loi that.
    if path.endswith(".ps1"):
        try:
            text = raw.decode("utf-8-sig")
        except UnicodeDecodeError:
            text = ""
        # tim emoji trong cac chuoi nhay don
        import re as _re
        for m in _re.finditer(r"'([^'\n]*)'", text):
            hits = _has_emoji(m.group(1))
            if hits:
                line_no = text[: m.start()].count("\n") + 1
                chars = ", ".join(f"U+{ord(c):04X}" for _, c in hits[:3])
                problems.append(
                    f"dong {line_no}: chuoi chua emoji/ky tu Unicode ({chars}) "
                    f"-> WinForms se hien o vuong"
                )

    return problems


def main() -> int:
    rc = 0
    seen = set()
    for pattern, want_crlf, want_bom, kind in RULES:
        for path in sorted(glob.glob(pattern)):
            if path in seen:
                continue
            seen.add(path)
            if path.endswith(".zip"):
                print(f"  [SKIP] {path} (nhi phan)")
                continue
            problems = check(path, want_crlf, want_bom, kind)
            raw = open(path, "rb").read()
            crlf_n = raw.count(b"\r\n")
            lf_n = raw.count(b"\n")
            bom_s = "co" if raw.startswith(BOM) else "khong"
            info = "CRLF=" + str(crlf_n) + " LF=" + str(lf_n) + " BOM=" + bom_s
            if problems:
                rc = 1
                print(f"  [FAIL] {path}  ({info})")
                for p in problems:
                    print(f"         - {p}")
            else:
                print(f"  [PASS] {path}  ({info})")

    print()
    if rc == 0:
        print("[PASS] tat ca file co encoding dung cho Windows")
    else:
        print("[FAIL] co file sai encoding")
    return rc


if __name__ == "__main__":
    sys.exit(main())
