#!/usr/bin/env python3
"""Kiem tra cau truc .ps1: can bang {} () [] va block here-string.

tree-sitter chi bat loi cu phap cuc bo; script nay bat loi "quen dong ngoac"
o muc toan file - loai loi hay gap khi splice code bang script.
"""
import sys

# Ky tu mo/dong tuong ung
PAIRS = {'{': '}', '(': ')', '[': ']'}
CLOSERS = {v: k for k, v in PAIRS.items()}


def scan(path):
    text = open(path, encoding='utf-8-sig').read()
    lines = text.split('\n')
    stack = []
    problems = []

    in_block_comment = False
    in_single_heredoc = False   # @' ... '@
    in_double_heredoc = False   # @" ... "@
    heredoc_start_line = 0

    for ln, line in enumerate(lines, 1):
        raw = line.rstrip('\r')
        stripped = raw.strip()

        # --- here-string
        if not in_single_heredoc and not in_double_heredoc:
            if stripped.endswith("@'"):
                in_single_heredoc = True
                heredoc_start_line = ln
                continue
            if stripped.endswith('@"'):
                in_double_heredoc = True
                heredoc_start_line = ln
                continue
        else:
            if in_single_heredoc and stripped == "'@":
                in_single_heredoc = False
                continue
            if in_double_heredoc and stripped == '"@':
                in_double_heredoc = False
                continue
            continue  # noi dung here-string - khong dem ngoac

        # --- block comment <# ... #>
        if in_block_comment:
            if '#>' in raw:
                in_block_comment = False
            continue
        if '<#' in raw:
            after = raw.split('<#', 1)[1]
            if '#>' not in after:
                in_block_comment = True
                continue

        # --- bo comment dong (# khong nam trong chuoi)
        code = ''
        in_s = in_d = False
        i = 0
        while i < len(raw):
            ch = raw[i]
            if in_s:
                if ch == "'":
                    if i + 1 < len(raw) and raw[i + 1] == "'":
                        i += 2
                        continue
                    in_s = False
                i += 1
                continue
            if in_d:
                if ch == '`' and i + 1 < len(raw):
                    i += 2
                    continue
                if ch == '"':
                    in_d = False
                i += 1
                continue
            if ch == "'":
                in_s = True
            elif ch == '"':
                in_d = True
            elif ch == '#':
                break
            code += ch
            i += 1

        # --- dem ngoac tren phan code
        j = 0
        while j < len(code):
            ch = code[j]
            # bo escape `X
            if ch == '`':
                j += 2
                continue
            if ch in PAIRS:
                stack.append((ch, ln))
            elif ch in CLOSERS:
                if not stack:
                    problems.append(f"dong {ln}: '{ch}' dong ma khong co '{CLOSERS[ch]}' mo")
                else:
                    op, oln = stack.pop()
                    if op != CLOSERS[ch]:
                        problems.append(
                            f"dong {ln}: '{ch}' khong khop voi '{op}' mo o dong {oln}"
                        )
            j += 1

    if in_single_heredoc or in_double_heredoc:
        problems.append(f"here-string mo o dong {heredoc_start_line} nhung khong dong")
    if in_block_comment:
        problems.append("block comment '<#' khong dong")
    for op, ln in stack:
        problems.append(f"dong {ln}: '{op}' khong duoc dong")

    return problems


def main():
    rc = 0
    for path in sys.argv[1:]:
        print(f"== {path} ==")
        probs = scan(path)
        if probs:
            for p in probs:
                print(f"  [FAIL] {p}")
            rc = 1
        else:
            print("  [PASS] ngoac {} () [] can bang, here-string dong du")
    return rc


if __name__ == "__main__":
    sys.exit(main())
