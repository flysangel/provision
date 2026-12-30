"""產生 linux/<發行版>/index.tsv 與 docs/scripts.md（data-model.md「腳本索引」）。"""

import argparse
import json
import sys
from pathlib import Path

from tools import windows_scripts
from tools.scripts import DISTROS, ROOT, Problem, Script, ScriptError, load

DOCUMENT = "docs/scripts.md"


def _tsv(scripts: list[Script]) -> str:
    rows = [("path", "summary", "environments", "image_build")]
    rows += [(s.path, s.summary, ",".join(s.environments), "yes" if s.image_build else "no") for s in scripts]
    return "".join("\t".join(row) + "\n" for row in rows)


def _cell(text: str) -> str:
    return text.replace("|", "\\|")


def _section(distro: str, scripts: list[Script]) -> str:
    if not scripts:
        return f"## {distro}\n\n沒有腳本。\n"
    lines = [f"## {distro}", "", "| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |", "|---|---|---|---|"]
    for s in scripts:
        image_build = "是" if s.image_build else "否"
        lines.append(f"| `{s.path}` | {_cell(s.summary)} | {', '.join(s.environments)} | {image_build} |")
    return "\n".join(lines) + "\n"


def _menu_platforms(root: Path) -> dict[str, list[str]]:
    """設定項目依套用順序對應到支援的系統；無法讀取時丟 ScriptError。"""
    try:
        entries = json.loads((root / windows_scripts.MENU).read_text(encoding="utf-8-sig"))
        items = {entry["name"]: entry["platforms"] for entry in entries}
        if not all(isinstance(value, list) and all(isinstance(p, str) for p in value) for value in items.values()):
            raise TypeError
    except (OSError, ValueError, KeyError, TypeError):
        raise ScriptError([Problem(windows_scripts.MENU, "windows-items", "無法讀取，或內容格式不符")]) from None
    return items


def _windows_section(root: Path) -> str | None:
    """沒有 Windows 腳本時為 None；資料有問題時丟 ScriptError。

    檔頭的 reboot 是給實測使用的，不代表使用者需要重開機，所以不列出。
    """
    if not windows_scripts.script_names(root):
        return None
    scripts = windows_scripts.load(root)
    platforms = _menu_platforms(root)
    items = scripts.keys() - set(windows_scripts.ENTRIES)
    if set(platforms) != items:
        names = "、".join(sorted(set(platforms) ^ items))
        raise ScriptError([Problem(windows_scripts.MENU, "windows-items", f"項目與 windows/ 的腳本不一致：{names}")])
    try:
        every = list(windows_scripts.load_platforms(root))
    except (OSError, ValueError, KeyError, TypeError):
        raise ScriptError(
            [Problem(windows_scripts.PLATFORMS, "platforms", "無法讀取，或內容不是有效的 JSON 與 platforms 物件")]
        ) from None
    platforms |= {name: every for name in windows_scripts.ENTRIES if name in scripts}
    lines = ["## windows", "", "| 腳本 | 說明 | 支援的系統 |", "|---|---|---|"]
    for name, supported in platforms.items():
        script = scripts[name]
        lines.append(f"| `{script.path}` | {_cell(script.summary)} | {', '.join(supported)} |")
    return "\n".join(lines) + "\n"


def render(scripts: dict[str, Script], root: Path | None = None) -> dict[str, str]:
    """相對於 repo 的路徑對應到應有的內容。

    scripts 是 Linux 的腳本；指定 root 時，清單另外包含該 repo 的 Windows 腳本，其資料有問題時丟 ScriptError。
    """
    groups = {d: [scripts[p] for p in sorted(scripts) if scripts[p].distro == d] for d in DISTROS}
    files = {f"linux/{d}/index.tsv": _tsv(group) for d, group in groups.items()}
    header = "# 腳本清單\n\n本檔由 `uv run python -m tools index` 產生，請勿手動修改。\n"
    sections = [_section(d, group) for d, group in groups.items()]
    windows = None if root is None else _windows_section(root)
    if windows is not None:
        sections.append(windows)
    files[DOCUMENT] = "\n".join([header, *sections])
    return files


def stale(root: Path, scripts: dict[str, Script]) -> list[str]:
    """不存在或內容不是最新的檔案，路徑相對於 repo。

    Windows 的資料有問題時算不出正確的清單，不比對 DOCUMENT；問題本身由離線檢查回報。
    """
    try:
        files = render(scripts, root)
    except (ScriptError, OSError):
        files = render(scripts)
        del files[DOCUMENT]
    return [
        path
        for path, content in files.items()
        if not (root / path).is_file() or (root / path).read_bytes() != content.encode()
    ]


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    try:
        scripts = load(root)
        files = render(scripts, root)
    except ScriptError as error:
        print(error, file=sys.stderr)
        return 1
    changed = stale(root, scripts)
    for path in changed:
        file = root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(files[path].encode())
        print(f"已更新：{path}")
    if not changed:
        print("全部都是最新的")
    return 0
