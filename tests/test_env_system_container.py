"""系統容器層：以 incus 替身確認指令、清除與錯誤處理。"""

import io
import json
import os
import shlex
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import environments
from tools.environments import PUT, CreateFailed, Deadline, RebootFailed, Timeout, system_container, terminal

# 依子命令記錄參數與 stdin，並依 config.json 決定失敗、延遲與輸出
STUB = r"""
import json, sys, time
from pathlib import Path

here = Path(__file__).parent
args = sys.argv[1:]
kind = args[0]
if kind == "exec":
    text = " ".join(args)
    if "/proc/1/stat" in text:
        kind = "booted" if "ip route" in text else "started"
    elif 'cat >"$1"' in text:
        kind = "put"
    else:
        kind = "ready" if "ip route" in text else "copy" if "tar -xf" in text else "run"
config =json.loads((here / "config.json").read_text()).get(kind, {})
log = here / "log.jsonl"
with log.open("a") as file:
    file.write(json.dumps({"kind": kind, "args": args}) + "\n")
if kind == "copy":
    (here / "stdin.tar").write_bytes(sys.stdin.buffer.read())
if kind == "put":
    (here / "stdin.put").write_bytes(sys.stdin.buffer.read())
count = sum(json.loads(line)["kind"] == kind for line in log.read_text().splitlines())
if count <= config.get("slow", count):
    time.sleep(config.get("sleep", 0))
sys.stdout.write(config.get("stdout", ""))
sys.stderr.write(config.get("stderr", ""))
sys.exit(config.get("code", 1) if count <= config.get("fail", 0) else 0)
"""

SPEC = {"incus": "images:alpine/3.25"}
FINGERPRINT = "0123456789abcdef"


@support.posix_only
class SystemContainerTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.stub = self.directory / "stub"
        bin_dir = self.directory / "bin"
        self.stub.mkdir()
        bin_dir.mkdir()
        (self.stub / "incus.py").write_text(STUB, encoding="utf-8")
        command = shlex.join([sys.executable, "-I", str(self.stub / "incus.py")])
        (bin_dir / "incus").write_text(f'#!/bin/sh\nexec {command} "$@"\n', encoding="utf-8")
        (bin_dir / "incus").chmod(0o755)
        path = f"{bin_dir}{os.pathsep}{os.environ.get('PATH', os.defpath)}"
        for patcher in (
            mock.patch.dict(os.environ, {"PATH": path}),
            mock.patch.object(system_container, "POLL_SECONDS", 0.01),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.configure()
        self.environment = environments.get("system-container")

    def configure(self, **overrides: dict) -> None:
        config = {"config": {"stdout": f"{FINGERPRINT}\n"}} | overrides
        (self.stub / "config.json").write_text(json.dumps(config), encoding="utf-8")

    def calls(self, kind: str | None = None) -> list[list[str]]:
        log = self.stub / "log.jsonl"
        if not log.exists():
            return []
        entries = [json.loads(line) for line in log.read_text().splitlines()]
        return [entry["args"] for entry in entries if kind in (None, entry["kind"])]

    def create(self, seconds: float = 30, spec: dict = SPEC):
        return self.environment.create("alpine-3.25", spec, Deadline(seconds))

    def assert_deleted(self) -> None:
        name = self.calls("launch")[0][2]
        self.assertEqual(self.calls("delete"), [["delete", "--force", name]])

    def test_properties(self) -> None:
        self.assertEqual(self.environment.name, "system-container")
        self.assertEqual(self.environment.default_timeout, 900)
        self.assertEqual(self.environment.missing_tools(), [])

    def test_missing_incus_without_executing(self) -> None:
        with mock.patch.dict(os.environ, {"PATH": str(self.stub)}), mock.patch("subprocess.Popen") as popen:
            self.assertEqual(self.environment.missing_tools(), ["incus"])
        popen.assert_not_called()

    def test_create_commands_and_close(self) -> None:
        session = self.create()
        name = self.calls("launch")[0][2]
        self.assertRegex(name, r"^provision-test-[0-9a-f]{12}$")
        self.assertEqual(session.image, FINGERPRINT)
        self.assertEqual(session.base, "/opt/provision-test")
        ready = 'ip route | grep -q "^default" && test -s /etc/resolv.conf'
        self.assertEqual(
            self.calls(),
            [
                ["launch", "images:alpine/3.25", name, "--ephemeral"],
                ["exec", name, "--", "sh", "-c", ready],
                ["config", "get", name, "volatile.base_image"],
            ],
        )
        with session:
            pass
        session.close()
        self.assert_deleted()

    def test_nesting(self) -> None:
        for nesting, options in ((True, ["--config", "security.nesting=true"]), (False, [])):
            with self.subTest(nesting=nesting):
                self.create(spec={**SPEC, "nesting": nesting}).close()
                launch = self.calls("launch")[-1]
                self.assertEqual(launch, ["launch", "images:alpine/3.25", launch[2], "--ephemeral", *options])

    def test_new_name_each_time(self) -> None:
        self.create().close()
        self.create().close()
        first, second = (call[2] for call in self.calls("launch"))
        self.assertNotEqual(first, second)

    def test_waits_until_ready(self) -> None:
        self.configure(ready={"fail": 3})
        self.create()
        self.assertEqual(len(self.calls("ready")), 4)
        self.assertEqual(self.calls("delete"), [])

    def test_run(self) -> None:
        session = self.create()
        self.configure(run={"fail": 1, "code": 7, "stdout": "out\n", "stderr": "err\n"})
        result = session.run(["bash", "a b.sh"], {"A": "1", "B": "x y"}, Deadline(30))
        self.assertEqual((result.returncode, result.stdout, result.stderr), (7, "out\n", "err\n"))
        name = self.calls("launch")[0][2]
        options = ["--mode=non-interactive", "--env", "A=1", "--env", "B=x y"]
        self.assertEqual(self.calls("run"), [["exec", name, *options, "--", "bash", "a b.sh"]])

    def source(self) -> Path:
        source = self.directory / "source"
        (source / "lib").mkdir(parents=True)
        (source / "run.sh").write_text("run\n", encoding="utf-8")
        (source / "run.sh").chmod(0o755)
        (source / "lib" / "common.sh").write_text("common\n", encoding="utf-8")
        (source / "lib" / "common.sh").chmod(0o644)
        return source

    def test_copy_sends_tar(self) -> None:
        session = self.create()
        session.copy(self.source(), "set", Deadline(30))
        name = self.calls("launch")[0][2]
        script = 'mkdir -p "$1" && tar -xf - -C "$1"'
        self.assertEqual(
            self.calls("copy"), [["exec", name, "--", "sh", "-c", script, "sh", "/opt/provision-test/set"]]
        )
        with tarfile.open(fileobj=io.BytesIO((self.stub / "stdin.tar").read_bytes())) as archive:
            members = {member.name: member for member in archive.getmembers()}
            self.assertEqual(set(members), {"lib", "lib/common.sh", "run.sh"})
            self.assertEqual(members["run.sh"].mode, 0o755)
            self.assertEqual(members["lib/common.sh"].mode, 0o644)
            self.assertEqual({(member.uid, member.gid) for member in members.values()}, {(0, 0)})
            self.assertEqual(archive.extractfile("run.sh").read(), b"run\n")

    def test_copy_failure(self) -> None:
        session = self.create()
        self.configure(copy={"fail": 1, "stderr": "disk full"})
        with self.assertRaisesRegex(CreateFailed, "disk full"):
            session.copy(self.source(), "set", Deadline(30))

    def test_put_sends_stdin(self) -> None:
        session = self.create()
        session.put("case/env", b"PROVISION_X=test-value\n", Deadline(30))
        name = self.calls("launch")[0][2]
        target = ["sh", "-c", PUT, "sh", "/opt/provision-test/case/env"]
        self.assertEqual(self.calls("put"), [["exec", name, "--mode=non-interactive", "--", *target]])
        self.assertEqual((self.stub / "stdin.put").read_bytes(), b"PROVISION_X=test-value\n")
        self.assertNotIn("test-value", str(self.calls()))

    def test_put_failure(self) -> None:
        session = self.create()
        self.configure(put={"fail": 1, "stderr": "disk full"})
        with self.assertRaisesRegex(CreateFailed, "disk full"):
            session.put("env", b"", Deadline(30))
        with mock.patch.dict(os.environ, {"PATH": str(self.stub)}), self.assertRaises(CreateFailed):
            session.put("env", b"", Deadline(30))

    def test_login_console(self) -> None:
        session = self.create()
        name = self.calls("launch")[0][2]
        expected = subprocess.CompletedProcess([], 0, "output", "")
        for password, target in (("test-value", ["login", "user"]), (None, ["login", "-f", "user"])):
            with self.subTest(target=target), mock.patch.object(terminal, "interact", return_value=expected) as call:
                deadline = Deadline(30)
                self.assertIs(session.login("user", "console", password, ["id"], deadline), expected)
                # 密碼只交給 pty 的互動，不在命令列
                command = ["incus", "exec", name, "--mode=interactive", "--", *target]
                call.assert_called_once_with(command, password, ["id"], deadline)

    def test_login_ssh(self) -> None:
        session = self.create()
        name = self.calls("launch")[0][2]
        expected = subprocess.CompletedProcess([], 0, "output", "")
        with mock.patch.object(terminal, "interact", return_value=expected) as call:
            self.assertIs(session.login("user", "ssh", None, ["id"], Deadline(30)), expected)
        command = call.call_args.args[0]
        self.assertEqual(command[:6], ["incus", "exec", name, "--mode=interactive", "--", "ssh"])
        self.assertEqual(command[-1], "user@127.0.0.1")
        self.assertEqual(len(self.calls("run")), 2)  # 放入與移除一次性金鑰

    def test_login_rdp(self) -> None:
        session = self.create()
        name = self.calls("launch")[0][2]
        expected = subprocess.CompletedProcess([], 0, "output", "")
        script = "exec 3<>/dev/tcp/127.0.0.1/3389; cat <&3 & cat >&3; kill $!"
        forward = ["incus", "exec", name, "--mode=non-interactive", "--", "bash", "-c", script]
        with mock.patch.object(system_container.rdp, "login", return_value=expected) as call:
            deadline = Deadline(30)
            self.assertIs(session.login("user", "rdp", "test-value", ["id"], deadline, ["a"]), expected)
        call.assert_called_once_with(session, forward, "user", "test-value", ["id"], ["a"], deadline)

    def test_reboot_waits_until_ready(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, booted={"stdout": "200\n", "fail": 3})
        session.reboot(Deadline(30))
        name = self.calls("launch")[0][2]
        self.assertEqual(self.calls("restart"), [["restart", name, "--timeout", "60"]])
        self.assertEqual(len(self.calls("started")), 1)
        self.assertEqual(len(self.calls("booted")), 4)

    def test_reboot_retries_stuck_probe(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, booted={"stdout": "200\n", "sleep": 60, "slow": 1})
        with mock.patch.object(system_container, "PROBE_SECONDS", 1):
            session.reboot(Deadline(30))

    def test_reboot_not_restarted(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, booted={"stdout": "100\n"})
        with self.assertRaisesRegex(RebootFailed, "沒有改變"):
            session.reboot(Deadline(30))

    def test_reboot_without_start_time(self) -> None:
        session = self.create()
        with self.assertRaises(RebootFailed):
            session.reboot(Deadline(30))
        self.assertEqual(self.calls("restart"), [])

    def test_reboot_restart_failure(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, restart={"fail": 1, "stderr": "shutdown timed out"})
        with self.assertRaisesRegex(RebootFailed, "shutdown timed out"):
            session.reboot(Deadline(30))
        self.assertEqual(len(self.calls("restart")), 1)
        self.assertEqual(self.calls("booted"), [])

    def test_reboot_own_limit(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, booted={"fail": 100000})
        with mock.patch.object(system_container, "REBOOT_SECONDS", 1), self.assertRaises(RebootFailed):
            session.reboot(Deadline(30))

    def test_reboot_deadline(self) -> None:
        session = self.create()
        self.configure(started={"stdout": "100\n"}, booted={"fail": 100000})
        with self.assertRaises(Timeout):
            session.reboot(Deadline(1))

    def test_launch_failure(self) -> None:
        self.configure(launch={"fail": 1, "stderr": "no such image\n"})
        with self.assertRaisesRegex(CreateFailed, "no such image"):
            self.create()
        self.assert_deleted()

    def test_empty_fingerprint(self) -> None:
        self.configure(config={"stdout": "\n"})
        with self.assertRaises(CreateFailed):
            self.create()
        self.assert_deleted()

    def test_timeout_while_waiting(self) -> None:
        self.configure(ready={"fail": 100000}, delete={"fail": 1})
        with self.assertRaises(Timeout):
            self.create(seconds=1)
        self.assert_deleted()

    def test_timeout_during_launch(self) -> None:
        self.configure(launch={"sleep": 30})
        with self.assertRaises(Timeout):
            self.create(seconds=1)
        self.assertEqual(len(self.calls("delete")), 1)

    def test_interrupt_cleans_up(self) -> None:
        self.configure(ready={"fail": 1})
        with mock.patch.object(system_container, "time") as clock:
            clock.sleep.side_effect = KeyboardInterrupt
            with self.assertRaises(KeyboardInterrupt):
                self.create()
        self.assert_deleted()


if __name__ == "__main__":
    unittest.main()
