"""一層實測的判定（data-model.md「結果的決定」、research.md R11）。

三層實測與自我檢查共用這份判定，環境的差異都在 tools/environments/。
"""

import argparse
import sys
import tempfile
from pathlib import Path

from tools import environments, records
from tools.environments import CreateFailed, Deadline, Environment, Session, Timeout
from tools.scripts import (
    ROOT,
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


def _error(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def _build_stage(root: Path, script: Script, stage: Path) -> None:
    """組成 set/（與下載的整組相同結構）與 verify/（只有這支腳本的驗證腳本）。"""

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


def _run_steps(session: Session, script: Script, env: dict[str, str], deadline: Deadline) -> str:
    """執行與驗證各兩次；回傳失敗的原因，通過時為空字串。"""
    run = ["sh", f"{session.base}/set/run.sh", script.path]
    verify = ["bash", f"{session.base}/verify/{script.verify_path}"]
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
            states.append([line for line in result.stdout.splitlines() if line.startswith(STATE_PREFIX)])
    first, second = states
    if not first or not second:
        return records.NO_STATE
    if first != second:
        _error("\n".join([f"{script.path}：{records.STATE_CHANGED}", "第 1 次：", *first, "第 2 次：", *second]))
        return records.STATE_CHANGED
    return ""


def _unchanged(root: Path, path: str, before: str) -> bool:
    """重新讀取腳本並比對指紋；已經無法讀取也算改變。"""
    try:
        return fingerprint(root, load(root), path) == before
    except (ScriptError, OSError):
        return False


def judge(
    root: Path,
    scripts: dict[str, Script],
    path: str,
    platform: str,
    spec: dict,
    environment: Environment,
    timeout: float | None = None,
) -> records.Record:
    """在一個系統版本的全新環境實測一支腳本；不寫入紀錄。"""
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

    env = {"PROVISION_TEST_ENVIRONMENT": environment.name, "PROVISION_TEST_PLATFORM": platform}
    created = False
    with tempfile.TemporaryDirectory(prefix="provision-stage-") as directory:
        stage = Path(directory)
        _build_stage(root, script, stage)
        deadline = Deadline(environment.default_timeout if timeout is None else timeout)
        try:
            with environment.create(platform, spec, deadline) as session:
                created = True
                image = session.image
                session.copy(stage / "set", "set", deadline)
                session.copy(stage / "verify", "verify", deadline)
                reason = _run_steps(session, script, env, deadline)
        except CreateFailed as error:
            _error(f"{records.CREATE_FAILED}：{error}")
            reason = records.CREATE_FAILED
        except Timeout:
            reason = records.TIMEOUT
    if created and not _unchanged(root, path, before):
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
        if not any(name.startswith(f"{scripts[path].distro}-") for name in supported):
            problems.append(f"{path} 沒有支援的系統版本")
        if not (root / "linux" / scripts[path].verify_path).is_file():
            problems.append(f"{path} 沒有驗證腳本")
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
            record = judge(root, scripts, path, platform, specs[platform], environment, args.timeout)
            records.write(root, record)
            failed |= record.result == records.FAIL
            reason = f"：{record.reason}" if record.reason else ""
            print(f"{records.LABELS[record.result]} {path} {environment.name} {platform}{reason}", flush=True)
    return 1 if failed else 0
