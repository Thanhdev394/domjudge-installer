#!/usr/bin/env python3
"""Kiem tra cu phap PowerShell bang tree-sitter-powershell + kiem tra C# nhung trong Add-Type.

Chay: /tmp/psenv/bin/python tools/check-powershell.py exam-client/lcoj-lockdown.ps1
"""
import re
import sys

import tree_sitter
import tree_sitter_powershell as tsp

ERROR_NODES = {"ERROR", "MISSING"}


def walk(node):
    yield node
    for child in node.children:
        yield from walk(child)


def check_ps(path: str) -> int:
    src = open(path, "rb").read()
    lang = tree_sitter.Language(tsp.language())
    parser = tree_sitter.Parser(lang)
    tree = parser.parse(src)

    problems = []
    for node in walk(tree.root_node):
        if node.type in ERROR_NODES:
            line = src[: node.start_byte].count(b"\n") + 1
            snippet = src[node.start_byte:node.end_byte][:120].decode("utf-8", "replace")
            problems.append((line, node.type, snippet.replace("\n", " ")))

    print(f"== {path} ==")
    print(f"  root: {tree.root_node.type}, has_error={tree.root_node.has_error}")
    if not problems:
        print("  [PASS] khong co loi cu phap PowerShell")
        return 0

    print(f"  [FAIL] {len(problems)} loi cu phap")
    for line, kind, snip in problems[:40]:
        print(f"    dong {line}: {kind} -> {snip!r}")
    return 1


CS_ALLOWED = {
    "string", "int", "long", "bool", "void", "short", "uint", "byte",
    "object", "double", "float", "char", "decimal",
    "String", "Int32", "IntPtr", "Int64", "Boolean", "UInt32", "UInt64",
    "Marshal", "DllImport", "StructLayout", "LayoutKind", "CharSet",
    "UnmanagedType", "MarshalAs", "TcpClient", "IAsyncResult",
    "Exception", "System", "Runtime", "InteropServices", "Net", "Sockets",
    "Lcoj", "Native", "DEVMODE", "typeof", "true", "false", "null",
    "if", "else", "for", "while", "try", "catch", "finally", "return",
    "new", "this", "public", "private", "static", "const", "readonly",
    "namespace", "class", "struct", "out", "ref", "get", "set",
    "Count", "Length", "Connected", "Close", "BeginConnect", "EndConnect",
    "AsyncWaitHandle", "WaitOne", "SizeOf", "TryParse",
}


def check_csharp(ps_path: str) -> int:
    text = open(ps_path, encoding="utf-8").read()
    m = re.search(r"@'\n(.*?)\n'@", text, re.S)
    if not m:
        print("  [SKIP] khong tim thay khoi Add-Type C#")
        return 0
    start_line = text[: m.start()].count("\n") + 1
    cs = m.group(1)

    problems = []
    # 1. String interpolation ($"..." ) khong hop le voi C# 5
    for i, line in enumerate(cs.splitlines(), start=start_line):
        if re.search(r'\$"', line):
            problems.append((i, "string interpolation ($\") khong hop le trong C# 5", line.strip()))

    # 2. out var / pattern matching / null-conditional cua C# 6+
    for i, line in enumerate(cs.splitlines(), start=start_line):
        if re.search(r"\bout\s+var\b", line):
            problems.append((i, "out var (C# 7) khong hop le", line.strip()))
        if re.search(r"\?\.", line):
            problems.append((i, "toan tu ?. (C# 6) khong hop le", line.strip()))
        if re.search(r"\bis\s+\w+\s+\w+\b", line):
            problems.append((i, "pattern matching (C# 7) khong hop le", line.strip()))

    # 3. Can bang ngoac nhon
    depth = 0
    for i, line in enumerate(cs.splitlines(), start=start_line):
        # bo qua chuoi va comment don gian
        stripped = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        stripped = re.sub(r"//.*$", "", stripped)
        depth += stripped.count("{") - stripped.count("}")
        if depth < 0:
            problems.append((i, "dong ngoac nhon thua", line.strip()))
            depth = 0
    if depth != 0:
        problems.append((start_line, f"lech {depth} dau ngoac nhon", ""))

    # 4. Liet ke cac ham Win32 da khai bao de doi chieu thu cong
    decls = re.findall(r"public static extern [\w<>\[\]]+ (\w+)\(", cs)
    print(f"  C# block: {start_line}..{start_line + len(cs.splitlines()) - 1}")
    print(f"  Win32 API khai bao ({len(decls)}): {', '.join(sorted(decls))}")

    if not problems:
        print("  [PASS] khoi C# khong co loi cu phap / API C#6+")
        return 0

    print(f"  [FAIL] {len(problems)} van de trong khoi C#")
    for line, kind, snippet in problems:
        print(f"    dong {line}: {kind} -> {snippet!r}")
    return 1


# ============================================================ BIEN CHUA KHAI BAO
# Lop loi da lam hong ban 19: Invoke-SystemCheck tra ve
#     Browser = $browser
# nhung trong function chi co $browserInfo. PowerShell khong co StrictMode nen
# bien la -> $null, khong bao loi. Ket qua: bang kiem tra in [PASS] cho
# "Trinh duyet mac dinh -> brave.exe", roi dong 1293 nhan $null va chan hoc
# sinh voi "Khong co trinh duyet de mo phong thi."
#
# Rule nay tim bien duoc DOC ma khong duoc GAN trong cung function.

PS_AUTO = {
    # bien tu dong cua PowerShell
    "_", "args", "input", "this", "matches", "psitem", "pscmdlet",
    "psboundparameters", "error", "host", "stacktrace", "lastexitcode",
    "pshome", "pwd", "pid", "null", "true", "false", "myinvocation",
    "executioncontext", "nestedpromptlevel", "psculture", "psuiculture",
    "psversiontable", "shellid", "home", "profile", "islinux", "ismacos",
    "iswindows", "iscoreclr", "outputencoding", "erroractionpreference",
    "progresspreference", "warningpreference", "verbosepreference",
    "debugpreference", "informationpreference", "confirmpreference",
    "whatifpreference", "scriptname", "ofs",
    # $PSScriptRoot / $PSCommandPath: thu muc & duong dan cua file .ps1 dang chay.
    # PowerShell tu dien - KHONG phai bien chua khai bao.
    "psscriptroot", "pscommandpath", "pseditor",
    # scope / drive
    "script", "global", "local", "private", "env", "function", "variable",
    # tham so cua Register-ObjectEvent: param($sender, $e) khai bao trong
    # scriptblock long ben trong nen bo quet co ban khong thay.
    "sender", "e", "eventargs", "event",
}


def _split_functions(src):
    """Tra ve {ten: (than, dong_bat_dau)} cho tung function."""
    out = {}
    for m in re.finditer(r"^function\s+([\w\-]+)\s*\{", src, re.M):
        name = m.group(1)
        start = m.end()
        depth = 1
        i = start
        while i < len(src) and depth > 0:
            if src[i] == "{":
                depth += 1
            elif src[i] == "}":
                depth -= 1
            i += 1
        line0 = src[: m.start()].count("\n") + 1
        out[name] = (src[start:i - 1], line0)
    return out


def check_undeclared_vars(ps_path: str) -> int:
    src = open(ps_path, encoding="utf-8").read()

    # Script-level param() -> bien dung chung, moi function deu doc duoc.
    script_params = set()
    pm = re.search(r"\[CmdletBinding\(\)\]\s*param\s*\((.*?)\)", src, re.S)
    if not pm:
        pm = re.search(r"^param\s*\((.*?)\)", src, re.S | re.M)
    if pm:
        script_params = set(re.findall(r"\$(\w+)", pm.group(1)))

    # Bien khai bao o CAP SCRIPT (ngoai moi function) -> moi function deu
    # doc duoc qua scope chain. Vi du 2_THOAT_PHONG_THI.ps1:
    #     $logFile = Join-Path $env:TEMP 'lcoj_anticheat.log'   # cap script
    #     function Write-LogLine { ... -LiteralPath $logFile ... }   # hop le
    funcs = _split_functions(src)
    script_level = src
    for body, _ in funcs.values():
        script_level = script_level.replace(body, '')
    script_vars = {v.lower() for v in re.findall(
        r"(?m)^\s*\$(\w+)\s*=", script_level)}
    script_vars |= {v.lower() for v in re.findall(
        r"(?m)^\s*\$(\w+)\s*\+=", script_level)}

    problems = []
    for fname, (body, line0) in funcs.items():
        # bo comment
        b = re.sub(r"(?m)^\s*#.*$", "", body)
        b = re.sub(r"<#.*?#>", "", b, flags=re.S)

        declared = set(script_params)
        # param() co the trai nhieu dong va co block comment <# #> ben trong.
        # Tim tu "param(" roi can bang ngoac de lay dung than.
        for pm2 in re.finditer(r"\bparam\s*\(", b, re.I):
            k = pm2.end()
            d2 = 1
            while k < len(b) and d2 > 0:
                if b[k] == "(":
                    d2 += 1
                elif b[k] == ")":
                    d2 -= 1
                k += 1
            declared |= {v.lower() for v in re.findall(r"\$(\w+)", b[pm2.end():k])}

        assigned = set(re.findall(r"\$(\w+)\s*(?:=(?!=)|\+=|-=|\*=|/=|%=)", b))
        assigned |= set(re.findall(r"\[ref\]\s*\$(\w+)", b))
        assigned |= set(re.findall(r"foreach\s*\(\s*\$(\w+)", b))
        assigned |= set(re.findall(r"param\s*\([^)]*\$(\w+)", b, re.S))

        # bien $script:X / $global:X -> X nam ngoai pham vi kiem tra
        scoped = set(re.findall(r"\$(?:script|global|local|private|env|function|variable):(\w+)", b, re.I))

        # So khop KHONG phan biet hoa/thuong ($Matches, $PID, $Host...).
        read = {v.lower() for v in re.findall(r"(?<![:\w])\$(\w+)", b)}
        assigned = {v.lower() for v in assigned}
        declared = {v.lower() for v in declared}
        scoped = {v.lower() for v in scoped}
        # loai bo nhung bien da co scope prefix
        missing = read - assigned - declared - PS_AUTO - scoped - script_vars

        if missing:
            rel = line0
            for v in sorted(missing):
                # tim dong thuc te
                for k, ln in enumerate(b.splitlines()):
                    if re.search(r"\$" + re.escape(v) + r"\b", ln) and not re.match(r"\s*#", ln):
                        rel = line0 + k + 1
                        break
                problems.append((rel, fname, v))

    print("  [undeclared-vars] quet bien doc ma khong gan")
    if not problems:
        print("    [PASS] khong co bien chua khai bao")
        return 0

    print(f"    [FAIL] {len(problems)} bien chua khai bao:")
    for line, fn, var in problems:
        print(f"      dong ~{line}: ${var} trong {fn}() -> se la $null")
    return 1


def main() -> int:
    rc = 0
    for path in sys.argv[1:]:
        rc |= check_ps(path)
        rc |= check_csharp(path)
        rc |= check_undeclared_vars(path)
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
