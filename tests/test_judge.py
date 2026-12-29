"""tools/judge.py 的測試：以本機環境執行真正的 run.sh。"""

import argparse
import contextlib
import hashlib
import io
import shutil
import tempfile
import time
import unittest
from pathlib import Path

from tests import support
from tools import judge, records, scripts
from tools.environments import CreateFailed, Timeout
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


@support.posix_only
class JudgeTest(unittest.TestCase):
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

    def assert_nothing_ran(self, code, *selected):
        environment = Recorder()
        self.assertEqual(self.main(environment, *selected), code)
        self.assertEqual((self.out, environment.created, self.record_files()), ("", [], []))
        self.assertNotEqual(self.err, "")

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


if __name__ == "__main__":
    unittest.main()
