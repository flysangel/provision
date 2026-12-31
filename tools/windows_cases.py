"""讀取與檢查 cases/windows/ 的實測案例。

格式見 specs/006-windows-system-settings/contracts/test-cases.md；steps 流程與 environment 見
specs/007-windows-accounts-rdp/contracts/test-cases.md。
"""

import json
import re
from dataclasses import dataclass, field
from pathlib import Path

from tools.scripts import _NAME, Problem, ScriptError
from tools.windows_scripts import ITEM_PLATFORMS, ITEMS, load_platforms, script_names, script_path

CASES = "cases/windows"
FLOWS = ("roundtrip", "script", "steps")
VIAS = ("serial", "ssh", "desktop")

# steps 的動作；connect 與 ssh 可有 expect，第一個是 connect 的預設值
ACTIONS = ("run", "reboot", "connect", "disconnect", "ssh")
TOGETHER, NOT_TOGETHER, ONE_SESSION = CONNECT_EXPECTS = ("together", "not-together", "one-session")
REMINDER, NO_REMINDER = SSH_EXPECTS = ("reminder", "no-reminder")
MAX_LOGINS = 3

_ROUNDTRIP_ONLY = ("change", "lose_record")
_NOT_IN_STEPS = ("setup", *_ROUNDTRIP_ONLY, "via")
_OPTIONAL = ("setup", *_ROUNDTRIP_ONLY, "platforms", "via", "steps", "environment")
# 前置與改變腳本使用的名稱
_KINDS = ("setup", "change")
_FILE = re.compile(rf"({_NAME.pattern})(?:\.json|\.({_NAME.pattern})\.({_NAME.pattern})\.ps1)")
_USER = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,19}")
_VARIABLE = re.compile(r"PROVISION_[A-Z0-9_]+")


class CaseError(ScriptError):
    """案例檔有問題，內容不可使用；problems 是 list[Problem]。"""


@dataclass(frozen=True)
class Login:
    user: str
    default_password: bool = False  # 使用公開預設值；否則是這台 VM 的測試密碼


@dataclass(frozen=True)
class Step:
    action: str  # ACTIONS 之一
    name: str = ""  # run 的名稱
    logins: tuple[Login, ...] = ()  # connect 的帳號；ssh 時是一個
    expect: str = ""  # connect 與 ssh 預期的結果


@dataclass(frozen=True)
class Case:
    name: str
    flow: str  # FLOWS 之一
    setup: bool = False
    change: bool = False
    lose_record: bool = False
    platforms: tuple[str, ...] | None = None  # None 表示全部系統
    via: str = "serial"  # serial、ssh 或 desktop
    steps: tuple[Step, ...] = ()
    environment: dict[str, str] = field(default_factory=dict)

    def applies(self, platform: str) -> bool:
        return self.platforms is None or platform in self.platforms


def case_file(name: str) -> str:
    """腳本 openssh 的案例檔，相對於 repo。"""
    return f"{CASES}/{name}.json"


def setup_path(name: str, case_name: str) -> str:
    return f"{CASES}/{name}.{case_name}.setup.ps1"


def change_path(name: str, case_name: str) -> str:
    return f"{CASES}/{name}.{case_name}.change.ps1"


def run_path(name: str, case_name: str, step_name: str) -> str:
    """steps 流程中 run 執行的腳本。"""
    return f"{CASES}/{name}.{case_name}.{step_name}.ps1"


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

    def environment(self, where: str, value: dict) -> dict[str, str]:
        items = value.get("environment", {})
        if not isinstance(items, dict) or not all(isinstance(text, str) for text in items.values()):
            self.bad(where, "environment 必須是名稱對應到字串的物件")
            return {}
        for name in items:
            if not _VARIABLE.fullmatch(name):
                self.bad(where, f"environment 的名稱必須是 PROVISION_ 開頭的大寫名稱：{json.dumps(name)}")
            elif name.endswith("_PASSWORD") or name.startswith("PROVISION_TEST_"):
                self.bad(where, f"environment 不可設定 {name}")
        return items

    def login(self, where: str, value: object) -> Login | None:
        """帳號，或帳號與 "password": "default"；訊息 MUST NOT 含密碼欄位的值。"""
        user, default = value, False
        if isinstance(value, dict):
            if not self.fields(where, value, ("user", "password")) or value.keys() != {"user", "password"}:
                return None
            user, default = value["user"], True
            if value["password"] != "default":
                self.bad(where, "password 只能是 default；案例檔不得含有密碼")
                return None
        if not isinstance(user, str) or not _USER.fullmatch(user):
            self.bad(where, "帳號的名稱不正確")
            return None
        return Login(user, default)

    def expect(self, where: str, value: dict, allowed: tuple[str, ...], default: str = "") -> str:
        expect = value.get("expect", default)
        if expect not in allowed:
            self.bad(where, f"expect 必須是 {'、'.join(allowed)}")
            return ""
        return expect

    def connect(self, where: str, value: dict) -> Step:
        items = value["connect"]
        expect = self.expect(where, value, CONNECT_EXPECTS, TOGETHER)
        if not isinstance(items, list) or not 1 <= len(items) <= MAX_LOGINS:
            self.bad(where, f"connect 必須是 1 到 {MAX_LOGINS} 個帳號的陣列")
            return Step("connect", expect=expect)
        logins = [self.login(where, item) for item in items]
        found = tuple(login for login in logins if login)
        users = {login.user.lower() for login in found}
        if len(found) == len(items):
            if expect == ONE_SESSION and (len(found) != 2 or len(users) != 1):
                self.bad(where, f"{ONE_SESSION} 必須把同一個帳號列兩次")
            if expect == NOT_TOGETHER and (len(found) < 2 or len(users) != len(found)):
                self.bad(where, f"{NOT_TOGETHER} 需要至少兩個不同的帳號")
        return Step("connect", logins=found, expect=expect)

    def step(self, where: str, value: object) -> Step | None:
        if not isinstance(value, dict):
            self.bad(where, "必須是物件")
            return None
        actions = [action for action in ACTIONS if action in value]
        if len(actions) != 1:
            self.bad(where, f"必須恰有一個動作：{'、'.join(ACTIONS)}")
            return None
        action = actions[0]
        self.fields(where, value, (action,), ("expect",) if action in ("connect", "ssh") else ())
        if action == "connect":
            return self.connect(where, value)
        if action == "ssh":
            login = self.login(where, value["ssh"]) if isinstance(value["ssh"], str) else None
            if login is None:
                self.bad(where, "ssh 必須是一個帳號")
            return Step("ssh", logins=(login,) if login else (), expect=self.expect(where, value, SSH_EXPECTS))
        if action == "run":
            if not _is_name(value["run"]) or value["run"] in _KINDS:
                self.bad(where, "run 必須符合 [a-z0-9][a-z0-9-]*，且不可是 setup 或 change")
                return None
            return Step("run", value["run"])
        if value[action] is not True:
            self.bad(where, f"{action} 必須是 true")
        return Step(action)

    def steps(self, where: str, value: dict) -> tuple[Step, ...]:
        if value.get("flow") != "steps":
            if "steps" in value:
                self.bad(where, "steps 只用於 steps 流程")
            return ()
        for key in _NOT_IN_STEPS:
            if key in value:
                self.bad(where, f"steps 流程不可使用 {key}")
        items = value.get("steps")
        if not isinstance(items, list) or not items:
            self.bad(where, "steps 必須是至少一步的陣列")
            return ()
        found = [self.step(f"{where}：第 {number} 步", item) for number, item in enumerate(items, 1)]
        return tuple(step for step in found if step)

    def case(self, where: str, value: object) -> Case | None:
        if isinstance(value, dict) and _is_name(value.get("name")):
            where = f"案例 {value['name']}"
        if not self.fields(where, value, ("name", "flow"), _OPTIONAL):
            return None
        if "name" in value and not _is_name(value["name"]):
            self.bad(where, "name 必須符合 [a-z0-9][a-z0-9-]*")
        flow = value.get("flow")
        if "flow" in value and flow not in FLOWS:
            self.bad(where, "flow 必須是 roundtrip、script 或 steps")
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
        steps = self.steps(where, value)
        environment = self.environment(where, value)
        platforms = self.platforms(where, value)
        return Case(value.get("name"), flow, setup, change, lose_record, platforms, via, steps, environment)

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
        runs = dict.fromkeys(step.name for step in case.steps if step.action == "run")
        for needed, path, label in (
            (case.setup, setup_path(name, case.name), "前置腳本"),
            (case.change, change_path(name, case.name), "改變腳本"),
            *((True, run_path(name, case.name, run), "步驟的腳本") for run in runs),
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


def _uses(case: Case, kind: str) -> bool:
    if kind in _KINDS:
        return getattr(case, kind)
    return any(step.action == "run" and step.name == kind for step in case.steps)


def _usage_reason(root: Path, name: str, case_name: str, kind: str) -> str | None:
    """前置、改變或步驟的腳本沒有案例使用的原因；案例檔無效時不判斷。"""
    if not (root / case_file(name)).is_file():
        return "沒有對應的案例檔"
    cases, problems = _read(root, name)
    if problems or any(case.name == case_name and _uses(case, kind) for case in cases):
        return None
    label = {"setup": "前置", "change": "改變"}.get(kind, "步驟的")
    return f"沒有案例使用這個{label}腳本"


def _coverage(name: str, cases: list[Case], platforms: list[str]) -> list[str]:
    """適用的系統要有 roundtrip，不適用的系統要有驗證拒絕的 script。"""
    supported = ITEM_PLATFORMS.get(name, tuple(platforms))
    needed = {platform: "roundtrip" if platform in supported else "script" for platform in platforms}
    return [
        f"{platform} 沒有 {flow} 案例"
        for platform, flow in needed.items()
        if not any(case.flow == flow and case.applies(platform) for case in cases)
    ]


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
        found += [Problem(file, "cases", reason) for reason in _coverage(name, cases, list(platforms))]
    return found
