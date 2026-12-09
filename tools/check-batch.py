#!/usr/bin/env python3
"""Kiem tra tinh hop le co ban cua file .bat (Windows batch).

Khong co trinh thong dich batch cho Linux, nen kiem tra theo cac luat da biet
gay loi that su tren Windows:

  1. Dong qua dai (> 8191 ky tu) khung xu ly loi.
  2. Cu phap caret (^) cuoi dong: \r\n phai theo sau caret, khong duoc space.
  3. Trong khoi ( ... ) moi dong phai can bang ngoac don, va khong duoc
     dung < hoac > khong escape. Ta chi kiem tra dong ngoac.
  4. Nhan (label) duoc goto/ call nhung khong ton tai.
  5. Nhan trung ten.
  6. Nhan ":eof" / goto :eof hop le.
  7. CRLF: tat ca dong phai ket thuc bang \r\n.

Chay: python3 tools/check-batch.py <file.bat> [...]
"""
import re
import sys


def check(path: str) -> int:
    raw = open(path, "rb").read()
    problems = []
    notices = []

    # --- encoding: batch co the chua tieng Viet -> phai la UTF-8 hop le
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError as exc:
        problems.append((0, "khong phai UTF-8 hop le", str(exc)))
        return report(path, problems, notices)

    # --- CRLF
    lf_total = raw.count(b"\n")
    crlf_total = raw.count(b"\r\n")
    if lf_total != crlf_total:
        problems.append((0, "co dong chi dung LF (Windows batch can CRLF)",
                         f"{lf_total - crlf_total} dong"))

    lines = text.split("\r\n") if crlf_total else text.split("\n")

    labels = {}
    gotos = set()
    call_targets = set()

    for idx, line in enumerate(lines, start=1):
        # 1. do dai dong
        if len(line) > 8000:
            problems.append((idx, "dong qua dai", f"{len(line)} ky tu"))

        stripped = line.strip()

        # 2. caret cuoi dong khong duoc co khoang trang theo sau
        if stripped.endswith("^") and line != line.rstrip():
            problems.append((idx, "caret ^ cuoi dong nhung con khoang trang", line[-30:]))

        # 3. nhan
        m = re.match(r"^:([A-Za-z0-9_\-]+)\s*$", stripped)
        if m:
            name = m.group(1).lower()
            if name in labels:
                problems.append((idx, "nhan trung", ":" + name))
            labels[name] = idx

        # 4. goto / call
        for gm in re.finditer(r"\bgoto\s+:?([A-Za-z0-9_\-]+)", stripped, re.I):
            gotos.add((gm.group(1).lower(), idx))
        for cm in re.finditer(r"\bcall\s+:([A-Za-z0-9_\-]+)", stripped, re.I):
            call_targets.add((cm.group(1).lower(), idx))

    # 5. nhan khong ton tai
    for name, idx in sorted(gotos | call_targets, key=lambda x: x[1]):
        if name == "eof":
            continue
        if name not in labels:
            problems.append((idx, f"goto/call toi nhan khong ton tai", ":" + name))

    # 6. nhan khai bao ma khong dung (chi la thong tin)
    used = {n for n, _ in gotos} | {n for n, _ in call_targets}
    for name, idx in labels.items():
        if name not in used:
            notices.append((idx, "nhan khong duoc goto/call", ":" + name))

    # 7. can bang ngoac don ngoai khoi ( ... ) theo dong
    #    DONG THOI: goto/call BEN TRONG khoi ngoac la loi nghiem trong.
    #
    #    Khi CMD gap `goto` ben trong khoi `( ... )`, no phai thoat khoi toan
    #    bo khoi da duoc phan tich truoc do. Trong nhieu truong hop (dac biet
    #    khi khoi long nhieu cap) ngu canh `setlocal` bi mat va script ket
    #    thuc BAT NGO -> khong bao gio toi `pause` -> cua so .bat dong ngay
    #    sau khi mo ("cua so tat phup trong mili giay").
    #
    #    Da gap that: portable/teacher/1_MO_PHONG_THI.bat co
    #        if exist (...) ( if defined (...) ( if not errorlevel 1 (
    #            goto :mo_trinh_duyet
    #        ) ) )
    #    -> cua so tat phup. Cach dung: dat BIEN trong khoi, roi kiem tra
    #    bien do SAU khi khoi dong.
    depth = 0
    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("REM") or stripped.startswith("::"):
            continue
        low = stripped.lower()
        if depth > 0 and (re.match(r"^goto\s", low) or re.match(r"^call\s+:", low)):
            problems.append((idx, "goto/call BEN TRONG khoi ngoac (script se thoat bat ngo)",
                             f"{stripped[:50]} (dang trong {depth} cap ngoac)"))
        # bo qua chuoi trong "..." don gian
        no_str = re.sub(r'"[^"]*"', '""', stripped)
        # bo ngoac da escape ^( va ^) - chung la ky tu literal, khong mo khoi
        no_str = no_str.replace("^(", "").replace("^)", "")
        opens = no_str.count("(")
        closes = no_str.count(")")
        depth += opens - closes
        if depth < 0:
            problems.append((idx, "ngoac don dong som", stripped[:60]))
            depth = 0
    if depth != 0:
        problems.append((len(lines), f"lech {depth} dau ngoac don", ""))

    return report(path, problems, notices)


def report(path: str, problems, notices) -> int:
    print(f"== {path} ==")
    for idx, kind, detail in notices:
        print(f"  note  dong {idx}: {kind} {detail!r}")
    if not problems:
        print("  [PASS] batch khong co loi phat hien duoc")
        return 0
    print(f"  [FAIL] {len(problems)} loi")
    for idx, kind, detail in problems[:30]:
        print(f"    dong {idx}: {kind} -> {detail!r}")
    return 1


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    rc = 0
    for path in sys.argv[1:]:
        rc |= check(path)
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
