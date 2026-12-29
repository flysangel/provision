"""產生 linux/<發行版>/index.tsv 與 docs/scripts.md（data-model.md「腳本索引」）。"""

import argparse
import sys
from pathlib import Path

from tools.scripts import DISTROS, ROOT, Script, ScriptError, load

DOCUMENT = "docs/scripts.md"


def _tsv(scripts: list[Script]) -> str:
    rows = [("path", "summary", "environments", "image_build")]
    rows += [(s.path, s.summary, ",".join(s.environments), "yes" if s.image_build else "no") for s in scripts]
    return "".join("\t".join(row) + "\n" for row in rows)


def _section(distro: str, scripts: list[Script]) -> str:
    if not scripts:
        return f"## {distro}\n\n沒有腳本。\n"
    lines = [f"## {distro}", "", "| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |", "|---|---|---|---|"]
    for s in scripts:
        summary = s.summary.replace("|", "\\|")
        image_build = "是" if s.image_build else "否"
        lines.append(f"| `{s.path}` | {summary} | {', '.join(s.environments)} | {image_build} |")
    return "\n".join(lines) + "\n"


def render(scripts: dict[str, Script]) -> dict[str, str]:
    """相對於 repo 的路徑對應到應有的內容。"""
    groups = {d: [scripts[p] for p in sorted(scripts) if scripts[p].distro == d] for d in DISTROS}
    files = {f"linux/{d}/index.tsv": _tsv(group) for d, group in groups.items()}
    header = "# 腳本清單\n\n本檔由 `uv run python -m tools index` 產生，請勿手動修改。\n"
    files[DOCUMENT] = "\n".join([header] + [_section(d, group) for d, group in groups.items()])
    return files


def stale(root: Path, scripts: dict[str, Script]) -> list[str]:
    """不存在或內容不是最新的檔案，路徑相對於 repo。"""
    return [
        path
        for path, content in render(scripts).items()
        if not (root / path).is_file() or (root / path).read_bytes() != content.encode()
    ]


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    try:
        scripts = load(root)
    except ScriptError as error:
        print(error, file=sys.stderr)
        return 1
    files = render(scripts)
    changed = stale(root, scripts)
    for path in changed:
        file = root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(files[path].encode())
        print(f"已更新：{path}")
    if not changed:
        print("全部都是最新的")
    return 0
