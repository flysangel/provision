"""讀取與檢查 cases/windows/ 的實測案例（specs/006-windows-system-settings/contracts/test-cases.md）。"""

import json
import re
from dataclasses import dataclass
from pathlib import Path

from tools.scripts import _NAME, Problem, ScriptError
from tools.windows_scripts import ITEMS, load_platforms, script_names, script_path

CASES = "cases/windows"
FLOWS = ("roundtrip", "script")
VIAS = ("serial", "ssh", "desktop")

_ROUNDTRIP_ONLY = ("change", "lose_record")
_OPTIONAL = ("setup", *_ROUNDTRIP_ONLY, "platforms", "via")
_FILE = re.compile(rf"({_NAME.pattern})(?:\.json|\.({_NAME.pattern})\.(setup|change)\.ps1)")


class CaseError(ScriptError):
    """案例檔有問題，內容不可使用；problems 是 list[Problem]。"""


@dataclass(frozen=True)
class Case:
    name: str
    flow: str  # roundtrip 或 script
    setup: bool = False
    change: bool = False
    lose_record: bool = False
    platforms: tuple[str, ...] | None = None  # None 表示全部系統
    via: str = "serial"  # serial、ssh 或 desktop

    def applies(self, platform: str) -> bool:
        return self.platforms is None or platform in self.platforms


def case_file(name: str) -> str:
    """腳本 openssh 的案例檔，相對於 repo。"""
    return f"{CASES}/{name}.json"


def setup_path(name: str, case_name: str) -> str:
    return f"{CASES}/{name}.{case_name}.setup.ps1"


def change_path(name: str, case_name: str) -> str:
    return f"{CASES}/{name}.{case_name}.change.ps1"


class _DuplicateKey(ValueError):
    pass


def _unique(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result = dict(pairs)
    if len(result) != len(pairs):
        raise _DuplicateKey
    return result


def _is_name(value: object) -> bool:
    return isinstance(value, str) and _NAME.fullmatch(value) is not None


class _Parser:
    """檢查一個案例檔。"""

    def __init__(self, root: Path, name: str):
        self.root = root
        self.file = case_file(name)
        self.problems: list[Problem] = []

    def bad(self, where: str, reason: str) -> None:
        self.problems.append(Problem(self.file, "cases", f"{where}：{reason}"))

    def fields(self, where: str, value: object, required: tuple[str, ...], optional: tuple[str, ...] = ()) -> bool:
        if not isinstance(value, dict):
            self.bad(where, "必須是物件")
            return False
        for key in value:
            if key not in required + optional:
                self.bad(where, f"不認得的欄位：{json.dumps(key)}")
        for key in required:
            if key not in value:
                self.bad(where, f"缺少欄位：{key}")
        return True

    def flag(self, where: str, value: dict, key: str) -> bool:
        if not isinstance(value.get(key, False), bool):
            self.bad(where, f"{key} 必須是 true 或 false")
        return value.get(key) is True

    def platforms(self, where: str, value: dict) -> tuple[str, ...] | None:
        if "platforms" not in value:
            return None
        items = value["platforms"]
        if not isinstance(items, list) or not items or not all(isinstance(i, str) for i in items):
            self.bad(where, "platforms 必須是至少一個系統識別字的陣列")
            return None
        if len(set(items)) != len(items):
            self.bad(where, "platforms 有重複的值")
        known = load_platforms(self.root)
        for item in items:
            if item not in known:
                self.bad(where, f"不認得的系統：{json.dumps(item)}")
        return tuple(items)

    def case(self, where: str, value: object) -> Case | None:
        if isinstance(value, dict) and _is_name(value.get("name")):
            where = f"案例 {value['name']}"
        if not self.fields(where, value, ("name", "flow"), _OPTIONAL):
            return None
        if "name" in value and not _is_name(value["name"]):
            self.bad(where, "name 必須符合 [a-z0-9][a-z0-9-]*")
        flow = value.get("flow")
        if "flow" in value and flow not in FLOWS:
            self.bad(where, "flow 必須是 roundtrip 或 script")
        setup = self.flag(where, value, "setup")
        change = self.flag(where, value, "change")
        lose_record = self.flag(where, value, "lose_record")
        if flow == "script":
            for key in _ROUNDTRIP_ONLY:
                if key in value:
                    self.bad(where, f"{key} 只用於 roundtrip")
            if value.get("setup", False) is False:
                self.bad(where, "script 的 setup 必須是 true")
        via = value.get("via", "serial")
        if via not in VIAS:
            self.bad(where, "via 必須是 serial、ssh 或 desktop")
        return Case(value.get("name"), flow, setup, change, lose_record, self.platforms(where, value), via)

    def document(self, content: bytes) -> list[Case]:
        if b"\r" in content:
            self.bad("內容", "換行必須是 LF")
        try:
            value = json.loads(content.decode("utf-8"), object_pairs_hook=_unique)
        except UnicodeDecodeError:
            self.bad("內容", "不是 UTF-8")
            return []
        except json.JSONDecodeError as error:
            self.bad("內容", f"不是有效的 JSON（第 {error.lineno} 行第 {error.colno} 字）")
            return []
        except _DuplicateKey:
            self.bad("內容", "同一個物件有重複的欄位")
            return []
        except (ValueError, RecursionError):
            self.bad("內容", "不是有效的 JSON")
            return []
        if not self.fields("最外層", value, ("schema", "cases")):
            return []
        # bool 是 int 的子類別，1.0 也等於 1，所以比對型別
        if "schema" in value and (type(value["schema"]) is not int or value["schema"] != 1):
            self.bad("最外層", "schema 必須是 1")
        if "cases" not in value:
            return []
        if not isinstance(value["cases"], list) or not value["cases"]:
            self.bad("最外層", "cases 必須是至少一個案例的陣列")
            return []
        found = [self.case(f"cases[{i}]", item) for i, item in enumerate(value["cases"])]
        cases = [case for case in found if case]
        names = [case.name for case in cases if _is_name(case.name)]
        for name in sorted({n for n in names if names.count(n) > 1}):
            self.bad("最外層", f"案例的 name 重複：{name}")
        return cases


def _read(root: Path, name: str) -> tuple[list[Case], list[Problem]]:
    """有問題時，案例的內容不可使用。"""
    file = root / case_file(name)
    if not file.is_file():
        return [], []
    parser = _Parser(root, name)
    cases = parser.document(file.read_bytes())
    for case in cases:
        if not _is_name(case.name):
            continue
        for needed, path, label in (
            (case.setup, setup_path(name, case.name), "前置腳本"),
            (case.change, change_path(name, case.name), "改變腳本"),
        ):
            if needed and not (root / path).is_file():
                parser.bad(f"案例 {case.name}", f"缺少{label} {path}")
    return cases, parser.problems


def load(root: Path, name: str) -> tuple[Case, ...]:
    """腳本的案例，依檔案內的順序；沒有案例檔時為空，內容無效時以 CaseError 停止。"""
    cases, problems = _read(root, name)
    if problems:
        raise CaseError(problems)
    return tuple(cases)


def _usage_reason(root: Path, name: str, case_name: str, kind: str) -> str | None:
    """前置或改變腳本沒有案例使用的原因；案例檔無效時不判斷。"""
    if not (root / case_file(name)).is_file():
        return "沒有對應的案例檔"
    cases, problems = _read(root, name)
    if problems or any(case.name == case_name and getattr(case, kind) for case in cases):
        return None
    return f"沒有案例使用這個{'前置' if kind == 'setup' else '改變'}腳本"


def check(root: Path) -> list[Problem]:
    """檢查 cases/windows/ 的全部檔案，以及每支腳本的案例是否齊全。"""
    found: list[Problem] = []
    directory = root / CASES
    scripts = script_names(root)
    for item in sorted(f for f in directory.rglob("*") if not f.is_dir()):
        relative = item.relative_to(directory).as_posix()
        file = f"{CASES}/{relative}"
        match = _FILE.fullmatch(relative)
        if not match or not item.is_file():
            found.append(Problem(file, "cases", "不認得的檔案"))
            continue
        name, case_name, kind = match.groups()
        if kind:
            reason = _usage_reason(root, name, case_name, kind)
            if reason:
                found.append(Problem(file, "cases", reason))
            continue
        found += _read(root, name)[1]
        if name not in scripts:
            found.append(Problem(file, "cases", f"沒有對應的腳本 {script_path(name)}"))

    platforms: dict[str, dict] | None = None
    for name in scripts:
        file = case_file(name)
        if not (root / file).is_file():
            found.append(Problem(file, "cases", f"缺少 {script_path(name)} 的案例檔"))
            continue
        cases, problems = _read(root, name)
        if problems or name not in ITEMS:
            continue
        if platforms is None:
            platforms = load_platforms(root)
        found += [
            Problem(file, "cases", f"{platform} 沒有 roundtrip 案例")
            for platform in platforms
            if not any(case.flow == "roundtrip" and case.applies(platform) for case in cases)
        ]
    return found
