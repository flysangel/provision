"""一層實測的判定（data-model.md「結果的決定」、research.md R11）。

三層實測與自我檢查共用這份判定，環境的差異都在 tools/environments/。
有案例定義的腳本逐一判定每個案例（002 的 contracts/test-cases.md）。
"""

import argparse
import re
import secrets
import shlex
import subprocess
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path

from tools import cases, environments, records
from tools.environments import CreateFailed, Deadline, Environment, RebootFailed, Session, Timeout, rdp
from tools.scripts import (
    ROOT,
    Problem,
    Script,
    ScriptError,
    fingerprint,
    load,
    load_platforms,
    published_files,
    set_manifest,
    supported_platforms,
)

VERSION = "0.0.0-dev\n指定\n"
STATE_PREFIX = "state: "
DIFFERS_PREFIX = "differs: "
DIFFERS_VALUE = re.compile(r"^(differs: (?:[^=\n]*=)?).*$", re.MULTILINE)
REDACTED = "***"

ENV_FILE = "case.env"
OUTPUT = "output"
OUTPUT_LINES = 200  # 執行失敗時印出的行數；以行為單位，帶入的值才不會被切成兩段而漏掉遮蔽
REFUSED = 1  # 腳本自己停止的結束碼；run.sh 的用法、平台與下載錯誤是 2、3、4

# `sh -c WITH_VALUES sh <環境檔> <命令>...`；只用位置參數，不影響命令的環境
WITH_VALUES = """
[ -r "$1" ] || exit 125
set -a
. "$1"
set +a
shift
exec "$@"
"""

# `sh -c RUN_CASE sh <環境檔> <輸出檔> <命令>...`；umask 只在子 shell 內改變，受測腳本仍使用原本的值
RUN_CASE = """
[ -r "$1" ] && (umask 077 && mkdir -p "${2%/*}" && : >"$2") || exit 125
set -a
. "$1"
set +a
exec >"$2" 2>&1
shift 2
exec "$@"
"""


# 全新的 Alpine 沒有 bash，而入口要到執行受測腳本時才補裝；前置腳本先執行，所以在這裡補裝
ENSURE_BASH = "command -v bash >/dev/null || apk add --no-cache bash"


def _error(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def _build_stage(root: Path, script: Script, stage: Path, setup: bool = False) -> None:
    """組成 set/（與下載的整組相同結構）與 verify/（只有這支腳本的驗證腳本，需要時加上前置腳本）。"""

    def put(name: str, content: bytes) -> None:
        file = stage / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)
        if file.suffix == ".sh":
            file.chmod(0o755)

    for name in published_files(root, script.distro):
        put(f"set/{name}", (root / "linux" / name).read_bytes())
    put("set/VERSION", VERSION.encode())
    put("set/SHA256SUMS", set_manifest(root, script.distro, VERSION).encode())
    put(f"verify/{script.verify_path}", (root / "linux" / script.verify_path).read_bytes())
    if setup:
        put(f"verify/{_setup_name(script)}", (root / cases.setup_path(script.path)).read_bytes())


def _setup_name(script: Script) -> str:
    return script.path.removesuffix(".sh") + cases.SETUP_SUFFIX


def _run_command(session: Session, script: Script) -> list[str]:
    return ["sh", f"{session.base}/set/run.sh", script.path]


def _verify_command(session: Session, script: Script) -> list[str]:
    return ["bash", f"{session.base}/verify/{script.verify_path}"]


def _state_lines(output: str) -> list[str]:
    return [line for line in output.splitlines() if line.startswith(STATE_PREFIX)]


def _run_steps(session: Session, script: Script, env: dict[str, str], deadline: Deadline) -> str:
    """沒有案例時，執行與驗證各兩次；回傳失敗的原因，通過時為空字串。"""
    run = _run_command(session, script)
    verify = _verify_command(session, script)
    states: list[list[str]] = []
    for command, variables, reason in (
        (run, {}, records.FIRST_RUN_FAILED),
        (verify, env, records.FIRST_VERIFY_FAILED),
        (run, {}, records.SECOND_RUN_FAILED),
        (verify, env, records.SECOND_VERIFY_FAILED),
    ):
        result = session.run(command, variables, deadline)
        if result.returncode != 0:
            # 輸出只給維護者看，MUST NOT 寫入紀錄
            _error(f"{script.path}：{reason}（結束碼 {result.returncode}）\n{result.stdout}{result.stderr}".rstrip())
            return reason
        if command is verify:
            states.append(_state_lines(result.stdout))
    first, second = states
    if not first or not second:
        return records.NO_STATE
    if first != second:
        _error("\n".join([f"{script.path}：{records.STATE_CHANGED}", "第 1 次：", *first, "第 2 次：", *second]))
        return records.STATE_CHANGED
    return ""


def _differs(output: str) -> dict[str, str] | None:
    """differs: 行的名稱與值；沒有、格式不符、名稱重複，或名稱與值是空的時為 None。"""
    found: dict[str, str] = {}
    for line in output.splitlines():
        if not line.startswith(DIFFERS_PREFIX):
            continue
        name, _, value = line.removeprefix(DIFFERS_PREFIX).partition("=")
        if not name or not value or name in found:
            return None
        found[name] = value
    return found or None


class _CaseRun:
    """在一個全新環境執行一個案例；隨機值只在這個物件內。"""

    def __init__(self, script: Script, case: cases.Case, env: dict[str, str]):
        self._script = script
        self._case = case
        self._env = env
        self._values = {
            # 只用十六進位字元，在終端機輸入時不會被解讀
            name: secrets.token_hex(12) if value is cases.RANDOM else value
            for name, value in case.env.items()
        }
        self._random = [self._values[name] for name, value in case.env.items() if value is cases.RANDOM]
        self._states: list[str] | None = None  # 第一次驗證的 state 行

    def report(self, message: str) -> None:
        """印給維護者看；遮蔽隨機值與 differs: 的值。"""
        for value in self._random:
            message = message.replace(value, REDACTED)
        message = DIFFERS_VALUE.sub(rf"\g<1>{REDACTED}", message)
        _error(f"{self._script.path}（案例 {self._case.name}）：{message}".rstrip())

    def _failed(self, reason: str, result: subprocess.CompletedProcess, output: str = "") -> str:
        self.report(f"{reason}（結束碼 {result.returncode}）\n{result.stdout}{result.stderr}{output}")
        return reason

    def _variables(self, session: Session, stage: str) -> dict[str, str]:
        """不是機密，可以放在命令列；帶入的值只經由環境檔。"""
        return self._env | {
            "PROVISION_TEST_CASE": self._case.name,
            "PROVISION_TEST_STAGE": stage,
            "PROVISION_TEST_SET": f"{session.base}/set",
            "PROVISION_TEST_OUTPUT": f"{session.base}/{OUTPUT}",
        }

    def _with_values(
        self, session: Session, stage: str, command: list[str], deadline: Deadline
    ) -> subprocess.CompletedProcess:
        """執行前置或驗證腳本。"""
        wrapped = ["sh", "-c", WITH_VALUES, "sh", f"{session.base}/{ENV_FILE}", *command]
        return session.run(wrapped, self._variables(session, stage), deadline)

    def _run(self, session: Session, number: int, failure: str, deadline: Deadline) -> str:
        """第 number 次執行受測腳本；它收不到 PROVISION_TEST_ 變數，與沒有案例時相同。"""
        output = f"{session.base}/{OUTPUT}/run-{number}.txt"
        wrapped = ["sh", "-c", RUN_CASE, "sh", f"{session.base}/{ENV_FILE}", output]
        result = session.run_script(wrapped + _run_command(session, self._script), {}, deadline)
        if self._case.expect == "failure":
            # 其他非 0 的結束碼不是腳本拒絕執行（例如入口無法下載），不能當成預期的失敗
            if result.returncode == REFUSED:
                return ""
            reason = records.UNEXPECTED_SUCCESS if result.returncode == 0 else failure
        elif result.returncode == 0:
            return ""
        else:
            reason = failure
        try:
            text = session.run(["tail", "-n", str(OUTPUT_LINES), output], {}, deadline).stdout
        except Timeout:
            text = ""  # 已經知道失敗的原因，不改成逾時
        return self._failed(reason, result, text)

    def _verify(self, session: Session, stage: str, failure: str, deadline: Deadline) -> str:
        result = self._with_values(session, stage, _verify_command(session, self._script), deadline)
        if result.returncode != 0:
            return self._failed(failure, result)
        states = _state_lines(result.stdout)
        if not states:
            self.report(f"{records.NO_STATE}（階段 {stage}）")
            return records.NO_STATE
        if self._states is None:
            self._states = states
        elif states != self._states:
            lines = [f"{records.STATE_CHANGED}（階段 {stage}）", "第 1 次：", *self._states, "這一次：", *states]
            self.report("\n".join(lines))
            return records.STATE_CHANGED
        return ""

    def _reboot(self, session: Session, deadline: Deadline) -> str:
        try:
            session.reboot(deadline)
        except RebootFailed as error:
            self.report(f"{records.REBOOT_FAILED}：{error}")
            return records.REBOOT_FAILED
        return self._verify(session, "reboot", records.REBOOT_VERIFY_FAILED, deadline)

    def _logins(self, session: Session, deadline: Deadline) -> str:
        for login in self._case.logins:
            password = login.password_literal if login.password is None else self._values[login.password]
            # 只有 rdp 有 keys 參數
            options = {"keys": list(login.keys) or None} if login.via == "rdp" else {}
            result = session.login(login.user, login.via, password, list(login.commands), deadline, **options)
            if result.returncode != 0:
                self.report(f"登入 {login.name}")
                return self._failed(records.LOGIN_FAILED, result)
            session.put(f"{OUTPUT}/login-{login.name}.txt", result.stdout.encode(), deadline)
        return self._verify(session, "login", records.LOGIN_FAILED, deadline)

    def _compare_image(self, session: Session, deadline: Deadline) -> str:
        """由同一個映像啟動的兩個容器，differs: 的名稱必須相同，值必須都不同。"""
        reason = records.IMAGE_COMPARE_FAILED
        found: list[dict[str, str] | None] = []
        try:
            with session.clones(deadline) as pair:
                for clone in pair:
                    result = clone.run(list(self._case.compare_image), self._variables(clone, "image"), deadline)
                    if result.returncode != 0:
                        return self._failed(reason, result)
                    result = self._with_values(clone, "image", _verify_command(clone, self._script), deadline)
                    if result.returncode != 0:
                        return self._failed(reason, result)
                    found.append(_differs(result.stdout))
        except CreateFailed as error:
            # 案例的環境已經建立，失敗的是暫時映像或它的容器
            self.report(f"{reason}：{error}")
            return reason
        first, second = found
        if first is None or second is None:
            self.report(f"{reason}：沒有有效的 differs: 行")
        elif first.keys() != second.keys():
            self.report(f"{reason}：兩個容器的 differs: 名稱不同")
        elif same := [name for name, value in first.items() if second[name] == value]:
            self.report(f"{reason}：值相同：{'、'.join(same)}")
        else:
            return ""
        return reason

    def steps(self, session: Session, deadline: Deadline) -> str:
        """執行全部步驟；回傳失敗的原因，通過時為空字串。"""
        content = "".join(f"{name}={shlex.quote(value)}\n" for name, value in self._values.items())
        session.put(ENV_FILE, content.encode(), deadline)
        if self._case.setup:
            result = session.run(["sh", "-c", ENSURE_BASH], {}, deadline)
            if result.returncode == 0:
                command = ["bash", f"{session.base}/verify/{_setup_name(self._script)}"]
                result = self._with_values(session, "setup", command, deadline)
            if result.returncode != 0:
                return self._failed(records.SETUP_FAILED, result)
        for number, run_failure, verify_failure in (
            (1, records.FIRST_RUN_FAILED, records.FIRST_VERIFY_FAILED),
            (2, records.SECOND_RUN_FAILED, records.SECOND_VERIFY_FAILED),
        ):
            reason = self._run(session, number, run_failure, deadline)
            if reason := reason or self._verify(session, "run", verify_failure, deadline):
                return reason
        if self._case.reboot and (reason := self._reboot(session, deadline)):
            return reason
        if self._case.logins and (reason := self._logins(session, deadline)):
            return reason
        return self._compare_image(session, deadline) if self._case.compare_image else ""


def _applicable(defined: list[cases.Case], environment: str, platform: str) -> list[cases.Case]:
    """在這個環境與系統版本要執行的案例。"""
    return [
        case
        for case in defined
        if environment in case.environments and (not case.platforms or platform in case.platforms)
    ]


def _attempt(
    environment: Environment,
    platform: str,
    spec: dict,
    stage: Path,
    timeout: float | None,
    steps: Callable[[Session, Deadline], str],
    report: Callable[[str], None],
) -> tuple[str | None, str]:
    """在全新的環境執行 steps；回傳映像（沒有建立環境時為 None）與失敗的原因。"""
    image = None
    deadline = Deadline(environment.default_timeout if timeout is None else timeout)
    try:
        with environment.create(platform, spec, deadline) as session:
            image = session.image
            session.copy(stage / "set", "set", deadline)
            session.copy(stage / "verify", "verify", deadline)
            reason = steps(session, deadline)
    except CreateFailed as error:
        report(f"{records.CREATE_FAILED}：{error}")
        reason = records.CREATE_FAILED
    except Timeout:
        reason = records.TIMEOUT
    return image, reason


def _unchanged(root: Path, path: str, before: str) -> bool:
    """重新讀取腳本並比對指紋；已經無法讀取也算改變。"""
    try:
        return fingerprint(root, load(root), path) == before
    except (ScriptError, OSError):
        return False


def _print_result(result: str, name: str, reason: str, indent: str = "") -> None:
    suffix = f"：{reason}" if reason else ""
    print(f"{indent}{records.LABELS[result]} {name}{suffix}", flush=True)


def judge(
    root: Path,
    scripts: dict[str, Script],
    path: str,
    platform: str,
    spec: dict,
    environment: Environment,
    timeout: float | None = None,
) -> records.Record:
    """在一個系統版本的全新環境實測一支腳本；不寫入紀錄。

    有案例時，每個案例使用自己的環境與時限，並各印一行結果；案例無效或沒有可執行的案例時丟出 ScriptError。
    """
    script = scripts[path]
    before = fingerprint(root, scripts, path)
    image = ""

    def record(result: str, reason: str = "") -> records.Record:
        return records.Record(
            f"linux/{path}", environment.name, platform, result, reason, before, image, records.now()
        )

    if environment.name not in script.environments:
        return record(records.SKIP, records.NOT_DECLARED)
    if missing := environment.missing_tools():
        _error(f"{records.MISSING_TOOL}：{'、'.join(missing)}")
        return record(records.FAIL, records.MISSING_TOOL)

    defined = cases.load(root, path)
    selected = _applicable(defined, environment.name, platform)
    if defined and not selected:
        # 沒有執行任何案例就 MUST NOT 算通過
        reason = f"{environment.name} 在 {platform} 沒有案例"
        raise ScriptError([Problem(cases.case_path(path), "cases", reason)])
    # 遠端桌面的本機工具只有用到 rdp 的案例需要
    if any(login.via == "rdp" for case in selected for login in case.logins):
        if missing := rdp.missing_tools():
            _error(f"{records.MISSING_TOOL}：{'、'.join(missing)}")
            return record(records.FAIL, records.MISSING_TOOL)

    env = {"PROVISION_TEST_ENVIRONMENT": environment.name, "PROVISION_TEST_PLATFORM": platform}
    attempts: list[tuple[str | None, str]] = []
    with tempfile.TemporaryDirectory(prefix="provision-stage-") as directory:
        stage = Path(directory)
        _build_stage(root, script, stage, any(case.setup for case in selected))
        if not defined:

            def steps(session: Session, deadline: Deadline) -> str:
                return _run_steps(session, script, env, deadline)

            attempts.append(_attempt(environment, platform, spec, stage, timeout, steps, _error))
        for case in selected:
            run = _CaseRun(script, case, env)
            # 沒有 nesting 時傳入的 spec 不變，建立環境的方式也不變
            wanted = {**spec, "nesting": True} if case.nesting else spec
            attempts.append(_attempt(environment, platform, wanted, stage, timeout, run.steps, run.report))
            reason = attempts[-1][1]
            result = records.FAIL if reason else records.PASS
            # 縮排以區別總結；同時執行多個實測時仍能辨認是哪一支
            _print_result(result, f"{path} {environment.name} {platform} {case.name}", reason, "  ")
    # 多個案例失敗時，紀錄第一個的原因
    reason = next((reason for _, reason in attempts if reason), "")
    images = [created for created, _ in attempts if created is not None]
    if images:
        image = images[0]
        if not _unchanged(root, path, before):
            reason = records.CONTENT_CHANGED
    return record(records.FAIL if reason else records.PASS, reason)


def main(args: argparse.Namespace, root: Path = ROOT, environment: Environment | None = None) -> int:
    try:
        scripts = load(root)
    except ScriptError as error:
        _error(str(error))
        return 1
    if unknown := [path for path in args.script if path not in scripts]:
        _error(f"錯誤：沒有這支腳本：{'、'.join(unknown)}")
        return 2
    selected = list(dict.fromkeys(args.script)) or list(scripts)
    if not selected:
        _error("錯誤：沒有任何腳本")
        return 1

    # 先確認全部前提，避免測到一半才停止
    specs = load_platforms(root)
    supported = supported_platforms(root)
    problems = [f"tools/platforms.json 沒有 {name}" for name in supported if name not in specs]
    for path in selected:
        platforms = [name for name in supported if name.startswith(f"{scripts[path].distro}-")]
        if not platforms:
            problems.append(f"{path} 沒有支援的系統版本")
        if not (root / "linux" / scripts[path].verify_path).is_file():
            problems.append(f"{path} 沒有驗證腳本")
        try:
            defined = cases.load(root, path)
        except ScriptError as error:
            problems += map(str, error.problems)
            continue
        if defined and args.environment in scripts[path].environments:
            problems += [
                f"{path} 在 {args.environment} {name} 沒有案例"
                for name in platforms
                if not _applicable(defined, args.environment, name)
            ]
    if problems:
        _error("\n".join(f"錯誤：{problem}" for problem in problems))
        return 1

    if environment is None:
        environment = environments.get(args.environment)
    failed = False
    for path in selected:
        for platform in supported:
            if not platform.startswith(f"{scripts[path].distro}-"):
                continue
            try:
                record = judge(root, scripts, path, platform, specs[platform], environment, args.timeout)
            except ScriptError as error:
                # 前面已檢查過，只有實測期間改動案例才會發生；沒有結果可以記錄，繼續測其他腳本
                _error(f"錯誤：{error}")
                failed = True
                continue
            records.write(root, record)
            failed |= record.result == records.FAIL
            _print_result(record.result, f"{path} {environment.name} {platform}", record.reason)
    return 1 if failed else 0
