#!/usr/bin/env python3
"""Three-way file ownership audit for CarWithin -> DerPlay synchronization.

Compares an immutable upstream baseline, a candidate upstream snapshot, and the
active DerPlay source tree. It reports overlap; it never edits or merges source.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import tempfile
import zipfile
from pathlib import Path

DEFAULT_EXCLUDES = {
    ".git", "Upstream", "Architecture", "AI-Handoff", "Update",
    "Test-Logs", "build", "DerivedData", ".agents", "architecture",
    ".build", ".build-cache", ".swiftpm", "__pycache__", "xcuserdata",
}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def unpack_snapshot(archive: Path, destination: Path) -> Path:
    with zipfile.ZipFile(archive) as zf:
        bad = zf.testzip()
        if bad:
            raise RuntimeError(f"Corrupt archive member: {bad}")
        zf.extractall(destination)
    # Most supplied snapshots are root-relative. Support a single wrapper dir too.
    children = [p for p in destination.iterdir() if p.name != "__MACOSX"]
    if len(children) == 1 and children[0].is_dir():
        return children[0]
    return destination


def file_map(root: Path, excludes: set[str]) -> dict[str, Path]:
    result: dict[str, Path] = {}
    for directory, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in excludes]
        for name in files:
            if name in excludes:
                continue
            path = Path(directory) / name
            if path.is_file():
                result[path.relative_to(root).as_posix()] = path
    return result


def classify(base: dict[str, Path], upstream: dict[str, Path], active: dict[str, Path]):
    categories: dict[str, list[str]] = {
        "unchanged": [], "upstream_only_modified": [], "derplay_only_modified": [],
        "overlap_requires_review": [], "converged": [], "derplay_added": [],
        "upstream_added": [], "both_added": [], "derplay_deleted": [],
        "upstream_deleted": [], "both_deleted": [],
    }
    all_paths = sorted(set(base) | set(upstream) | set(active))
    digest = lambda mapping, path: sha256(mapping[path]) if path in mapping else None
    for path in all_paths:
        b, u, d = digest(base, path), digest(upstream, path), digest(active, path)
        if b == u == d:
            categories["unchanged"].append(path)
        elif b is not None and u is not None and d is not None:
            if d == b and u != b:
                categories["upstream_only_modified"].append(path)
            elif u == b and d != b:
                categories["derplay_only_modified"].append(path)
            elif d == u:
                categories["converged"].append(path)
            else:
                categories["overlap_requires_review"].append(path)
        elif b is None and u is not None and d is None:
            categories["upstream_added"].append(path)
        elif b is None and u is None and d is not None:
            categories["derplay_added"].append(path)
        elif b is None and u is not None and d is not None:
            (categories["converged"] if u == d else categories["both_added"]).append(path)
        elif b is not None and u is None and d is not None:
            (categories["upstream_deleted"] if d == b else categories["overlap_requires_review"]).append(path)
        elif b is not None and u is not None and d is None:
            (categories["derplay_deleted"] if u == b else categories["overlap_requires_review"]).append(path)
        elif b is not None and u is None and d is None:
            categories["both_deleted"].append(path)
    return categories


def render_report(categories: dict[str, list[str]], baseline: str, upstream: str) -> str:
    labels = [
        ("upstream_only_modified", "仅上游修改"),
        ("derplay_only_modified", "仅 DerPlay 修改"),
        ("overlap_requires_review", "双方修改，需要审查"),
        ("converged", "双方修改后内容一致"),
        ("derplay_added", "DerPlay 新增文件"),
        ("upstream_added", "上游新增文件"),
        ("both_added", "双方新增同路径文件"),
        ("derplay_deleted", "DerPlay 删除、上游未修改"),
        ("upstream_deleted", "上游删除、DerPlay 未修改"),
        ("both_deleted", "双方删除"),
        ("unchanged", "未变化"),
    ]
    lines = [
        "# CarWithin / DerPlay 三方源码边界审计",
        "",
        f"- 上游共同基线：`{baseline}`",
        f"- 待评估上游：`{upstream}`",
        "- 比较对象：共同基线、上游候选快照、当前 DerPlay 工作树。",
        "- 本报告只分类文件所有权和变化，不自动合并或覆盖任何源码。",
        "- 同时运行 Tools/upstream_provenance.py 识别迁移路径、方法候选及逐项融合状态；本文件级分类不能单独作为升级依据。",
        "",
        "## 汇总",
        "",
        "| 分类 | 文件数 |",
        "|---|---:|",
    ]
    for key, label in labels:
        lines.append(f"| {label} | {len(categories[key])} |")
    lines += ["", "## 需要人工审查的重叠文件", ""]
    overlap = categories["overlap_requires_review"]
    lines += [f"- `{p}`" for p in overlap] if overlap else ["无。"]
    for key, label in labels:
        if key in {"overlap_requires_review", "unchanged"}:
            continue
        lines += ["", f"## {label}", ""]
        items = categories[key]
        lines += [f"- `{p}`" for p in items] if items else ["无。"]
    lines += [
        "", "## 同步规则", "",
        "1. `upstream_only_modified` / `upstream_added` 可作为上游同步候选，但仍需测试。",
        "2. `derplay_only_modified` / `derplay_added` 归 DerPlay 所有，不得被上游覆盖。",
        "3. `overlap_requires_review` 必须逐文件拆分职责或建立显式补丁；禁止整文件选边。",
        "4. `converged` 可记录为已收敛，不代表周边调用关系已经解耦。",
        "5. `App/Info.plist`、Xcode 工程和权限配置需要单独做宿主应用合并审查。",
        "",
    ]
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline-zip", type=Path, required=True)
    parser.add_argument("--upstream-zip", type=Path, required=True)
    parser.add_argument("--active-root", type=Path, required=True)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--json", dest="json_path", type=Path)
    parser.add_argument("--strict-overlap", action="store_true", help="return 2 when unresolved overlaps exist")
    args = parser.parse_args()
    for path in (args.baseline_zip, args.upstream_zip):
        if not path.is_file():
            parser.error(f"snapshot not found: {path}")
    if not args.active_root.is_dir():
        parser.error(f"active source root not found: {args.active_root}")
    excludes = set(DEFAULT_EXCLUDES)
    with tempfile.TemporaryDirectory(prefix="derplay-upstream-audit-") as tmp:
        temp = Path(tmp)
        base_root = unpack_snapshot(args.baseline_zip, temp / "base")
        upstream_root = unpack_snapshot(args.upstream_zip, temp / "upstream")
        base = file_map(base_root, excludes)
        upstream = file_map(upstream_root, excludes)
        active = file_map(args.active_root.resolve(), excludes)
        categories = classify(base, upstream, active)
    baseline_id = args.baseline_zip.stem
    upstream_id = args.upstream_zip.stem
    report = render_report(categories, baseline_id, upstream_id)
    payload = {"baseline": baseline_id, "upstream": upstream_id,
               "counts": {k: len(v) for k, v in categories.items()}, "paths": categories}
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(report, encoding="utf-8")
    if args.json_path:
        args.json_path.parent.mkdir(parents=True, exist_ok=True)
        args.json_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(report)
    return 2 if args.strict_overlap and categories["overlap_requires_review"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
