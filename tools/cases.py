"""讀取與檢查 cases/linux/ 的實測案例（contracts/test-cases.md）。"""

import json
import re
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path

from tools.scripts import DISTROS, ENVIRONMENTS, Problem, Script, ScriptError, supported_platforms

CASES = "cases/linux"
SETUP_SUFFIX = ".setup.sh"

_NAME = re.compile(r"[a-z0-9][a-z0-9-]*")
_IDENTIFIER = re.compile(r"[a-z0-9.-]+")
_USER = re.compile(r"[a-z_][a-z0-9_-]*")
_VARIABLE = re.compile(r"PROVISION_[A-Za-z0-9_]+")
_CONTROL = re.compile(r"[\x00-\x1f\x7f]")
_KEY = re.compile(r"[A-Za-z0-9_+]+")  # xdotool 的按鍵名稱
# 公開的預設密碼；它的提醒視窗會搶走焦點，所以不能與 input 併用
_DEFAULT_PASSWORD = "bigred"
_FILE = re.compile(rf"((?:{'|'.join(DISTROS)})/[^/.]+)(\.json|\.setup\.sh)")
# run.sh 自己使用的變數；案例改動它們會影響入口，而不是受測腳本
_RESERVED = {
    "PROVISION_OS_RELEASE",
    "PROVISION_RAW_URL",
    "PROVISION_RELEASE_URL",
    "PROVISION_RUN_DIR",
    "PROVISION_VERSION",
}


class Generated(Enum):
    """env 中不是字面值的標記。"""

    RANDOM = "random"


# {"random": true}：由 judge.py 為每個案例產生一次，整個案例內相同；以 `is RANDOM` 判斷
RANDOM = Generated.RANDOM


@dataclass(frozen=True)
class Login:
    """password 與 password_literal 最多一個有值；都是 None 時不使用密碼登入。"""

    name: str
    user: str
    via: str  # console、ssh 或 rdp
    commands: tuple[str, ...] = ()
    password: str | None = None  # Case.env 的變數名稱，不是密碼
    password_literal: str | None = field(default=None, repr=False)  # 公開的測試值
    keys: tuple[str, ...] = ()  # 案例檔的 input；只用於 rdp


@dataclass(frozen=True)
class Case:
    name: str
    environments: tuple[str, ...]
    platforms: tuple[str, ...] = ()  # 空的表示全部系統版本
    setup: bool = False
    env: dict[str, str | Generated] = field(default_factory=dict, repr=False)
    expect: str = "success"  # success 或 failure
    reboot: bool = False
    logins: tuple[Login, ...] = ()
    compare_image: tuple[str, ...] = ()  # 空的表示不比較
    nesting: bool = False  # 系統容器是否允許巢狀容器


class _DuplicateKey(ValueError):
    pass


def _unique(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result = dict(pairs)
    if len(result) != len(pairs):
        raise _DuplicateKey
    return result


def _matches(pattern: re.Pattern[str], value: object) -> bool:
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _is_text(value: object) -> bool:
    """能放進環境變數或命令列的字串。"""
    if not isinstance(value, str) or "\0" in value:
        return False
    try:
        value.encode()
    except UnicodeEncodeError:
        return False
    return True


def _is_line(value: object) -> bool:
    """能在終端機輸入的一行。"""
    return _is_text(value) and value != "" and not _CONTROL.search(value)


class _Parser:
    """檢查一個案例檔；原因 MUST NOT 含 env 或 password 的值。"""

    def __init__(self, file: str, distro: str):
        self.file = file
        self.distro = distro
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

    def names(self, where: str, value: dict, key: str) -> tuple[str, ...]:
        """environments 與 platforms：至少一個、不重複的字串。"""
        if key not in value:
            return ()
        items = value[key]
        if not isinstance(items, list) or not items or not all(_matches(_IDENTIFIER, i) for i in items):
            self.bad(where, f"{key} 必須是至少一個識別字的陣列")
            return ()
        if len(set(items)) != len(items):
            self.bad(where, f"{key} 有重複的值")
        return tuple(items)

    def flag(self, where: str, value: dict, key: str) -> bool:
        if not isinstance(value.get(key, False), bool):
            self.bad(where, f"{key} 必須是 true 或 false")
        return value.get(key) is True

    def env(self, where: str, value: object) -> dict[str, str | Generated]:
        if not isinstance(value, dict):
            self.bad(where, "env 必須是物件")
            return {}
        result: dict[str, str | Generated] = {}
        for name, content in value.items():
            if not _matches(_VARIABLE, name):
                self.bad(where, f"env 的名稱必須以 PROVISION_ 開頭，且只含英數字與底線：{json.dumps(name)}")
            elif name in _RESERVED or name.startswith("PROVISION_TEST_"):
                self.bad(where, f"env 不能使用入口或實測工具的變數：{name}")
            if isinstance(content, dict) and set(content) == {"random"} and content["random"] is True:
                result[name] = RANDOM
            elif _is_text(content):
                result[name] = content
            else:
                self.bad(where, f'env 的值必須是字串或 {{"random": true}}：{json.dumps(name)}')
        return result

    def login(self, where: str, value: object, env: dict[str, str | Generated]) -> Login | None:
        if not self.fields(where, value, ("name", "user", "via", "commands"), ("password", "input")):
            return None
        if "name" in value and not _matches(_NAME, value["name"]):
            self.bad(where, "name 必須符合 [a-z0-9][a-z0-9-]*")
        if "user" in value and not _matches(_USER, value["user"]):
            self.bad(where, "user 必須符合 [a-z_][a-z0-9_-]*")
        if "via" in value and value["via"] not in ("console", "ssh", "rdp"):
            self.bad(where, "via 必須是 console、ssh 或 rdp")
        commands = value.get("commands", [])
        if not isinstance(commands, list) or not all(map(_is_line, commands)):
            self.bad(where, "commands 必須是字串陣列，每個是不含控制字元的一行")
            commands = []
        keys: list[str] = []
        if "input" in value:
            keys = value["input"]
            if value.get("via") != "rdp":
                self.bad(where, "input 只能用於 rdp")
            if not isinstance(keys, list) or not keys or not all(_matches(_KEY, key) for key in keys):
                self.bad(where, "input 必須是至少一個按鍵名稱的陣列，每個符合 [A-Za-z0-9_+]+")
                keys = []
        password = literal = None
        if value.get("via") == "rdp" and "password" not in value:
            self.bad(where, "rdp 必須有 password")
        if "password" in value:
            content = value["password"]
            if value.get("via") == "ssh":
                self.bad(where, "password 只能用於 console 或 rdp")
            typed: object = RANDOM
            if isinstance(content, dict) and set(content) == {"literal"}:
                typed = literal = content["literal"]
            elif isinstance(content, str) and content in env:
                password = content
                typed = env[content]
            else:
                # 不印出內容，可能是誤填的密碼
                self.bad(where, 'password 必須是同一個案例的 env 變數名稱，或 {"literal": "..."}')
            if typed is not RANDOM and not _is_line(typed):
                self.bad(where, "password 的值必須是不含控制字元的一行，且不得為空")
            if "input" in value and typed == _DEFAULT_PASSWORD:
                self.bad(where, "有 input 時不得使用預設密碼")
        return Login(
            value.get("name"), value.get("user"), value.get("via"), tuple(commands), password, literal, tuple(keys)
        )

    def logins(self, where: str, value: object, env: dict[str, str | Generated]) -> tuple[Login, ...]:
        if not isinstance(value, list):
            self.bad(where, "logins 必須是陣列")
            return ()
        found = [self.login(f"{where} 的 logins[{i}]", item, env) for i, item in enumerate(value)]
        self.unique(where, "logins 的 name 重複", found)
        return tuple(login for login in found if login)

    def unique(self, where: str, reason: str, items: list) -> None:
        names = [item.name for item in items if item and _matches(_NAME, item.name)]
        for name in sorted({n for n in names if names.count(n) > 1}):
            self.bad(where, f"{reason}：{name}")

    def case(self, where: str, value: object) -> Case | None:
        if isinstance(value, dict) and _matches(_NAME, value.get("name")):
            where = f"案例 {value['name']}"
        optional = ("platforms", "setup", "env", "expect", "reboot", "logins", "compare_image", "nesting")
        if not self.fields(where, value, ("name", "environments"), optional):
            return None
        if "name" in value and not _matches(_NAME, value["name"]):
            self.bad(where, "name 必須符合 [a-z0-9][a-z0-9-]*")
        environments = self.names(where, value, "environments")
        for name in environments:
            if name not in ENVIRONMENTS:
                self.bad(where, f"不認得的實測環境：{name}")
        platforms = self.names(where, value, "platforms")
        for name in platforms:
            if not name.startswith(f"{self.distro}-"):
                self.bad(where, f"platforms 必須是 {self.distro} 的系統版本：{name}")
        setup = self.flag(where, value, "setup")
        env = self.env(where, value.get("env", {}))
        expect = value.get("expect", "success")
        if expect not in ("success", "failure"):
            self.bad(where, "expect 必須是 success 或 failure")
        reboot = self.flag(where, value, "reboot")
        if reboot and "container" in environments:
            self.bad(where, "reboot 不能用於 container")
        logins = self.logins(where, value.get("logins", []), env)
        if "container" in environments and any(login.via == "rdp" for login in logins):
            self.bad(where, "rdp 不能用於 container")
        compare: list[str] = []
        if "compare_image" in value:
            compare = value["compare_image"]
            if not isinstance(compare, list) or not compare or not all(map(_is_text, compare)) or not compare[0]:
                self.bad(where, "compare_image 必須是至少一個字串的陣列，且第一個不得為空")
                compare = []
            if environments and environments != ("container",):
                self.bad(where, "compare_image 的環境必須只有 container")
        nesting = self.flag(where, value, "nesting")
        if nesting and environments and environments != ("system-container",):
            self.bad(where, "nesting 的環境必須只有 system-container")
        return Case(
            value.get("name"), environments, platforms, setup, env, expect, reboot, logins, tuple(compare), nesting
        )

    def document(self, content: bytes) -> list[Case]:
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
        self.unique("最外層", "案例的 name 重複", found)
        return [case for case in found if case]


def case_path(path: str) -> str:
    """腳本 ubuntu/ssh.sh 的案例檔，相對於 repo。"""
    return f"{CASES}/{path.removesuffix('.sh')}.json"


def setup_path(path: str) -> str:
    """腳本 ubuntu/ssh.sh 的前置腳本，相對於 repo。"""
    return f"{CASES}/{path.removesuffix('.sh')}{SETUP_SUFFIX}"


def _read(root: Path, path: str) -> tuple[list[Case], list[Problem]]:
    """有問題時，案例的內容不可使用。"""
    file = root / case_path(path)
    if not file.is_file():
        return [], []
    parser = _Parser(case_path(path), path.split("/")[0])
    cases = parser.document(file.read_bytes())
    if any(case.setup for case in cases) and not (root / setup_path(path)).is_file():
        parser.bad("setup", f"缺少前置腳本 {setup_path(path)}")
    return cases, parser.problems


def load(root: Path, path: str) -> list[Case]:
    """腳本的案例，依檔案內的順序；沒有案例檔時為空，內容無效時以 ScriptError 停止。"""
    cases, problems = _read(root, path)
    if problems:
        raise ScriptError(problems)
    return cases


def _against_script(file: str, cases: list[Case], script: Script, supported: list[str]) -> list[Problem]:
    """案例與腳本宣告、支援的系統版本是否一致。"""
    reasons: list[str] = []
    platforms = [p for p in supported if p.startswith(f"{script.distro}-")]
    for case in cases:
        reasons += [
            f"案例 {case.name}：腳本沒有宣告 {name}" for name in case.environments if name not in script.environments
        ]
        reasons += [f"案例 {case.name}：不支援的系統版本 {name}" for name in case.platforms if name not in platforms]
    for environment in script.environments:
        for platform in platforms:
            if not any(environment in c.environments and platform in (c.platforms or platforms) for c in cases):
                reasons.append(f"{environment} 在 {platform} 沒有案例")
    return [Problem(file, "cases", reason) for reason in reasons]


def _setup_reasons(root: Path, path: str) -> list[str]:
    reasons: list[str] = []
    # 不轉換換行，才能發現 CRLF
    lines = (root / setup_path(path)).read_bytes().decode(errors="replace").split("\n")
    if lines[0] != "#!/usr/bin/env bash":
        reasons.append("第一行必須是 #!/usr/bin/env bash")
    commands = (line for line in lines if line.strip() and not line.lstrip().startswith("#"))
    if next(commands, "") != "set -euo pipefail":
        reasons.append("第一個指令必須是 set -euo pipefail")
    if not (root / case_path(path)).is_file():
        reasons.append("沒有對應的案例檔")
    else:
        cases, problems = _read(root, path)
        if not problems and not any(case.setup for case in cases):
            reasons.append("沒有案例使用這個前置腳本")
    return reasons


def problems(root: Path, scripts: dict[str, Script]) -> list[Problem]:
    """檢查 cases/linux/ 的全部檔案；scripts 是 tools.scripts 的 scan 或 load 的結果。"""
    found: list[Problem] = []
    directory = root / CASES
    supported: list[str] | None = None
    for item in sorted(f for f in directory.rglob("*") if not f.is_dir()):
        relative = item.relative_to(directory).as_posix()
        file = f"{CASES}/{relative}"
        match = _FILE.fullmatch(relative)
        if not match or not item.is_file():
            found.append(Problem(file, "cases", "不認得的檔案"))
            continue
        path = f"{match[1]}.sh"
        if match[2] == SETUP_SUFFIX:
            found += [Problem(file, "cases", reason) for reason in _setup_reasons(root, path)]
            continue
        cases, invalid = _read(root, path)
        found += invalid
        if path not in scripts:
            found.append(Problem(file, "cases", f"沒有對應的腳本 linux/{path}"))
        elif not invalid:
            if supported is None:
                supported = supported_platforms(root)
            found += _against_script(file, cases, scripts[path], supported)
    return found
