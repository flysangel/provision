"""tools/windows_judge.py 的測試：以假的工作階段執行流程，不需要 VM。"""

import argparse
import contextlib
import io
import json
import sys
import tempfile
import types
import unittest
from collections import Counter
from pathlib import Path
from unittest import mock

from tools import records, windows_judge, windows_scripts
from tools.environments import CreateFailed, RebootFailed, Timeout
from tools.scripts import ROOT, ScriptError

FIRST, SECOND = "windows-server-2025", "windows-11-24h2"
IMAGE = "b" * 64
FAIL = (1, "詳細輸出\n")
CHANGED = (0, "state: value=changed\n")
SILENT = (0, "xstate: value=1\n")
NOT_SKIPPED = (0, "成功：已還原\n")
PASSWORD = "Fake-Test-Value"
ALICE, BOB = ("alice", True), ("bob", True)
ALICE_OFF, BOB_OFF = ("alice", False), ("bob", False)


class FakeClock:
    """取代 windows_judge 的 time；sleep 只把時間往前。"""

    def __init__(self):
        self.now = 1000

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


class FakeSession:
    """只有一個值的系統。

    每個動作依種類編號（例如 apply2 是第 2 次套用）並記入 events；faults 以編號指定要注入的結果：
    例外會丟出，函式會先執行再照常進行，其他值直接當成結果。
    遠端工作階段依 machine.timeline：每次 connect 之後第幾秒起是哪些。
    """

    test_password = PASSWORD

    def __init__(self, machine, stage, faults):
        self.machine = machine
        self.stage = stage
        self.faults = faults
        self.events = []
        self.runs = []
        self.options = []  # 每次 run 另外傳入的參數
        self.connected = []
        self.connected_at = 0
        self.closed = False
        self.counts = Counter()
        self.value = "old"
        self.applied = False
        self.record = None

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def close(self):
        self.closed = True

    def _do(self, kind, action):
        self.counts[kind] += 1
        label = f"{kind}{self.counts[kind]}"
        self.events.append(label)
        fault = self.faults.get(label)
        if isinstance(fault, BaseException):
            raise fault
        if callable(fault):
            fault()
            fault = None
        return action() if fault is None else fault

    def run(self, path, args, via="serial", **options):
        self.runs.append((path, args, via))
        self.options.append(options)
        if not (self.stage / path).is_file():
            raise AssertionError(f"stage 沒有 {path}")
        kind = args[0] if args and args[0] in ("apply", "restore") else path.split(".")[-2]
        return self._do(kind, lambda: getattr(self, f"_{kind}", self._step)(args))

    def _step(self, args):
        return 0, ""

    def _setup(self, args):
        self.value = "custom"
        return 0, ""

    def _change(self, args):
        self.value = "other"
        return 0, ""

    def _verify(self, args):
        code = 1 if args == ["-Expect", "applied"] and self.value != "new" else 0
        return code, f"其他輸出\r\nstate: value={self.value}\r\n"

    def _apply(self, args):
        if self.applied:
            return 0, "略過：已經是預期狀態\r\n"
        self.applied, self.record, self.value = True, self.value, "new"
        return 0, "provision 版本：0.0.2（自動選）\r\n成功：已套用\r\n"

    def _restore(self, args):
        if not self.applied:
            return 0, "provision 版本：0.0.2（自動選）\r\n略過：沒有套用過\r\n"
        # 沒有記錄時使用預設值
        self.applied, self.value = False, self.record or "old"
        return 0, "成功：已還原\r\n"

    def reboot(self):
        self._do("reboot", lambda: None)

    def delete_record(self, item):
        self.machine.deleted.append(item)
        self._do("delete", lambda: setattr(self, "record", None))

    def remote_login_check(self):
        return self._do("login", lambda: True)

    def connect(self, logins):
        self.connected.append(logins)
        self.connected_at = self.machine.clock.now
        self._do("connect", lambda: None)

    def remote_sessions(self):
        elapsed = self.machine.clock.now - self.connected_at
        return next((found for start, found in reversed(self.machine.timeline) if start <= elapsed), [])

    def connection_log(self):
        return f"用戶端紀錄 {PASSWORD}"

    def disconnect(self):
        self._do("disconnect", lambda: None)

    def ssh_login(self, user):
        self.connected.append(user)
        return self._do("ssh", lambda: "Microsoft Windows\r\n")


class FakeMachine:
    def __init__(self, *faults, missing=(), problem=None, open_errors=(), timeline=()):
        self.clock = FakeClock()
        self.timeline = list(timeline)
        self.tools = []  # 每次 missing_tools 的參數
        self.faults = list(faults)  # 依序用於每個工作階段
        self.missing = list(missing)
        self.problem = problem
        self.open_errors = list(open_errors)  # 依序用於每次建立；None 表示成功
        self.sessions = []
        self.platforms = []
        self.deadlines = []
        self.stages = []
        self.deleted = []

    def missing_tools(self, platforms=None, **options):
        self.tools.append((platforms, options))
        return self.missing

    def base_problem(self, platform):
        return self.problem

    def image(self, platform):
        return IMAGE

    def open_session(self, root, platform, stage, deadline):
        if any(not session.closed for session in self.sessions):
            raise AssertionError("一次只能執行一台 VM")
        self.deadlines.append(deadline)
        if self.open_errors and (error := self.open_errors.pop(0)):
            raise error
        self.platforms.append(platform)
        self.stages.append(
            {file.relative_to(stage).as_posix(): file.read_bytes() for file in stage.rglob("*") if file.is_file()}
        )
        session = FakeSession(self, stage, self.faults.pop(0) if self.faults else {})
        self.sessions.append(session)
        return session


def case(name="basic", flow="roundtrip", **fields):
    return {"name": name, "flow": flow, **fields}


class WindowsJudgeTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.write(windows_scripts.PLATFORMS, json.dumps({"schema": 1, "platforms": {FIRST: {}, SECOND: {}}}))
        self.out = self.err = ""

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content, encoding="utf-8", newline="\n")

    def add(self, *cases, name="power", reboot="no"):
        strict = "\n".join(windows_scripts.STRICT)
        self.write(
            f"windows/{name}.ps1",
            f"# provision:summary 測試\n# provision:reboot {reboot}\n{windows_scripts.ITEM_PARAM}\n{strict}\n"
            f"{windows_scripts.COMMON_BEGIN}\n{windows_scripts.COMMON_END}\n",
        )
        self.write(f"windows/{name}.verify.ps1", f"param()\n{strict}\n")
        cases = cases or (case(),)
        self.write(f"cases/windows/{name}.json", json.dumps({"schema": 1, "cases": cases}))
        for item in cases:
            for kind in ("setup", "change"):
                if item.get(kind):
                    self.write(f"cases/windows/{name}.{item['name']}.{kind}.ps1", f"# {kind}\n")
            for step in item.get("steps", ()):
                if "run" in step:
                    self.write(f"cases/windows/{name}.{item['name']}.{step['run']}.ps1", "# run\n")

    def add_steps(self, *steps, **fields):
        self.add(case("multi", "steps", steps=steps, **fields))

    def capture(self, function, *args):
        out, err = io.StringIO(), io.StringIO()
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                return function(*args)
        finally:
            self.out, self.err = out.getvalue(), err.getvalue()

    def judge(self, machine, name="power", platform=FIRST, timeout=None):
        try:
            with mock.patch.object(windows_judge, "time", machine.clock):
                return self.capture(windows_judge.judge, self.root, name, platform, machine, timeout)
        finally:
            self.assertTrue(all(session.closed for session in machine.sessions))

    def main(self, machine, script=(), platform=(), timeout=None):
        args = argparse.Namespace(script=list(script), platform=list(platform), timeout=timeout)
        return self.capture(windows_judge.main, args, self.root, machine)

    def record_files(self):
        directory = self.root / "records"
        return sorted(file.relative_to(directory).as_posix() for file in directory.rglob("*.json"))

    def assert_pass(self, machine, **options):
        record = self.judge(machine, **options)
        self.assertEqual((record.result, record.reason, record.image), (records.PASS, "", IMAGE), self.err)
        self.assertEqual(self.err, "")

    def assert_failed(self, record, reason, image=IMAGE):
        self.assertEqual((record.result, record.reason, record.image), (records.FAIL, reason, image))

    def assert_fault(self, label, fault, reason, name="power"):
        """在 label 注入 fault：以 reason 失敗，而且之後沒有其他步驟。"""
        with self.subTest(label=label, reason=reason):
            machine = FakeMachine({label: fault})
            self.assert_failed(self.judge(machine, name), reason)
            self.assertEqual(machine.sessions[0].events[-1], label)
            self.assertIn(reason, self.err)
            if fault == FAIL:
                self.assertIn("詳細輸出", self.err)

    def assert_nothing_ran(self, code, **options):
        machine = FakeMachine()
        self.assertEqual(self.main(machine, **options), code)
        self.assertEqual((self.out, machine.deadlines, self.record_files()), ("", [], []))
        self.assertNotEqual(self.err, "")

    # 流程

    def test_roundtrip(self):
        self.add(case(setup=True, change=True, lose_record=False))
        machine = FakeMachine()
        self.assert_pass(machine)
        session = machine.sessions[0]
        self.assertEqual(
            session.events,
            ["setup1", "verify1", "restore1", "verify2", "apply1", "verify3", "apply2", "verify4"]
            + ["restore2", "verify5", "restore3", "verify6"]
            + ["change1", "verify7", "apply3", "verify8", "restore4", "verify9"],
        )
        self.assertEqual(session.value, "other")
        expected = [["-Expect", "applied"] if number in (3, 4, 8) else [] for number in range(1, 10)]
        self.assertEqual([args for path, args, _ in session.runs if path == "power.verify.ps1"], expected)
        self.assertEqual(
            {path for path, _, _ in session.runs if "/" in path},
            {"cases/power.basic.setup.ps1", "cases/power.basic.change.ps1"},
        )

    def test_minimal_roundtrip(self):
        self.add()
        machine = FakeMachine()
        self.assert_pass(machine)
        events = machine.sessions[0].events
        self.assertEqual((events[0], events[-1]), ("verify1", "verify6"))
        self.assertEqual(machine.deleted, [])

    def test_reboot_after_apply_and_real_restore(self):
        self.add(case(setup=True, change=True), reboot="yes")
        machine = FakeMachine()
        self.assert_pass(machine)
        self.assertEqual(
            machine.sessions[0].events,
            ["setup1", "verify1", "restore1", "verify2"]
            + ["apply1", "reboot1", "verify3", "apply2", "reboot2", "verify4"]
            + ["restore2", "reboot3", "verify5", "restore3", "verify6"]
            + ["change1", "verify7", "apply3", "reboot4", "verify8", "restore4", "reboot5", "verify9"],
        )

    def test_lose_record(self):
        self.add(case(lose_record=True))
        machine = FakeMachine()
        self.assert_pass(machine)
        events = machine.sessions[0].events
        index = events.index("delete1")
        self.assertEqual(events[index - 1 : index + 2], ["verify4", "delete1", "restore2"])
        self.assertEqual(machine.deleted, ["power"])
        # 前置改成非預設值時，以預設值還原不會等於原值
        self.add(case(lose_record=True, setup=True))
        self.assert_failed(self.judge(FakeMachine()), records.RESTORE_STATE_CHANGED)

    def test_via_only_starts_tested_script(self):
        for via in ("serial", "ssh", "desktop"):
            with self.subTest(via):
                self.add(case(setup=True, change=True, via=via))
                machine = FakeMachine()
                self.assert_pass(machine)
                for path, _, used in machine.sessions[0].runs:
                    self.assertEqual(used, via if path == "power.ps1" else "serial")

    def test_script_flow(self):
        self.add(case("menu", "script", setup=True, via="desktop"), reboot="yes")
        machine = FakeMachine()
        self.assert_pass(machine)
        self.assertEqual(machine.sessions[0].runs, [("cases/power.menu.setup.ps1", [], "desktop")])
        self.assert_fault("setup1", FAIL, records.SETUP_FAILED)

    def test_remote_login(self):
        self.add(case(setup=True, change=True), name="openssh", reboot="yes")
        machine = FakeMachine()
        self.assert_pass(machine, name="openssh")
        events = machine.sessions[0].events
        index = events.index("login1")
        self.assertEqual(events[index - 1 : index + 2], ["verify3", "login1", "apply2"])
        self.assertNotIn("login2", events)
        self.assert_fault("login1", False, records.REMOTE_LOGIN_FAILED, "openssh")
        self.assert_fault("login1", Timeout(), records.TIMEOUT, "openssh")

    def test_stage(self):
        self.add(case(setup=True, change=True))
        self.add(case(setup=True), case("multi", "steps", steps=[{"run": "prepare"}]), name="openssh")
        self.write("windows/flags.json", "{}")
        self.write("windows/menu.json", "[]")
        self.write("windows/lib/common.ps1", "# 共用\n")
        machine = FakeMachine()
        self.assert_pass(machine)
        self.assertEqual(
            set(machine.stages[0]),
            {"power.ps1", "power.verify.ps1", "openssh.ps1", "openssh.verify.ps1", "flags.json", "menu.json"}
            | {f"cases/{name}.ps1" for name in ("power.basic.setup", "power.basic.change", "openssh.basic.setup")}
            | {"cases/openssh.multi.prepare.ps1"},
        )
        self.assertEqual(machine.stages[0]["power.ps1"], (self.root / "windows/power.ps1").read_bytes())
        self.assertFalse(machine.sessions[0].stage.exists())

    def test_environment(self):
        extra = {"PROVISION_DEMO": "yes"}
        password = {"PROVISION_TEST_PASSWORD": PASSWORD}
        for fields, base in (({}, {}), ({"environment": {}}, {}), ({"environment": extra}, extra)):
            for item, expected in (
                (case(setup=True, change=True, **fields), base),
                (case("menu", "script", setup=True, **fields), base),
                (case("multi", "steps", steps=[{"run": "prepare"}, {"run": "check"}], **fields), base | password),
            ):
                with self.subTest(item["flow"], fields=fields):
                    self.add(item)
                    machine = FakeMachine()
                    self.assert_pass(machine)
                    # 沒有內容時不傳這個參數
                    options = {"environment": expected} if expected else {}
                    session = machine.sessions[0]
                    self.assertEqual(session.options, [options] * len(session.runs))
                    self.assertTrue(session.runs)

    # steps 流程

    def test_steps(self):
        self.add_steps(
            {"run": "prepare"},
            {"connect": ["Alice", {"user": "bob", "password": "default"}]},
            {"run": "check"},
            {"reboot": True},
            {"connect": ["alice"]},
            {"disconnect": True},
            {"ssh": "carol", "expect": "no-reminder"},
        )
        machine = FakeMachine(timeline=[(0, [("ALICE", True), BOB])])
        self.assert_pass(machine)
        session = machine.sessions[0]
        self.assertEqual(
            session.events, ["prepare1", "connect1", "check1", "reboot1", "connect2", "disconnect1", "ssh1"]
        )
        self.assertEqual(
            session.runs, [(f"cases/power.multi.{name}.ps1", [], "serial") for name in ("prepare", "check")]
        )
        self.assertEqual(
            session.connected, [[("Alice", PASSWORD), ("bob", "Provision-2026")], [("alice", PASSWORD)], "carol"]
        )

    def assert_connect(self, users, expect, cases):
        """cases 是工作階段的時間表、預期的原因（通過時為空字串）與 connect 之後結束的秒數。"""
        self.add_steps({"connect": users, "expect": expect})
        for timeline, reason, seconds in cases:
            with self.subTest(expect, timeline=timeline):
                machine = FakeMachine(timeline=timeline)
                record = self.judge(machine)
                self.assertEqual(record.reason, reason, self.err)
                self.assertEqual(machine.clock.now - machine.sessions[0].connected_at, seconds)

    def test_together(self):
        failed, mismatch = records.RDP_LOGIN_FAILED, records.SESSIONS_MISMATCH
        self.assert_connect(
            ["alice", "bob"],
            "together",
            (
                ([(10, [ALICE]), (20, [ALICE, BOB])], "", 50),
                # 中途不成立就重新計算
                ([(0, [ALICE, BOB]), (20, [ALICE, BOB_OFF]), (40, [ALICE, BOB])], "", 70),
                # 期限內開始成立就走完
                ([(180, [ALICE, BOB])], "", 210),
                ([(182, [ALICE, BOB])], failed, 180),
                ([], failed, 180),
                ([(0, [ALICE_OFF, BOB_OFF, ("provision", True)])], failed, 180),
                ([(0, [ALICE])], mismatch, 180),
                ([(10, [ALICE]), (20, [])], mismatch, 180),
                ([(170, [ALICE, BOB]), (190, [ALICE])], mismatch, 190),
            ),
        )
        # 同一個帳號列兩次時要有兩個
        self.assert_connect(
            ["alice", "Alice"],
            "together",
            (([(0, [ALICE, ALICE])], "", 30), ([(0, [ALICE, ALICE_OFF, BOB])], mismatch, 180)),
        )

    def test_not_together(self):
        self.assert_connect(
            ["alice", "bob"],
            "not-together",
            (
                ([(0, [ALICE])], "", 90),
                ([(30, [ALICE, BOB_OFF]), (60, [ALICE_OFF, BOB]), (80, [])], "", 120),
                ([(180, [ALICE])], "", 270),
                ([(10, [ALICE]), (50, [ALICE, BOB]), (52, [ALICE])], records.SESSIONS_MISMATCH, 50),
                ([(182, [ALICE])], records.RDP_LOGIN_FAILED, 180),
                ([(0, [ALICE_OFF, ("provision", True)])], records.RDP_LOGIN_FAILED, 180),
            ),
        )

    def test_one_session(self):
        self.assert_connect(
            ["alice", "alice"],
            "one-session",
            (
                ([(0, [ALICE, BOB])], "", 90),
                ([(20, [ALICE]), (40, [ALICE_OFF]), (42, [ALICE])], "", 110),
                ([(10, [ALICE]), (40, [ALICE, ("ALICE", False)])], records.SESSIONS_MISMATCH, 40),
                ([(10, [ALICE]), (40, [ALICE, ALICE])], records.SESSIONS_MISMATCH, 40),
                ([(0, [ALICE_OFF])], records.RDP_LOGIN_FAILED, 180),
                ([], records.RDP_LOGIN_FAILED, 180),
            ),
        )

    def test_connect_failure_details(self):
        self.add_steps({"connect": ["alice", "bob"]})
        self.assert_failed(self.judge(FakeMachine(timeline=[(0, [ALICE, BOB_OFF])])), records.SESSIONS_MISMATCH)
        self.assertIn("第 1 步：connect", self.err)
        self.assertIn("最後的工作階段：alice（使用中）、bob（已中斷）\n用戶端紀錄 ***\n", self.err)
        self.assert_failed(self.judge(FakeMachine()), records.RDP_LOGIN_FAILED)
        self.assertIn("最後的工作階段：沒有\n", self.err)

    def test_ssh_reminder(self):
        reminders = (
            "WARNING: this account still uses the public default password.\r\n",
            "\x1b[2J\x1b[31mThe Public Default pass\x1b[0m\r\n\x1b[5;1Hword is in use",
            "public \x1b]0;C:\\Windows\\cmd.exe\x07default\x1b(B password",
        )
        for output in (*reminders, "", "default password\r\n", "\x1b]0;public default password\x07C:\\>"):
            for expect in ("reminder", "no-reminder"):
                with self.subTest(expect, output=output):
                    self.add_steps({"ssh": "alice", "expect": expect})
                    machine = FakeMachine({"ssh1": output})
                    if (output in reminders) == (expect == "reminder"):
                        self.assert_pass(machine)
                    else:
                        self.assert_failed(self.judge(machine), records.REMINDER_MISMATCH)
                        self.assertIn(f"{records.REMINDER_MISMATCH}（預期 {expect}）", self.err)

    def test_steps_failures(self):
        self.add_steps(
            {"run": "prepare"},
            {"reboot": True},
            {"disconnect": True},
            {"ssh": "alice", "expect": "no-reminder"},
            {"connect": ["alice"]},
        )
        self.assert_fault("prepare1", FAIL, records.SETUP_FAILED)
        self.assert_fault("reboot1", RebootFailed("沒有回應"), records.REBOOT_FAILED)
        for label in ("prepare1", "reboot1", "disconnect1", "ssh1", "connect1"):
            self.assert_fault(label, Timeout(), records.TIMEOUT)
            self.assert_fault(label, CreateFailed("代理程式沒有回應"), records.CREATE_FAILED)

    def test_password_is_masked(self):
        self.add_steps({"run": "prepare"}, {"reboot": True})
        faults = {
            "prepare1": (1, f"password={PASSWORD};\n"),
            "reboot1": RebootFailed(f"password={PASSWORD};"),
        }
        for label, fault in faults.items():
            with self.subTest(label):
                self.judge(FakeMachine({label: fault}))
                self.assertIn("password=***;", self.err)
                self.assertNotIn(PASSWORD, self.err)
        # 空字串不取代
        with mock.patch.object(FakeSession, "test_password", ""):
            self.judge(FakeMachine({"prepare1": FAIL}))
        self.assertIn("詳細輸出", self.err)
        self.assertNotIn("***", self.err)

    def test_rdp_tools_only_for_connect(self):
        self.add(
            case(),
            case("local", "steps", steps=[{"run": "prepare"}]),
            case("remote", "steps", steps=[{"connect": ["alice"]}], platforms=[SECOND]),
        )
        for platform, options in ((FIRST, {}), (SECOND, {"rdp": True})):
            with self.subTest(platform):
                machine = FakeMachine(missing=("xfreerdp3",))
                self.assert_failed(self.judge(machine, platform=platform), records.MISSING_TOOL, "")
                self.assertEqual(machine.tools, [([platform], options)])

    # 每一步的失敗

    def test_step_failures(self):
        self.add(case(setup=True, change=True, lose_record=False))
        for label, fault, reason in (
            ("setup1", FAIL, records.SETUP_FAILED),
            ("verify1", FAIL, records.SETUP_FAILED),
            ("restore1", FAIL, records.RESTORE_FAILED),
            ("restore1", NOT_SKIPPED, records.NOT_SKIPPED),
            ("verify2", FAIL, records.RESTORE_FAILED),
            ("verify2", CHANGED, records.RESTORE_STATE_CHANGED),
            ("apply1", FAIL, records.FIRST_RUN_FAILED),
            ("verify3", FAIL, records.FIRST_VERIFY_FAILED),
            ("apply2", FAIL, records.SECOND_RUN_FAILED),
            ("verify4", FAIL, records.SECOND_VERIFY_FAILED),
            ("verify4", CHANGED, records.STATE_CHANGED),
            ("restore2", FAIL, records.RESTORE_FAILED),
            ("verify5", FAIL, records.RESTORE_FAILED),
            ("verify5", CHANGED, records.RESTORE_STATE_CHANGED),
            ("restore3", FAIL, records.RESTORE_FAILED),
            ("restore3", NOT_SKIPPED, records.NOT_SKIPPED),
            ("verify6", FAIL, records.RESTORE_FAILED),
            ("verify6", CHANGED, records.RESTORE_STATE_CHANGED),
            ("change1", FAIL, records.SETUP_FAILED),
            ("verify7", FAIL, records.SETUP_FAILED),
            ("apply3", FAIL, records.SECOND_RUN_FAILED),
            ("verify8", FAIL, records.SECOND_VERIFY_FAILED),
            ("restore4", FAIL, records.RESTORE_FAILED),
            ("verify9", FAIL, records.RESTORE_FAILED),
            ("verify9", CHANGED, records.RESTORE_STATE_CHANGED),
        ):
            self.assert_fault(label, fault, reason)

    def test_no_state_in_every_read(self):
        self.add(case(setup=True, change=True))
        for number in range(1, 10):
            self.assert_fault(f"verify{number}", SILENT, records.NO_STATE)

    def test_reboot_failures(self):
        self.add(case(setup=True, change=True), reboot="yes")
        for number in range(1, 6):
            self.assert_fault(f"reboot{number}", RebootFailed("沒有回應"), records.REBOOT_FAILED)
        for label in ("verify3", "verify4", "verify5", "verify8", "verify9"):
            self.assert_fault(label, FAIL, records.REBOOT_VERIFY_FAILED)
        # 沒有重開機的讀回仍使用該步的原因
        self.assert_fault("verify2", FAIL, records.RESTORE_FAILED)
        self.assert_fault("verify6", FAIL, records.RESTORE_FAILED)

    def test_exceptions_in_any_step(self):
        self.add(case(setup=True, change=True, lose_record=True), reboot="yes")
        # 以預設值還原不等於前置的值，所以另外測還原之後的步驟
        for label in ("setup1", "verify1", "restore1", "apply1", "reboot1", "delete1", "restore2"):
            self.assert_fault(label, Timeout(), records.TIMEOUT)
            self.assert_fault(label, CreateFailed("代理程式沒有回應"), records.CREATE_FAILED)
            self.assertIn("代理程式沒有回應", self.err)
        self.add(case(change=True))
        for label in ("restore3", "change1", "apply3", "restore4", "verify9"):
            self.assert_fault(label, Timeout(), records.TIMEOUT)

    def test_skip_must_be_marked(self):
        self.add()
        for output in ("", "說明 略過：沒有套用過\n", "略過：休眠\n成功：已還原\n", "錯誤：失敗\n"):
            self.assert_fault("restore1", (0, output), records.NOT_SKIPPED)

    def test_state_difference_is_printed(self):
        self.add()
        self.assert_fault("verify4", CHANGED, records.STATE_CHANGED)
        self.assertIn("預期：\nstate: value=new\n實際：\nstate: value=changed\n", self.err)

    # 環境

    def test_missing_tool(self):
        self.add()
        machine = FakeMachine(missing=("swtpm", "genisoimage"), problem=records.CREATE_FAILED)
        self.assert_failed(self.judge(machine), records.MISSING_TOOL, "")
        self.assertEqual(machine.deadlines, [])
        self.assertIn("swtpm、genisoimage", self.err)

    def test_base_problem(self):
        self.add()
        for reason in (records.CREATE_FAILED, records.BASE_EXPIRED):
            with self.subTest(reason):
                machine = FakeMachine(problem=reason)
                self.assert_failed(self.judge(machine), reason, "")
                self.assertEqual(machine.deadlines, [])
                self.assertIn(FIRST, self.err)

    def test_open_failures(self):
        self.add()
        for error, reason in ((CreateFailed("無法啟動"), records.CREATE_FAILED), (Timeout(), records.TIMEOUT)):
            with self.subTest(reason):
                self.assert_failed(self.judge(FakeMachine(open_errors=[error])), reason, "")
                self.assertIn(reason, self.err)

    def test_failure_does_not_stop_other_cases(self):
        self.add(case("one"), case("two"), case("three"), case("four"))
        machine = FakeMachine({}, {"apply1": FAIL}, open_errors=[None, CreateFailed("無法啟動")])
        self.assert_failed(self.judge(machine), records.CREATE_FAILED)
        prefix = f"windows/power.ps1 vm {FIRST}"
        self.assertEqual(
            self.out,
            f"  通過 {prefix} one\n  失敗 {prefix} two：{records.CREATE_FAILED}\n"
            f"  失敗 {prefix} three：{records.FIRST_RUN_FAILED}\n  通過 {prefix} four\n",
        )

    def test_timeout_is_per_case(self):
        self.add(case("one"), case("two"))
        for timeout, seconds in ((None, 7200), (5, 5)):
            with self.subTest(timeout=timeout):
                machine = FakeMachine()
                deadlines = [object(), object()]
                with mock.patch.object(windows_judge, "Deadline", side_effect=deadlines) as deadline:
                    self.assert_pass(machine, timeout=timeout)
                self.assertEqual(deadline.call_args_list, [mock.call(seconds)] * 2)
                self.assertEqual(machine.deadlines, deadlines)

    def test_interrupt_closes_session(self):
        self.add()
        machine = FakeMachine({"apply1": KeyboardInterrupt()})
        with self.assertRaises(KeyboardInterrupt):
            self.main(machine)
        self.assertEqual([session.closed for session in machine.sessions], [True])
        self.assertFalse(machine.sessions[0].stage.exists())
        self.assertEqual(self.record_files(), [])

    def test_content_changed(self):
        changes = {
            "腳本": lambda: self.write("windows/power.ps1", "改變\n"),
            "驗證腳本": lambda: self.write("windows/power.verify.ps1", "改變\n"),
            "案例檔": lambda: self.write("cases/windows/power.json", "{}"),
            "前置腳本": lambda: self.write("cases/windows/power.basic.setup.ps1", "改變\n"),
            "腳本不見": lambda: (self.root / "windows/power.ps1").unlink(),
        }
        for name, change in changes.items():
            # 內容改變優先於其他失敗
            for faults in ({"verify6": change}, {"verify1": change, "verify2": FAIL}):
                with self.subTest(name, faults=list(faults)):
                    self.add(case(setup=True))
                    before = windows_scripts.fingerprint(self.root, "power")
                    record = self.judge(FakeMachine(faults))
                    self.assert_failed(record, records.CONTENT_CHANGED)
                    self.assertEqual(record.fingerprint, before)

    # 命令與紀錄

    def test_main_writes_every_record(self):
        self.add()
        self.add(name="openssh", reboot="yes")
        machine = FakeMachine()
        self.assertEqual(self.main(machine), 0, self.err)
        self.assertEqual(machine.platforms, [FIRST, SECOND] * 2)
        expected = ""
        for name in ("openssh", "power"):
            for platform in (FIRST, SECOND):
                prefix = f"windows/{name}.ps1 vm {platform}"
                expected += f"  通過 {prefix} basic\n通過 {prefix}\n"
        self.assertEqual(self.out, expected)
        record = records.read(self.root, "windows/power.ps1", "vm", SECOND)
        self.assertEqual(
            (record.result, record.reason, record.image, record.fingerprint),
            (records.PASS, "", IMAGE, windows_scripts.fingerprint(self.root, "power")),
        )
        self.assertEqual(len(self.record_files()), 4)

    def test_failed_record_has_only_fixed_reason(self):
        self.add()
        self.assertEqual(self.main(FakeMachine({"apply1": FAIL})), 1)
        self.assertIn(f"\n失敗 windows/power.ps1 vm {FIRST}：{records.FIRST_RUN_FAILED}\n", self.out)
        self.assertIn(f"\n通過 windows/power.ps1 vm {SECOND}\n", self.out)
        self.assertIn("詳細輸出", self.err)
        file = records.record_path(self.root, "windows/power.ps1", "vm", FIRST)
        self.assertNotIn("詳細輸出", file.read_text(encoding="utf-8"))
        self.assertEqual(records.read(self.root, "windows/power.ps1", "vm", FIRST).reason, records.FIRST_RUN_FAILED)

    def test_script_and_platform_filters(self):
        self.add()
        self.add(name="openssh")
        machine = FakeMachine()
        path = "windows/power.ps1"
        self.assertEqual(self.main(machine, script=[path, path], platform=[SECOND, SECOND]), 0, self.err)
        self.assertEqual(machine.platforms, [SECOND])
        self.assertEqual(self.record_files(), [f"windows/power/vm--{SECOND}.json"])

    def test_case_platforms(self):
        self.add(case("all"), case("only", platforms=[SECOND]))
        machine = FakeMachine()
        self.assertEqual(self.main(machine), 0, self.err)
        self.assertEqual(machine.platforms, [FIRST, SECOND, SECOND])

    def test_no_applicable_case(self):
        self.add(case(platforms=[SECOND]))
        self.assert_nothing_ran(1)
        self.assertIn(f"windows/power.ps1 在 {FIRST} 沒有案例", self.err)
        with self.assertRaises(ScriptError):
            self.judge(FakeMachine())
        # 只測有案例的系統時不受影響
        self.assertEqual(self.main(FakeMachine(), platform=[SECOND]), 0, self.err)

    def test_usage_errors(self):
        self.add()
        self.assert_nothing_ran(2, script=["windows/power.ps1", "windows/nothing.ps1"])
        self.assertIn("windows/nothing.ps1", self.err)
        self.assert_nothing_ran(2, script=["power"])
        self.assert_nothing_ran(2, platform=[FIRST, "windows-7"])
        self.assertIn("windows-7", self.err)

    def test_nothing_to_run(self):
        self.assert_nothing_ran(1)

    def test_preconditions(self):
        breaks = {
            "檔頭無效": lambda: self.write("windows/power.ps1", "壞掉\n"),
            "沒有驗證腳本": lambda: (self.root / "windows/power.verify.ps1").unlink(),
            "案例檔無效": lambda: self.write("cases/windows/power.json", "{}"),
            "沒有案例檔": lambda: (self.root / "cases/windows/power.json").unlink(),
        }
        for name, change in breaks.items():
            with self.subTest(name):
                self.add()
                change()
                self.assert_nothing_ran(1)

    def test_case_removed_while_running(self):
        self.add()
        self.add(name="openssh")
        # openssh 先執行；期間 power 的案例檔變成無效
        change = {"verify1": lambda: self.write("cases/windows/power.json", "{}")}
        self.assertEqual(self.main(FakeMachine(change)), 1)
        self.assertEqual({Path(file).parent.name for file in self.record_files()}, {"openssh"})

    def test_unknown_script_in_judge(self):
        with self.assertRaises(ScriptError):
            self.judge(FakeMachine(), "nothing")

    def test_default_environment(self):
        self.add()
        machine = FakeMachine()
        module = types.SimpleNamespace(WindowsMachine=lambda: machine)
        with mock.patch.dict(sys.modules, {"tools.environments.windows_vm": module}):
            self.assertEqual(self.main(None), 0, self.err)
        self.assertEqual(machine.platforms, [FIRST, SECOND])

    def test_repo_scripts_have_cases(self):
        for name in windows_scripts.script_names(ROOT):
            for platform in windows_scripts.load_platforms(ROOT):
                with self.subTest(name, platform=platform):
                    self.assertTrue(windows_judge.applicable(ROOT, name, platform))


if __name__ == "__main__":
    unittest.main()
