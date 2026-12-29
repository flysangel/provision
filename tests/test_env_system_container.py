"""系統容器層：以 incus 替身確認指令、清除與錯誤處理。"""

import io
import json
import os
import shlex
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import environments
from tools.environments import CreateFailed, Deadline, Timeout, system_container

# 依子命令記錄參數與 stdin，並依 config.json 決定失敗、延遲與輸出
STUB = r"""
import json, sys, time
from pathlib import Path

here = Path(__file__).parent
args = sys.argv[1:]
kind = args[0]
if kind == "exec":
    text = " ".join(args)
    kind = "ready" if "ip route" in text else "copy" if "tar -xf" in text else "run"
config = json.loads((here / "config.json").read_text()).get(kind, {})
log = here / "log.jsonl"
with log.open("a") as file:
    file.write(json.dumps({"kind": kind, "args": args}) + "\n")
if kind == "copy":
    (here / "stdin.tar").write_bytes(sys.stdin.buffer.read())
count = sum(json.loads(line)["kind"] == kind for line in log.read_text().splitlines())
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

    def create(self, seconds: float = 30):
        return self.environment.create("alpine-3.25", SPEC, Deadline(seconds))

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
