"""tools/judge.py 的測試：以本機環境執行真正的 run.sh。"""

import argparse
import contextlib
import hashlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import judge, records, scripts
from tools.environments import CreateFailed, Deadline, RebootFailed, Timeout
from tools.environments.local import Local, LocalSession

UBUNTU = [name for name in scripts.supported_platforms(support.REPO) if name.startswith("ubuntu-")]
PLATFORM = "ubuntu-24.04"
IMAGE = "sha256:" + "b" * 64
ALL = "container system-container vm"
STATE = '"$PROVISION_SELFTEST_STATE"'

# runs 與 verifies 是次數，刻意不放進 state 行
RUN = f"printf x >>{STATE}/runs\necho 1 >{STATE}/value"
VERIFY = f'printf x >>{STATE}/verifies\necho 其他輸出\necho "state: value=$(cat {STATE}/value)"'


class RecordingSession(LocalSession):
    image = IMAGE

    def __init__(self, platform, owner):
        super().__init__(platform)
        self.owner = owner
        self.count = 0
        self.directory = Path(self.base).parent

    def copy(self, source, name, deadline):
        if self.owner.copy_error:
            raise self.owner.copy_error
        super().copy(source, name, deadline)

    def run(self, command, env, deadline):
        self.count += 1
        self.owner.commands.append((command, env))
        result = super().run(command, env, deadline)
        if self.owner.after_run:
            self.owner.after_run(self.count)
        return result

    def close(self):
        # 清除前留下狀態與送入的檔案，供測試核對
        state = self.directory / "state"
        self.owner.states.append({file.name: file.read_text() for file in state.iterdir()})
        files = Path(self.base)
        self.owner.files.append(
            {file.relative_to(files).as_posix(): file.stat().st_mode & 0o777 for file in files.rglob("*") if file.is_file()}
        )
        version = files / "set" / "VERSION"
        self.owner.version = version.read_text(encoding="utf-8") if version.exists() else None
        sums = files / "set" / "SHA256SUMS"
        self.owner.sums = sums.read_text(encoding="utf-8") if sums.exists() else None
        super().close()


class Recorder(Local):
    """記錄建立與清除，並可在指定的時點注入失敗。"""

    def __init__(self, name="container", missing=(), after_run=None, create_error=None, copy_error=None):
        super().__init__(name, missing)
        self.after_run = after_run
        self.create_error = create_error
        self.copy_error = copy_error
        self.created = []  # (系統版本, session)
        self.states = []  # 每次清除時的狀態
        self.files = []
        self.commands = []
        self.version = None

    def create(self, platform, spec, deadline):
        if self.create_error:
            raise self.create_error
        session = RecordingSession(platform, self)
        self.created.append((platform, session))
        return session


class CaseSession(RecordingSession):
    """另外記錄案例的步驟；登入與暫時映像以替身取代。"""

    def __init__(self, platform, owner):
        super().__init__(platform, owner)
        self.platform = platform

    def run(self, command, env, deadline):
        if stage := env.get("PROVISION_TEST_STAGE"):
            kind = next((kind for kind in ("setup", "verify") if command[-1].endswith(f".{kind}.sh")), "command")
            self.owner.events.append(f"{stage}:{kind}")
        return super().run(command, env, deadline)

    def run_script(self, command, env, deadline):
        self.owner.events.append("script")
        return super().run_script(command, env, deadline)

    def reboot(self, deadline):
        self.owner.events.append("reboot")
        if self.owner.reboot_error:
            raise self.owner.reboot_error

    def login(self, user, via, password, commands, deadline, **options):
        self.owner.events.append(f"login:{via}")
        self.owner.logins.append((user, via, password, commands))
        self.owner.options.append(options)
        return subprocess.CompletedProcess([], self.owner.login_code, f"登入輸出 {password}\n", "")

    @contextlib.contextmanager
    def clones(self, deadline):
        self.owner.events.append("clones")
        if self.owner.clone_error:
            raise self.owner.clone_error
        pair = []
        try:
            for _ in range(2):
                clone = CaseSession(self.platform, self.owner)
                pair.append(clone)
                self.owner.created.append((self.platform, clone))
                shutil.copytree(self.base, clone.base)
                shutil.copytree(self.directory / "state", clone.directory / "state", dirs_exist_ok=True)
            yield tuple(pair)
        finally:
            for clone in pair:
                clone.close()


class CaseRecorder(Recorder):
    def __init__(self, name="container", after_run=None):
        super().__init__(name, after_run=after_run)
        self.events = []
        self.logins = []
        self.options = []  # 每次登入的其他參數
        self.create_errors = []  # 依序用於每次建立；None 表示成功
        self.reboot_error = None
        self.login_code = 0
        self.clone_error = None
        self.specs = []

    def create(self, platform, spec, deadline):
        self.specs.append(spec)
        if self.create_errors and (error := self.create_errors.pop(0)):
            raise error
        session = CaseSession(platform, self)
        self.created.append((platform, session))
        return session


class JudgeCase(unittest.TestCase):
    """暫時的 repo 與共用的操作。"""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.linux = self.root / "linux"
        (self.linux / "ubuntu").mkdir(parents=True)
        shutil.copy(support.REPO / "linux" / "run.sh", self.linux / "run.sh")
        shutil.copytree(support.REPO / "linux" / "lib", self.linux / "lib")
        (self.root / "tools").mkdir()
        shutil.copy(support.REPO / "tools" / "platforms.json", self.root / "tools" / "platforms.json")
        self.out = self.err = ""

    def add(self, name="good", run=RUN, verify=VERIFY, environments=ALL):
        text = support.script(run).replace(f"environments {ALL}\n", f"environments {environments}\n")
        (self.linux / "ubuntu" / f"{name}.sh").write_text(text, encoding="utf-8")
        (self.linux / "ubuntu" / f"{name}.verify.sh").write_text(
            f"#!/usr/bin/env bash\nset -euo pipefail\n{verify}\n", encoding="utf-8"
        )

    def capture(self, function, *args):
        out, err = io.StringIO(), io.StringIO()
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                return function(*args)
        finally:
            self.out, self.err = out.getvalue(), err.getvalue()

    def judge(self, environment, name="good", timeout=None):
        """在一個系統版本判定，並確認建立過的環境都已清除。"""
        spec = scripts.load_platforms(self.root)[PLATFORM]
        try:
            return self.capture(
                judge.judge,
                self.root,
                scripts.load(self.root),
                f"ubuntu/{name}.sh",
                PLATFORM,
                spec,
                environment,
                timeout,
            )
        finally:
            self.assert_closed(environment)

    def main(self, environment, *selected, timeout=None):
        args = argparse.Namespace(environment=environment.name, script=list(selected), timeout=timeout)
        return self.capture(judge.main, args, self.root, environment)

    def assert_closed(self, environment):
        self.assertEqual(len(environment.states), len(environment.created))
        for _, session in environment.created:
            self.assertFalse(session.directory.exists())

    def assert_failed(self, record, reason, image=IMAGE):
        self.assertEqual((record.result, record.reason, record.image), (records.FAIL, reason, image))

    def record_files(self):
        return sorted(self.root.glob("records/**/*.json"))

    def assert_nothing_ran(self, code, *selected):
        environment = Recorder()
        self.assertEqual(self.main(environment, *selected), code)
        self.assertEqual((self.out, environment.created, self.record_files()), ("", [], []))
        self.assertNotEqual(self.err, "")


@support.posix_only
class JudgeTest(JudgeCase):
    # 通過

    def test_pass_on_every_platform(self):
        self.add()
        environment = Recorder()
        self.assertEqual(self.main(environment), 0, self.err)
        self.assertEqual(self.out, "".join(f"通過 ubuntu/good.sh container {name}\n" for name in UBUNTU))
        self.assertEqual([name for name, _ in environment.created], UBUNTU)
        # 每個系統版本都是全新環境，執行與驗證各兩次
        self.assertEqual(environment.states, [{"runs": "xx", "verifies": "xx", "value": "1\n"}] * len(UBUNTU))
        self.assert_closed(environment)
        fingerprint = scripts.fingerprint(self.root, scripts.load(self.root), "ubuntu/good.sh")
        for name in UBUNTU:
            record = records.read(self.root, "ubuntu/good.sh", "container", name)
            self.assertEqual(
                (record.result, record.reason, record.fingerprint, record.image),
                (records.PASS, "", fingerprint, IMAGE),
            )
        self.assertEqual(len(self.record_files()), len(UBUNTU))

    def test_steps_and_environment_variables(self):
        self.add()
        environment = Recorder("vm")
        self.assertEqual(self.judge(environment).result, records.PASS, self.err)
        base = environment.created[0][1].base
        run = (["sh", f"{base}/set/run.sh", "ubuntu/good.sh"], {})
        verify = (
            ["bash", f"{base}/verify/ubuntu/good.verify.sh"],
            {"PROVISION_TEST_ENVIRONMENT": "vm", "PROVISION_TEST_PLATFORM": PLATFORM},
        )
        self.assertEqual(environment.commands, [run, verify, run, verify])

    def test_set_has_download_structure(self):
        self.add()
        self.add("other")
        (self.linux / "alpine").mkdir()
        (self.linux / "alpine" / "elsewhere.sh").write_text(support.script(RUN), encoding="utf-8")
        (self.linux / "ubuntu" / "index.tsv").write_text("path\n", encoding="utf-8")
        environment = Recorder()
        self.assertEqual(self.judge(environment).result, records.PASS, self.err)
        files = environment.files[0]
        expected = {f"set/{name}" for name in scripts.published_files(self.root, "ubuntu")}
        expected |= {"set/VERSION", "set/SHA256SUMS", "verify/ubuntu/good.verify.sh"}
        self.assertEqual(set(files), expected)
        self.assertEqual({mode & 0o100 for name, mode in files.items() if name.endswith(".sh")}, {0o100})
        self.assertEqual(environment.version, "0.0.0-dev\n指定\n")
        digest = hashlib.sha256(environment.version.encode()).hexdigest()
        self.assertIn(f"{digest}  VERSION", environment.sums.splitlines())

    def test_chained_script(self):
        self.add("base")
        self.add("chain", run=f"provision_run ubuntu/base.sh\necho 2 >{STATE}/value")
        environment = Recorder()
        self.assertEqual(self.judge(environment, "chain").result, records.PASS, self.err)
        self.assertEqual(environment.states, [{"runs": "xx", "verifies": "xx", "value": "2\n"}])

    # 略過

    def test_undeclared_is_skipped_before_tools(self):
        self.add(environments="container")
        environment = Recorder("vm", missing=("qemu-img",))
        self.assertEqual(self.main(environment), 0, self.err)
        self.assertEqual(
            self.out, "".join(f"略過 ubuntu/good.sh vm {name}：{records.NOT_DECLARED}\n" for name in UBUNTU)
        )
        self.assertEqual(environment.created, [])
        record = records.read(self.root, "ubuntu/good.sh", "vm", PLATFORM)
        self.assertEqual((record.result, record.reason, record.image), (records.SKIP, records.NOT_DECLARED, ""))

    # 失敗

    def test_missing_tool(self):
        self.add()
        environment = Recorder(missing=("podman", "other-tool"))
        self.assert_failed(self.judge(environment), records.MISSING_TOOL, "")
        self.assertEqual(environment.created, [])
        self.assertIn("podman、other-tool", self.err)

    def test_create_failed(self):
        self.add()
        environment = Recorder(create_error=CreateFailed("映像無法取得"))
        self.assert_failed(self.judge(environment), records.CREATE_FAILED, "")
        self.assertIn("映像無法取得", self.err)

    def test_copy_failed(self):
        self.add()
        environment = Recorder(copy_error=CreateFailed("無法複製"))
        self.assert_failed(self.judge(environment), records.CREATE_FAILED)
        self.assertEqual(len(environment.created), 1)

    def test_step_failures(self):
        second_run = f"[[ ! -e {STATE}/runs ]] || {{ echo 詳細 >&2; exit 1; }}\n{RUN}"
        second_verify = f"[[ ! -e {STATE}/verifies ]] || {{ echo 詳細 >&2; exit 1; }}\n{VERIFY}"
        fail = "echo 詳細 >&2\nexit 1"
        cases = {
            records.FIRST_RUN_FAILED: (fail, VERIFY, 1),
            records.FIRST_VERIFY_FAILED: (RUN, fail, 2),
            records.SECOND_RUN_FAILED: (second_run, VERIFY, 3),
            records.SECOND_VERIFY_FAILED: (RUN, second_verify, 4),
        }
        for reason, (run, verify, steps) in cases.items():
            with self.subTest(reason):
                self.add(run=run, verify=verify)
                environment = Recorder()
                self.assert_failed(self.judge(environment), reason)
                self.assertEqual(len(environment.commands), steps)
                self.assertIn(reason, self.err)
                self.assertIn("詳細", self.err)

    def test_state_problems(self):
        cases = {
            "沒有 state 行": ("echo 'xstate: a=1'", records.NO_STATE),
            "只有第一次有": (f"[[ -e {STATE}/seen ]] || echo 'state: a=1'\ntouch {STATE}/seen", records.NO_STATE),
            "狀態改變": (f'echo "state: runs=$(wc -c <{STATE}/runs)"', records.STATE_CHANGED),
        }
        for name, (verify, reason) in cases.items():
            with self.subTest(name):
                self.add(verify=verify)
                self.assert_failed(self.judge(Recorder()), reason)

    def test_timeout(self):
        self.add(run="sleep 30")
        environment = Recorder()
        started = time.monotonic()
        self.assert_failed(self.judge(environment, timeout=1), records.TIMEOUT)
        self.assertLess(time.monotonic() - started, 15)
        self.assertEqual(len(environment.created), 1)

    def test_timeout_while_creating(self):
        self.add()
        self.assert_failed(self.judge(Recorder(create_error=Timeout())), records.TIMEOUT, "")

    def test_timeout_argument_reaches_every_test(self):
        self.add(run="sleep 30")
        (self.linux / "run.sh").write_text(
            (self.linux / "run.sh")
            .read_text(encoding="utf-8")
            .replace(" ".join(UBUNTU), PLATFORM),
            encoding="utf-8",
        )
        self.assertEqual(self.main(Recorder(), timeout=1), 1)
        self.assertEqual(self.out, f"失敗 ubuntu/good.sh container {PLATFORM}：{records.TIMEOUT}\n")

    def test_content_changed(self):
        def append(name):
            with (self.linux / name).open("a", encoding="utf-8") as file:
                file.write("# 改變\n")

        script = self.linux / "ubuntu" / "good.sh"
        cases = {
            "腳本": lambda: append("ubuntu/good.sh"),
            "串接的腳本": lambda: append("ubuntu/base.sh"),
            "共用函式": lambda: append("lib/common.sh"),
            "驗證腳本不見": lambda: (self.linux / "ubuntu" / "good.verify.sh").unlink(),
            "宣告無效": lambda: script.write_text("壞掉\n", encoding="utf-8"),
        }
        for name, change in cases.items():
            with self.subTest(name):
                self.add("base")
                self.add(run="provision_run ubuntu/base.sh")
                before = scripts.fingerprint(self.root, scripts.load(self.root), "ubuntu/good.sh")
                environment = Recorder(after_run=lambda count, change=change: change() if count == 4 else None)
                record = self.judge(environment)
                self.assert_failed(record, records.CONTENT_CHANGED)
                self.assertEqual(record.fingerprint, before)

    def test_content_changed_takes_precedence_over_failure(self):
        self.add(run="exit 1")
        environment = Recorder(after_run=lambda _: self.add(run="exit 2"))
        self.assert_failed(self.judge(environment), records.CONTENT_CHANGED)

    def test_interrupt_closes_session(self):
        self.add()

        def interrupt(_):
            raise KeyboardInterrupt

        environment = Recorder(after_run=interrupt)
        with self.assertRaises(KeyboardInterrupt):
            self.judge(environment)
        self.assertEqual(len(environment.created), 1)

    # 命令

    def test_failure_does_not_stop_other_scripts(self):
        self.add("bad", run="echo 機密輸出\nexit 1")
        self.add("good")
        self.assertEqual(self.main(Recorder()), 1)
        self.assertEqual(
            self.out,
            "".join(f"失敗 ubuntu/bad.sh container {name}：{records.FIRST_RUN_FAILED}\n" for name in UBUNTU)
            + "".join(f"通過 ubuntu/good.sh container {name}\n" for name in UBUNTU),
        )
        self.assertIn("機密輸出", self.err)
        self.assertEqual(len(self.record_files()), 2 * len(UBUNTU))
        for file in self.record_files():
            self.assertNotIn("機密輸出", file.read_text(encoding="utf-8"))

    def test_script_filter(self):
        self.add("one")
        self.add("two")
        self.assertEqual(self.main(Recorder(), "ubuntu/two.sh", "ubuntu/two.sh"), 0, self.err)
        self.assertEqual(self.out, "".join(f"通過 ubuntu/two.sh container {name}\n" for name in UBUNTU))
        self.assertEqual({file.parent.name for file in self.record_files()}, {"two"})

    def test_unknown_script(self):
        self.add()
        self.assert_nothing_ran(2, "ubuntu/good.sh", "ubuntu/nothing.sh")
        self.assertIn("ubuntu/nothing.sh", self.err)

    def test_no_scripts(self):
        self.assert_nothing_ran(1)

    def test_bad_declaration(self):
        self.add(environments="somewhere")
        self.assert_nothing_ran(1)

    def test_missing_verify_script(self):
        self.add()
        (self.linux / "ubuntu" / "good.verify.sh").unlink()
        self.assert_nothing_ran(1)

    def test_no_supported_platform(self):
        self.add()
        run = self.linux / "run.sh"
        run.write_text(run.read_text(encoding="utf-8").replace(" ".join(UBUNTU), ""), encoding="utf-8")
        self.assert_nothing_ran(1)


def case(name="basic", environments=("container",), **fields):
    return {"name": name, "environments": list(environments), **fields}


SECRET = {"PROVISION_PASSWORD": {"random": True}}
# 留下受測腳本收到的值，供測試核對；MUST NOT 印出
KEEP_SECRET = f'printf %s "$PROVISION_PASSWORD" >{STATE}/password'
LOGINS = [
    {"name": "tty", "user": "bigred", "via": "console", "password": "PROVISION_PASSWORD", "commands": ["id"]},
    {"name": "public", "user": "bigred", "via": "console", "password": {"literal": "bigred"}, "commands": []},
    {"name": "key", "user": "bigred", "via": "ssh", "commands": ["true"]},
]
RANDOM_KEY = ["sh", "-c", 'od -An -N8 -tx1 /dev/urandom | tr -d " \\n" >"$PROVISION_SELFTEST_STATE/key"']


@support.posix_only
class CasesTest(JudgeCase):
    def add_cases(self, *items, setup=None, name="good"):
        directory = self.root / "cases" / "linux" / "ubuntu"
        directory.mkdir(parents=True, exist_ok=True)
        text = json.dumps({"schema": 1, "cases": items}, ensure_ascii=False)
        (directory / f"{name}.json").write_text(text, encoding="utf-8")
        if setup is not None:
            (directory / f"{name}.setup.sh").write_text(
                f"#!/usr/bin/env bash\nset -euo pipefail\n{setup}\n", encoding="utf-8"
            )

    def assert_pass(self, environment, **options):
        record = self.judge(environment, **options)
        self.assertEqual((record.result, record.reason), (records.PASS, ""), self.err)
        return record

    # US5-1

    def test_same_script_skips_in_container_and_runs_in_vm(self):
        self.add(
            run='if [[ "$PROVISION_MODE" == none ]]; then\n  provision_skip 沒有服務管理程式\n'
            f"else\n  echo active >{STATE}/service\nfi",
            verify='case "$PROVISION_TEST_ENVIRONMENT" in\n'
            f'container) grep -q "^略過：" "$PROVISION_TEST_OUTPUT/run-1.txt"; [[ ! -e {STATE}/service ]] ;;\n'
            f"vm) [[ $(cat {STATE}/service) == active ]] ;;\n"
            'esac\necho "state: checked=1"',
        )
        self.add_cases(
            case("skipped", env={"PROVISION_MODE": "none"}),
            case("active", ["vm"], env={"PROVISION_MODE": "vm"}),
        )
        self.assert_pass(CaseRecorder("container"))
        self.assertIn(f"  通過 ubuntu/good.sh container {PLATFORM} skipped\n", self.out)
        self.assert_pass(CaseRecorder("vm"))
        self.assertIn(f"  通過 ubuntu/good.sh vm {PLATFORM} active\n", self.out)
        # VM 內略過就是失敗
        self.add_cases(case("skipped", ["vm"], env={"PROVISION_MODE": "none"}))
        self.assert_failed(self.judge(CaseRecorder("vm")), records.FIRST_VERIFY_FAILED)

    # US5-2

    def test_one_failed_case_fails_but_all_cases_run(self):
        self.add(run=f'[[ -z "${{PROVISION_BAD:-}}" ]] || exit 1\n{RUN}')
        self.add_cases(case("one"), case("bad", env={"PROVISION_BAD": "1"}), case("two"))
        environment = CaseRecorder()
        self.assertEqual(self.main(environment), 1)
        expected = ""
        for name in UBUNTU:
            prefix = f"ubuntu/good.sh container {name}"
            expected += f"  通過 {prefix} one\n  失敗 {prefix} bad：{records.FIRST_RUN_FAILED}\n  通過 {prefix} two\n"
            expected += f"失敗 {prefix}：{records.FIRST_RUN_FAILED}\n"
        self.assertEqual(self.out, expected)
        # 每個案例都是全新的環境
        passed = {"runs": "xx", "verifies": "xx", "value": "1\n"}
        self.assertEqual(environment.states, [passed, {}, passed] * len(UBUNTU))
        self.assert_closed(environment)
        self.assertEqual(len(self.record_files()), len(UBUNTU))
        self.assertEqual(
            records.read(self.root, "ubuntu/good.sh", "container", PLATFORM).reason, records.FIRST_RUN_FAILED
        )

    def test_all_cases_pass(self):
        self.add()
        self.add_cases(case("one"), case("two"))
        self.assertEqual(self.main(CaseRecorder()), 0, self.err)
        self.assertEqual(self.err, "")
        record = records.read(self.root, "ubuntu/good.sh", "container", PLATFORM)
        self.assertEqual((record.result, record.image), (records.PASS, IMAGE))

    def test_first_failed_case_decides_reason(self):
        self.add(run="exit 1")
        self.add_cases(case("one", setup=True), case("two"), setup="exit 1")
        self.assert_failed(self.judge(CaseRecorder()), records.SETUP_FAILED)
        self.assertIn(f"two：{records.FIRST_RUN_FAILED}\n", self.out)

    # 流程

    def test_flow_and_variables(self):
        self.add("base", run=f"echo base >{STATE}/base")
        self.add(
            # 受測腳本收不到實測的變數
            run=f"if env | grep '^PROVISION_TEST_'; then exit 1; fi\n{RUN}\necho 一\necho 二 >&2\necho 三",
            verify=f"[[ $(cat {STATE}/base) == base ]]\n"
            '[[ $(stat -c %a "$PROVISION_TEST_OUTPUT") == 700 ]]\n'
            '[[ $(tail -n 3 "$PROVISION_TEST_OUTPUT/run-1.txt") == $\'一\\n二\\n三\' ]]\n'
            'if [[ "$PROVISION_TEST_STAGE" == login ]]; then\n'
            '  grep -qF "$PROVISION_PASSWORD" "$PROVISION_TEST_OUTPUT/login-tty.txt"\nfi\n'
            f"{VERIFY}",
        )
        self.add_cases(
            case("full", ["vm"], setup=True, reboot=True, env=SECRET, logins=LOGINS),
            setup=f'[[ -n "$PROVISION_PASSWORD" ]]\nsh "$PROVISION_TEST_SET/run.sh" ubuntu/base.sh',
        )
        environment = CaseRecorder("vm")
        self.assert_pass(environment)
        self.assertEqual(
            environment.events,
            ["setup:setup", "script", "run:verify", "script", "run:verify", "reboot", "reboot:verify"]
            + ["login:console", "login:console", "login:ssh", "login:verify"],
        )
        base = environment.created[0][1].base
        stages = []
        for _, env in environment.commands:
            if env:
                stages.append(env["PROVISION_TEST_STAGE"])
                self.assertEqual(
                    env,
                    {
                        "PROVISION_TEST_ENVIRONMENT": "vm",
                        "PROVISION_TEST_PLATFORM": PLATFORM,
                        "PROVISION_TEST_CASE": "full",
                        "PROVISION_TEST_STAGE": stages[-1],
                        "PROVISION_TEST_SET": f"{base}/set",
                        "PROVISION_TEST_OUTPUT": f"{base}/output",
                    },
                )
        self.assertEqual(stages, ["setup", "run", "run", "reboot", "login"])
        files = environment.files[0]
        private = [name for name in files if name == "case.env" or name.startswith("output/")]
        outputs = [f"output/{name}.txt" for name in ("login-key", "login-public", "login-tty", "run-1", "run-2")]
        self.assertEqual(sorted(private), ["case.env", *outputs])
        self.assertEqual({files[name] for name in private}, {0o600})
        self.assertFalse([name for name in files if name.startswith("set/") and "setup" in name])
        password = environment.logins[0][2]
        self.assertRegex(password, r"\A[0-9a-f]{24}\Z")
        self.assertEqual(
            environment.logins,
            [
                ("bigred", "console", password, ["id"]),
                ("bigred", "console", "bigred", []),
                ("bigred", "ssh", None, ["true"]),
            ],
        )

    def test_values(self):
        text = "it's \"$HOME\" `id` $(id)\n第二行 \\"
        check = f'printf %s "$PROVISION_TEXT" >{STATE}/text'
        self.add(
            run=f"{check}\n{KEEP_SECRET}",
            verify=f'[[ "$PROVISION_PASSWORD" == "$(cat {STATE}/password)" ]]\necho "state: a=1"',
        )
        values = {**SECRET, "PROVISION_TEXT": text}
        self.add_cases(case("one", env=values), case("two", env=values))
        environment = CaseRecorder()
        self.assert_pass(environment)
        self.assertEqual([state["text"] for state in environment.states], [text, text])
        first, second = (state["password"] for state in environment.states)
        self.assertNotEqual(first, second)
        for password in (first, second):
            self.assertRegex(password, r"\A[0-9a-f]{24}\Z")
            self.assertNotIn(password, repr(environment.commands) + self.out + self.err)
        self.assertNotIn("第二行", repr(environment.commands))

    def test_random_value_is_redacted(self):
        leak = 'echo "密碼 $PROVISION_PASSWORD"\necho "錯誤 $PROVISION_PASSWORD" >&2\nexit 1'
        reasons = {
            "setup": records.SETUP_FAILED,
            "run": records.FIRST_RUN_FAILED,
            "verify": records.FIRST_VERIFY_FAILED,
            "login": records.LOGIN_FAILED,
        }
        for step, reason in reasons.items():
            with self.subTest(step):
                self.add(run=leak if step == "run" else RUN, verify=leak if step == "verify" else VERIFY)
                self.add_cases(
                    case(setup=True, env=SECRET, logins=LOGINS),
                    setup=f"{KEEP_SECRET}\n{leak if step == 'setup' else ''}",
                )
                environment = CaseRecorder()
                environment.login_code = 1
                self.assert_failed(self.judge(environment), reason)
                password = environment.states[0]["password"]
                self.assertEqual(len(password), 24)
                self.assertNotIn(password, repr(environment.commands) + self.out + self.err)
                self.assertIn("***", self.err)

    def test_umask_does_not_reach_script(self):
        self.addCleanup(os.umask, os.umask(0o022))
        self.add(run=f"umask >{STATE}/umask", verify=f'echo "state: mode=$(stat -c %a {STATE}/umask)"')
        self.add_cases(case())
        environment = CaseRecorder()
        self.assert_pass(environment)
        self.assertEqual(int(environment.states[0]["umask"], 8), 0o022)

    def test_platforms(self):
        self.add()
        other = next(name for name in UBUNTU if name != PLATFORM)
        self.add_cases(case("everywhere"), case("other", platforms=[other]))
        environment = CaseRecorder()
        self.assertEqual(self.main(environment), 0, self.err)
        expected = [name for name in UBUNTU for _ in range(2 if name == other else 1)]
        self.assertEqual([name for name, _ in environment.created], expected)
        self.assertEqual(self.out.count(" other\n"), 1)

    def test_nesting(self):
        self.add()
        self.add_cases(
            case("plain", ["system-container"]),
            case("nested", ["system-container"], nesting=True),
            case("last", ["system-container"], nesting=False),
        )
        environment = CaseRecorder("system-container")
        self.assert_pass(environment)
        spec = scripts.load_platforms(self.root)[PLATFORM]
        self.assertEqual(environment.specs, [spec, {**spec, "nesting": True}, spec])

    def test_timeout_is_per_case(self):
        self.add(run=f'[[ -z "${{PROVISION_SLOW:-}}" ]] || sleep 30\n{RUN}')
        self.add_cases(case("slow", env={"PROVISION_SLOW": "1"}), case("fast"))
        started = time.monotonic()
        with mock.patch.object(judge, "Deadline", side_effect=[Deadline(1), Deadline(60)]) as deadline:
            self.assert_failed(self.judge(CaseRecorder(), timeout=7), records.TIMEOUT)
        self.assertEqual(deadline.call_args_list, [mock.call(7), mock.call(7)])
        self.assertLess(time.monotonic() - started, 15)
        self.assertIn(f"slow：{records.TIMEOUT}\n", self.out)
        self.assertIn(f"  通過 ubuntu/good.sh container {PLATFORM} fast\n", self.out)

    # 失敗的原因

    def test_create_failed_continues(self):
        self.add()
        self.add_cases(case("one"), case("two"))
        environment = CaseRecorder()
        environment.create_errors = [CreateFailed("映像無法取得")]
        self.assert_failed(self.judge(environment), records.CREATE_FAILED)
        self.assertIn("映像無法取得", self.err)
        self.assertIn(" two\n", self.out)

    def test_expected_failure(self):
        seen = f"{STATE}/seen"
        second = f"[[ ! -e {seen} ]] || exit %d\ntouch {seen}\nexit 1"
        runs = {
            "exit 1": "",
            "exit 0": records.UNEXPECTED_SUCCESS,
            # 入口的錯誤不是腳本拒絕執行
            "exit 3": records.FIRST_RUN_FAILED,
            second % 0: records.UNEXPECTED_SUCCESS,
            second % 4: records.SECOND_RUN_FAILED,
        }
        self.add_cases(case(expect="failure"))
        for run, reason in runs.items():
            with self.subTest(run):
                self.add(run=f"echo 詳細\n{run}", verify='echo "state: a=1"')
                environment = CaseRecorder()
                if reason:
                    self.assert_failed(self.judge(environment), reason)
                    self.assertIn("詳細", self.err)
                else:
                    self.assert_pass(environment)
                    self.assertEqual(environment.events, ["script", "run:verify"] * 2)
                    self.assertEqual(self.err, "")

    def test_step_failures(self):
        def at(stage):
            return f'[[ "$PROVISION_TEST_STAGE" != {stage} ]] || exit 1\n{VERIFY}'

        second_run = f"[[ ! -e {STATE}/runs ]] || exit 1\n{RUN}"
        second_verify = f"[[ ! -e {STATE}/verifies ]] || exit 1\n{VERIFY}"
        silent = '[[ "$PROVISION_TEST_STAGE" == login ]] || echo "state: a=1"'
        cases = (
            (second_run, VERIFY, {}, records.SECOND_RUN_FAILED),
            (RUN, second_verify, {}, records.SECOND_VERIFY_FAILED),
            (RUN, VERIFY, {"reboot_error": RebootFailed("沒有回應")}, records.REBOOT_FAILED),
            (RUN, VERIFY, {"reboot_error": Timeout()}, records.TIMEOUT),
            (RUN, at("reboot"), {}, records.REBOOT_VERIFY_FAILED),
            (RUN, VERIFY, {"login_code": 1}, records.LOGIN_FAILED),
            (RUN, at("login"), {}, records.LOGIN_FAILED),
            (RUN, "true", {}, records.NO_STATE),
            (RUN, silent, {}, records.NO_STATE),
            (RUN, 'echo "state: stage=$PROVISION_TEST_STAGE"', {}, records.STATE_CHANGED),
        )
        self.add_cases(case(environments=["vm"], reboot=True, env=SECRET, logins=LOGINS))
        for number, (run, verify, options, reason) in enumerate(cases):
            with self.subTest(number=number, reason=reason):
                self.add(run=run, verify=verify)
                environment = CaseRecorder("vm")
                for name, value in options.items():
                    setattr(environment, name, value)
                self.assert_failed(self.judge(environment), reason)
                if reason != records.TIMEOUT:
                    self.assertIn(reason, self.err)

    # 遠端桌面

    def rdp_login(self, name, **fields):
        login = {"name": name, "user": "bigred", "via": "rdp", "password": "PROVISION_PASSWORD", "commands": ["id"]}
        return login | fields

    def test_rdp_keys(self):
        self.add()
        logins = [self.rdp_login("typed", input=["ctrl+space", "Return"]), self.rdp_login("plain"), LOGINS[2]]
        self.add_cases(case(environments=["vm"], env=SECRET, logins=logins))
        environment = CaseRecorder("vm")
        with mock.patch.object(judge.rdp, "missing_tools", return_value=[]) as missing:
            self.assert_pass(environment)
        missing.assert_called_once_with()
        self.assertEqual(environment.options, [{"keys": ["ctrl+space", "Return"]}, {"keys": None}, {}])

    def test_without_rdp_does_not_check_client(self):
        self.add()
        # 別的環境的案例用 rdp 不影響這個環境
        self.add_cases(
            case("other", ["vm"], env=SECRET, logins=[self.rdp_login("rdp")]),
            case("here", ["system-container"], env=SECRET, logins=LOGINS),
        )
        environment = CaseRecorder("system-container")
        with mock.patch.object(judge.rdp, "missing_tools", return_value=["xdotool"]) as missing:
            self.assert_pass(environment)
        missing.assert_not_called()
        self.assertEqual(environment.options, [{}] * len(LOGINS))

    def test_rdp_missing_tools(self):
        self.add()
        self.add_cases(
            case("plain", ["vm"]),
            case("rdp", ["vm"], env=SECRET, logins=[self.rdp_login("rdp")]),
        )
        environment = CaseRecorder("vm")
        with mock.patch.object(judge.rdp, "missing_tools", return_value=["xfreerdp3", "xdotool"]):
            self.assert_failed(self.judge(environment), records.MISSING_TOOL, "")
        self.assertEqual(environment.created, [])
        self.assertIn(f"{records.MISSING_TOOL}：xfreerdp3、xdotool", self.err)

    # 比較映像

    def image_verify(self, body):
        return f'if [[ "$PROVISION_TEST_STAGE" == image ]]; then\n{body}\nexit 0\nfi\n{VERIFY}'

    def test_compare_image(self):
        self.add(verify=self.image_verify(f'echo "differs: key=$(cat {STATE}/key)"'))
        self.add_cases(case(compare_image=RANDOM_KEY))
        environment = CaseRecorder()
        self.assert_pass(environment)
        self.assertEqual(
            environment.events,
            ["script", "run:verify"] * 2 + ["clones"] + ["image:command", "image:verify"] * 2,
        )
        # 兩個複本使用自己的目錄
        bases = [session.base for _, session in environment.created]
        sets = [env["PROVISION_TEST_SET"] for _, env in environment.commands if "image" in env.values()]
        self.assertEqual(sets, [f"{base}/set" for base in bases[1:] for _ in range(2)])

    def test_compare_image_failures(self):
        key = f"$(cat {STATE}/key)"
        differs = f'echo "differs: key={key}"'
        fixed = ["sh", "-c", 'echo same-value >"$PROVISION_SELFTEST_STATE/key"']
        cases = {
            "值相同": (fixed, differs),
            "其中一個相同": (RANDOM_KEY, f"{differs}\necho 'differs: other=same-value'"),
            "沒有 differs 行": (RANDOM_KEY, "true"),
            "名稱不同": (RANDOM_KEY, f'echo "differs: {key}=1"'),
            "名稱重複": (RANDOM_KEY, f"{differs}\n{differs}"),
            "空的值": (RANDOM_KEY, "echo 'differs: key='"),
            "沒有等號": (RANDOM_KEY, f'echo "differs: {key}"'),
            "命令失敗": (["sh", "-c", "exit 1"], differs),
            "驗證失敗": (fixed, f"{differs}\nexit 1"),
        }
        for name, (command, body) in cases.items():
            with self.subTest(name):
                self.add(verify=self.image_verify(body))
                self.add_cases(case(compare_image=command))
                environment = CaseRecorder()
                self.assert_failed(self.judge(environment), records.IMAGE_COMPARE_FAILED)
                self.assertIn(records.IMAGE_COMPARE_FAILED, self.err)
                self.assertNotIn("same-value", self.err)
                for state in environment.states:
                    if state.get("key"):
                        self.assertNotIn(state["key"].strip(), self.err)

    def test_clones_failed(self):
        self.add()
        self.add_cases(case(compare_image=RANDOM_KEY))
        for error, reason in (
            (CreateFailed("無法存成映像"), records.IMAGE_COMPARE_FAILED),
            (Timeout(), records.TIMEOUT),
        ):
            with self.subTest(reason):
                environment = CaseRecorder()
                environment.clone_error = error
                self.assert_failed(self.judge(environment), reason)

    # 前提

    def test_no_applicable_case(self):
        self.add()
        self.add_cases(case(platforms=[next(name for name in UBUNTU if name != PLATFORM)]))
        self.assert_nothing_ran(1)
        self.assertIn(f"ubuntu/good.sh 在 container {PLATFORM} 沒有案例", self.err)
        environment = CaseRecorder()
        with self.assertRaises(scripts.ScriptError):
            self.judge(environment)
        self.assertEqual(environment.created, [])

    def test_invalid_cases(self):
        self.add()
        self.add_cases(case(unknown=1))
        self.assert_nothing_ran(1)
        self.assertIn("cases/linux/ubuntu/good.json", self.err)

    def test_undeclared_environment_is_skipped(self):
        self.add(environments="container")
        self.add_cases(case())
        self.assertEqual(self.main(CaseRecorder("vm")), 0, self.err)
        self.assertEqual(
            self.out, "".join(f"略過 ubuntu/good.sh vm {name}：{records.NOT_DECLARED}\n" for name in UBUNTU)
        )

    def test_changed_case_file(self):
        self.add()
        self.add_cases(case())
        environment = CaseRecorder(after_run=lambda _: self.add_cases(case(), case("added")))
        self.assert_failed(self.judge(environment), records.CONTENT_CHANGED)


if __name__ == "__main__":
    unittest.main()
