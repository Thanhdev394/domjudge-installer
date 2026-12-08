#!/usr/bin/env python3
"""Kiem tra YAML cua GitHub Actions ma khong can network.

Kiem tra:
  1. YAML parse duoc (PyYAML).
  2. Co du 'name', 'on', 'jobs'.
  3. Moi job co 'runs-on'.
  4. Moi step co 'uses' hoac 'run' (khong co step rong).
  5. Neu co nhieu job: job dung 'needs' phai tro toi job da khai bao.
  6. Trigger gom 'workflow_dispatch' hoac 'push'/'pull_request'.
  7. Khong dung key YAML bi trung (PyYAML im lang ghi de -> ta tu kiem tra).

Chay: python3 tools/check-yaml.py [duong/dan ...]
"""
import glob
import re
import sys

import yaml


class UniqueKeyLoader(yaml.SafeLoader):
    """SafeLoader nhung bao loi khi mot mapping co key trung."""


def _construct_mapping(loader, node, deep=False):
    mapping = {}
    for key_node, value_node in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in mapping:
            raise yaml.constructor.ConstructorError(
                "while constructing a mapping",
                node.start_mark,
                f"tim thay key trung: {key!r}",
                key_node.start_mark,
            )
        mapping[key] = loader.construct_object(value_node, deep=deep)
    return mapping


UniqueKeyLoader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping
)


def check(path: str) -> int:
    problems = []
    print(f"== {path} ==")
    raw = open(path, encoding="utf-8").read()

    try:
        doc = yaml.load(raw, Loader=UniqueKeyLoader)
    except yaml.YAMLError as exc:
        print(f"  [FAIL] YAML khong parse duoc: {exc}")
        return 1

    if not isinstance(doc, dict):
        print("  [FAIL] root khong phai mapping")
        return 1

    # 'on' trong YAML 1.1 bi hieu la True -> chuan hoa lai
    trigger = doc.get("on", doc.get(True))
    if trigger is None:
        problems.append("thieu khoa 'on' (trigger)")
    else:
        keys = trigger if isinstance(trigger, dict) else {}
        if "workflow_dispatch" not in keys:
            problems.append("thieu trigger 'workflow_dispatch'")

    if "name" not in doc:
        problems.append("thieu 'name'")
    if "jobs" not in doc:
        problems.append("thieu 'jobs'")
        print("  [FAIL] " + "; ".join(problems))
        return 1

    jobs = doc["jobs"] or {}
    if not isinstance(jobs, dict) or not jobs:
        problems.append("'jobs' rong")

    for job_id, job in (jobs or {}).items():
        if not isinstance(job, dict):
            problems.append(f"job {job_id!r} khong phai mapping")
            continue
        if "runs-on" not in job:
            problems.append(f"job {job_id!r} thieu 'runs-on'")

        needs = job.get("needs")
        if needs:
            needs_list = needs if isinstance(needs, list) else [needs]
            for n in needs_list:
                if n not in jobs:
                    problems.append(f"job {job_id!r} needs {n!r} khong ton tai")

        steps = job.get("steps") or []
        if not isinstance(steps, list):
            problems.append(f"job {job_id!r}: 'steps' khong phai list")
            continue
        for i, step in enumerate(steps):
            if not isinstance(step, dict):
                problems.append(f"job {job_id!r} step {i} khong phai mapping")
                continue
            has_uses = "uses" in step
            has_run = "run" in step
            if not has_uses and not has_run:
                problems.append(
                    f"job {job_id!r} step {i} ({step.get('name', '?')!r}) "
                    "khong co 'uses' lan 'run'"
                )
            if has_uses and has_run:
                problems.append(
                    f"job {job_id!r} step {i} ({step.get('name', '?')!r}) "
                    "co CA 'uses' va 'run'"
                )
            # run: | phai la string
            if has_run and not isinstance(step["run"], str):
                problems.append(
                    f"job {job_id!r} step {i}: 'run' khong phai string"
                )

    # Phat hien heredoc python3 - <<'PY' bi thut le (loi rat hay gap)
    for m in re.finditer(r"<<'(\w+)'", raw):
        marker = m.group(1)
        after = raw[m.end():]
        lines = after.split("\n")[1:]
        found = False
        for line in lines:
            if line.strip() == marker:
                found = True
                break
        if not found:
            problems.append(f"heredoc <<'{marker}' khong co dong ket thuc")

    # Unicode khong an toan trong key YAML
    if "\t" in raw:
        problems.append("file chua ky tu TAB (YAML khong cho phep tab de thut le)")

    if problems:
        print(f"  [FAIL] {len(problems)} van de")
        for p in problems:
            print(f"    - {p}")
        return 1

    print(f"  [PASS] YAML hop le, {len(jobs)} job")
    for job_id, job in jobs.items():
        n_steps = len(job.get("steps") or [])
        print(f"         job {job_id!r}: runs-on={job.get('runs-on')}, {n_steps} step")
    return 0


def main() -> int:
    paths = sys.argv[1:] or sorted(glob.glob(".github/workflows/*.yml"))
    if not paths:
        print("[FAIL] khong tim thay workflow nao")
        return 1
    rc = 0
    for path in paths:
        rc |= check(path)
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
