#!/usr/bin/env python3
"""Kiem tra file cau hinh Safe Exam Browser (.seb).

SEB (ban Windows) doc file plist XML KHONG ma hoa, va tu choi cac truong hop sau:
  * File co comment XML (<!-- ... -->) -> parser tu choi.
  * hashedQuitPassword khong phai 64 ky tu hex (Base16 SHA-256).
  * URLFilterRules sai cau truc.

Kiem tra them:
  * startURL phai la http(s)://host:port
  * createNewDesktop phai la <true/> (theo yeu cau)
  * permittedProcesses phai gom devcpp.exe va codeblocks.exe
  * allowUserToChooseApp phai la <true/>

Chay: python3 tools/check-seb.py [duong/dan.seb ...]
"""
import glob
import hashlib
import plistlib
import re
import sys

# Placeholder trong file .seb mau - lcoj-lockdown.ps1 thay the luc chay.
PLACEHOLDER_STARTURL = "__LCOJ_STARTURL__"

SUPERVISOR_PASSWORD = "lcoj2026"
EXPECTED_HASH = hashlib.sha256(SUPERVISOR_PASSWORD.encode()).hexdigest()

REQUIRED_KEYS = [
    "startURL",
    "hashedQuitPassword",
    "createNewDesktop",
    "URLFilterEnable",
    "permittedProcesses",
    "allowUserToChooseApp",
]


def check(path: str) -> int:
    problems = []
    print(f"== {path} ==")
    raw = open(path, "rb").read()

    # --- 1. Comment XML
    if b"<!--" in raw:
        problems.append("chua comment XML - SEB se tu choi parse")

    # --- 2. Parse plist
    try:
        data = plistlib.loads(raw)
    except Exception as exc:
        print(f"  [FAIL] khong phai plist hop le: {exc}")
        return 1

    if not isinstance(data, dict):
        print("  [FAIL] root khong phai dict")
        return 1

    # --- 3. Khoa bat buoc
    for key in REQUIRED_KEYS:
        if key not in data:
            problems.append(f"thieu khoa bat buoc: {key}")

    # --- 4. hashedQuitPassword
    h = data.get("hashedQuitPassword", "")
    if not isinstance(h, str):
        problems.append("hashedQuitPassword khong phai string")
    else:
        if not re.fullmatch(r"[0-9a-fA-F]{64}", h):
            problems.append("hashedQuitPassword khong phai 64 ky tu hex")
        if h.lower() != EXPECTED_HASH:
            problems.append(
                f"hashedQuitPassword khong phai SHA-256 cua '{SUPERVISOR_PASSWORD}'"
            )
        if h != h.lower():
            problems.append("hashedQuitPassword nen viet chu thuong")

    # --- 5. startURL
    #
    # File .seb dong goi la MOT KHUNG (template) - no khong the biet truoc IP
    # cua tung phong thi. lcoj-lockdown.ps1 (New-ContestSebFile) sinh file
    # .seb thuc o %TEMP%\lcoj_contest.seb bang cach thay placeholder
    # __LCOJ_STARTURL__ bang http://<IP>:<Port>/ vua nhap.
    #
    # Vi vay: hoac la URL that, hoac la DUNG placeholder tren.
    url = data.get("startURL", "")
    if url == PLACEHOLDER_STARTURL:
        pass  # template - hop le
    elif not re.fullmatch(r"https?://[^\s/]+(:\d+)?(/.*)?", url or ""):
        problems.append(
            f"startURL khong hop le: {url!r} (phai la http(s)://host:port "
            f"hoac placeholder {PLACEHOLDER_STARTURL})"
        )

    # --- 6. createNewDesktop
    if data.get("createNewDesktop") is not True:
        problems.append("createNewDesktop phai la <true/>")

    # --- 7. allowUserToChooseApp
    if data.get("allowUserToChooseApp") is not True:
        problems.append("allowUserToChooseApp phai la <true/>")

    # --- 8. URLFilterRules
    rules = data.get("URLFilterRules", [])
    if data.get("URLFilterEnable") is not True:
        problems.append("URLFilterEnable phai la <true/>")
    if not isinstance(rules, list) or not rules:
        problems.append("URLFilterRules rong")
    else:
        for i, rule in enumerate(rules):
            if not isinstance(rule, dict):
                problems.append(f"URLFilterRules[{i}] khong phai dict")
                continue
            for key in ("active", "expression", "action"):
                if key not in rule:
                    problems.append(f"URLFilterRules[{i}] thieu {key!r}")
            if rule.get("action") not in (0, 1):
                problems.append(
                    f"URLFilterRules[{i}].action phai la 0 (block) hoac 1 (allow),"
                    f" dang la {rule.get('action')!r}"
                )

    # --- 9. permittedProcesses
    procs = data.get("permittedProcesses", [])
    exes = set()
    if not isinstance(procs, list) or not procs:
        problems.append("permittedProcesses rong")
    else:
        for i, proc in enumerate(procs):
            if not isinstance(proc, dict):
                problems.append(f"permittedProcesses[{i}] khong phai dict")
                continue
            exe = proc.get("executable")
            if not exe:
                problems.append(f"permittedProcesses[{i}] thieu 'executable'")
            else:
                exes.add(exe.lower())
            if "title" not in proc:
                problems.append(f"permittedProcesses[{i}] thieu 'title'")
        for need in ("devcpp.exe", "codeblocks.exe"):
            if need not in exes:
                problems.append(f"permittedProcesses thieu {need}")

    # --- 10. Ket qua
    for key in REQUIRED_KEYS:
        if key in data:
            value = data[key]
            if isinstance(value, list):
                print(f"  {key}: list[{len(value)}]")
            else:
                print(f"  {key}: {value!r}")
    print(f"  SHA-256('{SUPERVISOR_PASSWORD}') = {EXPECTED_HASH}")

    if problems:
        print(f"  [FAIL] {len(problems)} van de")
        for p in problems:
            print(f"    - {p}")
        return 1
    print("  [PASS] file .seb hop le")
    return 0


def main() -> int:
    paths = sys.argv[1:] or sorted(glob.glob("exam-client/*.seb"))
    if not paths:
        print("[FAIL] khong tim thay file .seb")
        return 1
    rc = 0
    for path in paths:
        rc |= check(path)
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
