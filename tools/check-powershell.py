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


def main() -> int:
    rc = 0
    for path in sys.argv[1:]:
        rc |= check_ps(path)
        rc |= check_csharp(path)
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
