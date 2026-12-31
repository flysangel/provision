"""Windows 實機驗證的判定（specs/006-windows-system-settings/contracts/test-cases.md；steps 流程與 environment 見
specs/007-windows-accounts-rdp/contracts/test-cases.md）。

環境只透過 tasks.md「實測工具的介面」使用，實作在 tools/environments/windows_vm.py。

每一步失敗時寫入紀錄的原因（records 的固定文字）：

    步驟                    執行失敗            讀回失敗              狀態不同
    1 前置與狀態 A          SETUP_FAILED        SETUP_FAILED          -
    2、7 沒有套用時還原     RESTORE_FAILED      RESTORE_FAILED        RESTORE_STATE_CHANGED
    3 第 1 次套用           FIRST_RUN_FAILED    FIRST_VERIFY_FAILED   -
    4 再套用                SECOND_RUN_FAILED   SECOND_VERIFY_FAILED  STATE_CHANGED
    6 還原                  RESTORE_FAILED      RESTORE_FAILED        RESTORE_STATE_CHANGED
    8 改變與狀態 C          SETUP_FAILED        SETUP_FAILED          -
    8 改變後套用            SECOND_RUN_FAILED   SECOND_VERIFY_FAILED  -
    8 改變後還原            RESTORE_FAILED      RESTORE_FAILED        RESTORE_STATE_CHANGED
    script 流程             SETUP_FAILED        -                     -
    steps 流程的 run        SETUP_FAILED        -                     -

steps 流程的其他動作：
    connect                 列出的帳號都沒有登入是 RDP_LOGIN_FAILED，登入了但不符 expect 是 SESSIONS_MISMATCH
    ssh                     提醒與 expect 不符是 REMINDER_MISMATCH
    reboot、disconnect      只有下列任何一步都適用的原因

任何一步：重開機失敗是 REBOOT_FAILED，重開機後讀回失敗是 REBOOT_VERIFY_FAILED，沒有 state 行是 NO_STATE，
沒有標明略過是 NOT_SKIPPED，逾時是 TIMEOUT，環境無法使用是 CREATE_FAILED。
openssh 在步驟 3 另外由維護者的機器登入，失敗是 REMOTE_LOGIN_FAILED。
"""

import argparse
import importlib
import re
import tempfile
import time
from collections import Counter
from pathlib import Path
from typing import NoReturn

from tools import records, windows_cases
from tools.environments import CreateFailed, Deadline, RebootFailed, Timeout
from tools.judge import _error, _print_result, _state_lines
from tools.scripts import ROOT, Problem, ScriptError
from tools.windows_scripts import (
    VERIFY_SUFFIX,
    fingerprint,
    load,
    load_platforms,
    published_files,
    script_path,
)

DEFAULT_TIMEOUT = 7200  # 每個案例的總時限；實測最久約 40 分鐘
ENVIRONMENT = "vm"
SKIPPED_PREFIX = "略過："
DONE_PREFIX = "成功："
REMOTE_LOGIN = "openssh"  # 需要由維護者的機器登入 22 埠的項目

# connect 的判定；秒數是沒有量測依據的初始值
LOGIN_SECONDS = 180  # 等登入（together 是等條件開始成立）的上限
HOLD_SECONDS = 30  # together 要連續成立的時間
WATCH_SECONDS = 90  # not-together 與 one-session 從第一次登入起觀察的時間
POLL_SECONDS = 2

DEFAULT_PASSWORD = "Provision-2026"  # accounts 的公開預設值，不是秘密
TEST_PASSWORD = "PROVISION_TEST_PASSWORD"  # 傳給 run 腳本的環境變數
REMINDER_TEXT = "publicdefaultpassword"  # 提醒固定含有的英文，去掉空白後比對
# 終端機的跳脫字元：CSI、OSC，以及其他短的序列
_ESCAPE = re.compile(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[ -/]*[0-~])")


class _Failed(Exception):
    """案例的一步失敗；reason 是 records 的固定原因。"""

    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


def _skipped(output: str) -> bool:
    lines = output.splitlines()
    return any(line.startswith(SKIPPED_PREFIX) for line in lines) and not any(
        line.startswith(DONE_PREFIX) for line in lines
    )


def _reminded(output: str) -> bool:
    """SSH 登入的輸出是否含預設密碼的提醒；終端機可能在任何位置折行。"""
    return REMINDER_TEXT in re.sub(r"\s+", "", _ESCAPE.sub("", output)).lower()


class _CaseRun:
    """在一個工作階段執行一個案例；任一步失敗就印出詳情並丟出 _Failed。"""

    def __init__(self, session, name: str, reboot: bool, case: windows_cases.Case):
        self._session = session
        self._name = name
        self._reboot = reboot
        self._case = case
        self._step = ""

    def report(self, message: str) -> None:
        """只給維護者看，MUST NOT 寫入紀錄；測試密碼以 *** 取代。"""
        if password := getattr(self._session, "test_password", ""):
            message = message.replace(password, "***")
        _error(f"{script_path(self._name)}（案例 {self._case.name}，{self._step}）：{message}".rstrip())

    def _fail(self, reason: str, detail: str = "") -> NoReturn:
        self.report(f"{reason}{detail}")
        raise _Failed(reason)

    def _run(self, path: str, args: list[str], via: str, failure: str, extra: dict[str, str] | None = None) -> str:
        """執行 stage 內的腳本，帶入案例的 environment 與 extra。"""
        environment = self._case.environment | (extra or {})
        options = {"environment": environment} if environment else {}
        code, output = self._session.run(path, args, via=via, **options)
        if code != 0:
            self._fail(failure, f"（{path}，結束碼 {code}）\n{output}")
        return output

    def _prepare(self, kind: str, via: str = "serial", extra: dict[str, str] | None = None) -> None:
        """執行案例的腳本；kind 是 setup、change 或 run 的名稱。"""
        self._run(f"cases/{self._name}.{self._case.name}.{kind}.ps1", [], via, records.SETUP_FAILED, extra)

    def _script(self, action: str, failure: str) -> str:
        return self._run(f"{self._name}.ps1", [action], self._case.via, failure)

    def _read(self, failure: str, applied: bool = False) -> list[str]:
        """讀回目前的 state 行；一律經序列埠，不受 via 影響。"""
        args = ["-Expect", "applied"] if applied else []
        output = self._run(f"{self._name}{VERIFY_SUFFIX}", args, "serial", failure)
        states = _state_lines(output)
        if not states:
            self._fail(records.NO_STATE, f"\n{output}")
        return states

    def _change(self, action: str, run_failure: str, read_failure: str) -> list[str]:
        """套用或還原，需要時重開機，再讀回狀態。"""
        self._script(action, run_failure)
        if self._reboot:
            self._session.reboot()
            read_failure = records.REBOOT_VERIFY_FAILED
        return self._read(read_failure, applied=action == "apply")

    def _same(self, expected: list[str], actual: list[str], failure: str) -> None:
        if actual != expected:
            self._fail(failure, "\n" + "\n".join(["預期：", *expected, "實際：", *actual]))

    def _restore(self, expected: list[str]) -> None:
        actual = self._change("restore", records.RESTORE_FAILED, records.RESTORE_FAILED)
        self._same(expected, actual, records.RESTORE_STATE_CHANGED)

    def _restore_nothing(self, expected: list[str]) -> None:
        """沒有套用時的還原：必須標明略過且狀態不變；沒有改動，所以不重開機。"""
        output = self._script("restore", records.RESTORE_FAILED)
        if not _skipped(output):
            self._fail(records.NOT_SKIPPED, f"\n{output}")
        self._same(expected, self._read(records.RESTORE_FAILED), records.RESTORE_STATE_CHANGED)

    def _roundtrip(self) -> None:
        self._step = "步驟 1：前置"
        if self._case.setup:
            self._prepare("setup")
        original = self._read(records.SETUP_FAILED)

        self._step = "步驟 2：套用前還原"
        self._restore_nothing(original)

        self._step = "步驟 3：第 1 次套用"
        applied = self._change("apply", records.FIRST_RUN_FAILED, records.FIRST_VERIFY_FAILED)
        if self._name == REMOTE_LOGIN and not self._session.remote_login_check():
            self._fail(records.REMOTE_LOGIN_FAILED)

        self._step = "步驟 4：第 2 次套用"
        again = self._change("apply", records.SECOND_RUN_FAILED, records.SECOND_VERIFY_FAILED)
        self._same(applied, again, records.STATE_CHANGED)

        if self._case.lose_record:
            self._step = "步驟 5：刪除記錄"
            self._session.delete_record(self._name)

        self._step = "步驟 6：還原"
        self._restore(original)

        self._step = "步驟 7：再還原"
        self._restore_nothing(original)

        if self._case.change:
            self._step = "步驟 8：改變"
            self._prepare("change")
            changed = self._read(records.SETUP_FAILED)
            self._step = "步驟 8：改變後套用"
            self._change("apply", records.SECOND_RUN_FAILED, records.SECOND_VERIFY_FAILED)
            self._step = "步驟 8：改變後還原"
            self._restore(changed)

    def _connect(self, step: windows_cases.Step) -> None:
        """啟動用戶端並輪詢 VM 內的工作階段，直到符合 expect；用戶端保持連線到之後的步驟。"""
        password = self._session.test_password
        self._session.connect(
            [(login.user, DEFAULT_PASSWORD if login.default_password else password) for login in step.logins]
        )
        needed = Counter(login.user.lower() for login in step.logins)
        together = step.expect == windows_cases.TOGETHER
        duration = HOLD_SECONDS if together else WATCH_SECONDS
        end = time.monotonic() + LOGIN_SECONDS
        seen = False  # 期限內曾有列出的帳號登入
        since: float | None = None  # 開始成立或開始觀察的時間
        while True:
            sessions = self._session.remote_sessions()
            now = time.monotonic()
            active = Counter(user.lower() for user, is_active in sessions if is_active)
            seen = seen or (now <= end and any(active[user] for user in needed))
            # 一個帳號只能有一個工作階段時，已中斷的也算
            only_one = step.expect == windows_cases.ONE_SESSION
            found = Counter(user.lower() for user, _ in sessions) if only_one else active
            complete = all(found[user] >= count for user, count in needed.items())
            if complete and not together:
                self._fail_connect(records.SESSIONS_MISMATCH, sessions)
            if not (complete if together else seen):
                since = None
            elif since is None and now <= end:
                since = now
            if since is None:
                if now >= end:
                    self._fail_connect(records.SESSIONS_MISMATCH if seen else records.RDP_LOGIN_FAILED, sessions)
            elif now - since >= duration:
                return
            time.sleep(POLL_SECONDS)

    def _fail_connect(self, reason: str, sessions: list[tuple[str, bool]]) -> NoReturn:
        shown = "、".join(f"{user}（{'使用中' if active else '已中斷'}）" for user, active in sessions)
        self._fail(reason, f"\n最後的工作階段：{shown or '沒有'}\n{self._session.connection_log()}")

    def _ssh(self, step: windows_cases.Step) -> None:
        output = self._session.ssh_login(step.logins[0].user)
        if _reminded(output) != (step.expect == windows_cases.REMINDER):
            self._fail(records.REMINDER_MISMATCH, f"（預期 {step.expect}）\n{output}")

    def _sequence(self) -> None:
        for number, step in enumerate(self._case.steps, 1):
            self._step = f"第 {number} 步：{step.action} {step.name}".rstrip()
            if step.action == "run":
                self._prepare(step.name, extra={TEST_PASSWORD: self._session.test_password})
            elif step.action == "connect":
                self._connect(step)
            elif step.action == "ssh":
                self._ssh(step)
            elif step.action == "disconnect":
                self._session.disconnect()
            else:
                self._session.reboot()

    def steps(self) -> str:
        """執行全部步驟；回傳失敗的原因，通過時為空字串。"""
        try:
            if self._case.flow == "script":
                self._step = "script"
                # 這個流程由 via 決定誰啟動前置腳本
                self._prepare("setup", self._case.via)
            elif self._case.flow == "steps":
                self._sequence()
            else:
                self._roundtrip()
        except _Failed as error:
            return error.reason
        except RebootFailed as error:
            self.report(f"{records.REBOOT_FAILED}：{error}")
            return records.REBOOT_FAILED
        except Timeout:
            self.report(records.TIMEOUT)
            return records.TIMEOUT
        except CreateFailed as error:
            self.report(f"{records.CREATE_FAILED}：{error}")
            return records.CREATE_FAILED
        return ""


def run_case(session, name: str, reboot: bool, case: windows_cases.Case) -> str:
    """在全新的工作階段執行一個案例；回傳 records 的固定原因，通過時為空字串。

    name 是項目名稱（例如 openssh），reboot 是檔頭的 reboot。
    """
    return _CaseRun(session, name, reboot, case).steps()


def build_stage(root: Path, stage: Path) -> None:
    """送進 VM 的目錄：發佈檔案與驗證腳本在同一層，cases/ 是全部案例的前置、改變與步驟的腳本。"""
    files = {file.removeprefix("windows/"): root / file for file in published_files(root)}
    files |= {file.name: file for file in (root / "windows").glob(f"*{VERIFY_SUFFIX}")}
    files |= {f"cases/{file.name}": file for file in (root / windows_cases.CASES).glob("*.*.*.ps1")}
    (stage / "cases").mkdir(parents=True, exist_ok=True)
    for name, source in files.items():
        (stage / name).write_bytes(source.read_bytes())


def applicable(root: Path, name: str, platform: str) -> list[windows_cases.Case]:
    """在這個系統要執行的案例；案例檔無效或沒有適用的案例時丟出 ScriptError。"""
    selected = [case for case in windows_cases.load(root, name) if case.applies(platform)]
    if not selected:
        # 沒有執行任何案例就 MUST NOT 算通過
        reason = f"{script_path(name)} 在 {platform} 沒有案例"
        raise ScriptError([Problem(windows_cases.case_file(name), "cases", reason)])
    return selected


def _attempt(
    root: Path,
    name: str,
    reboot: bool,
    case: windows_cases.Case,
    platform: str,
    environment,
    stage: Path,
    timeout: float,
) -> tuple[bool, str]:
    """在全新的 VM 執行一個案例；回傳是否建立了 VM 與失敗的原因。"""
    created = False
    prefix = f"{script_path(name)}（案例 {case.name}，VM）"
    deadline = Deadline(timeout)
    try:
        with environment.open_session(root, platform, stage, deadline) as session:
            created = True
            reason = run_case(session, name, reboot, case)
    except CreateFailed as error:
        _error(f"{prefix}：{records.CREATE_FAILED}：{error}")
        reason = records.CREATE_FAILED
    except Timeout:
        _error(f"{prefix}：{records.TIMEOUT}")
        reason = records.TIMEOUT
    return created, reason


def _unchanged(root: Path, name: str, before: str) -> bool:
    """重新計算指紋並比對；已經無法讀取也算改變。"""
    try:
        return fingerprint(root, name) == before
    except OSError:
        return False


def judge(root: Path, script_name: str, platform: str, environment, timeout: float | None = None) -> records.Record:
    """在一個系統實測一支腳本的全部案例；不寫入紀錄。script_name 是項目名稱，例如 openssh。

    每個案例使用自己的 VM 與時限，並各印一行結果；一個案例失敗時仍執行其他案例。
    腳本或案例無效、沒有適用的案例時丟出 ScriptError。
    """
    path = script_path(script_name)
    script = load(root).get(script_name)
    if script is None:
        raise ScriptError([Problem(path, "windows-items", "沒有這支腳本")])
    before = fingerprint(root, script_name)
    selected = applicable(root, script_name, platform)

    def record(reason: str, image: str = "") -> records.Record:
        result = records.FAIL if reason else records.PASS
        return records.Record(path, ENVIRONMENT, platform, result, reason, before, image, records.now())

    # 只有 connect 需要遠端桌面用戶端
    connects = any(step.action == "connect" for case in selected for step in case.steps)
    if missing := environment.missing_tools([platform], **({"rdp": True} if connects else {})):
        _error(f"{records.MISSING_TOOL}：{'、'.join(missing)}")
        return record(records.MISSING_TOOL)
    if problem := environment.base_problem(platform):
        _error(f"{platform} 的底層不能使用：{problem}")
        return record(problem)
    image = environment.image(platform)

    limit = DEFAULT_TIMEOUT if timeout is None else timeout
    attempts: list[tuple[bool, str]] = []
    with tempfile.TemporaryDirectory(prefix="provision-stage-") as directory:
        stage = Path(directory)
        build_stage(root, stage)
        for case in selected:
            attempts.append(_attempt(root, script_name, script.reboot, case, platform, environment, stage, limit))
            reason = attempts[-1][1]
            result = records.FAIL if reason else records.PASS
            _print_result(result, f"{path} {ENVIRONMENT} {platform} {case.name}", reason, "  ")
    # 多個案例失敗時，紀錄第一個的原因
    reason = next((reason for _, reason in attempts if reason), "")
    if not _unchanged(root, script_name, before):
        reason = records.CONTENT_CHANGED
    return record(reason, image if any(created for created, _ in attempts) else "")


def main(args: argparse.Namespace, root: Path = ROOT, environment=None) -> int:
    try:
        scripts = load(root)
    except ScriptError as error:
        _error(str(error))
        return 1
    names = {script.path: name for name, script in scripts.items()}
    if unknown := [path for path in args.script if path not in names]:
        _error(f"錯誤：沒有這支腳本：{'、'.join(unknown)}")
        return 2
    supported = list(load_platforms(root))
    if unknown := [platform for platform in args.platform if platform not in supported]:
        _error(f"錯誤：不認得的系統：{'、'.join(unknown)}；支援 {'、'.join(supported)}")
        return 2
    selected = [names[path] for path in dict.fromkeys(args.script)] or list(scripts)
    platforms = list(dict.fromkeys(args.platform)) or supported
    if not selected or not platforms:
        _error("錯誤：沒有任何腳本或系統")
        return 1

    # 先確認全部前提，避免測到一半才停止
    problems: list[str] = []
    for name in selected:
        if not (root / scripts[name].verify_path).is_file():
            problems.append(f"{scripts[name].path} 沒有驗證腳本")
        for platform in platforms:
            try:
                applicable(root, name, platform)
            except ScriptError as error:
                problems += map(str, error.problems)
    if problems:
        # 案例檔無效時，每個系統的問題都相同
        _error("\n".join(f"錯誤：{problem}" for problem in dict.fromkeys(problems)))
        return 1

    if environment is None:
        environment = importlib.import_module("tools.environments.windows_vm").WindowsMachine()
    failed = False
    for name in selected:
        for platform in platforms:
            try:
                record = judge(root, name, platform, environment, args.timeout)
            except ScriptError as error:
                # 前面已檢查過，只有實測期間改動檔案才會發生；沒有結果可以記錄，繼續測其他腳本
                _error(f"錯誤：{error}")
                failed = True
                continue
            records.write(root, record)
            failed |= record.result == records.FAIL
            _print_result(record.result, f"{record.script} {ENVIRONMENT} {platform}", record.reason)
    return 1 if failed else 0
