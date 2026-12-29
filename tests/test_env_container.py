"""Podman 容器層的測試；以替身取代 podman，不建立任何容器。"""

import os
import shlex
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools.environments import CreateFailed, Deadline, Timeout, get

DIGEST = "sha256:" + "ab" * 32
IMAGE = f"registry.example/library/alpine@{DIGEST}"
SPEC = {"container": IMAGE}
END = "--end--"


@support.posix_only
class ContainerTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.log = self.directory / "podman.log"
        stubs = self.directory / "bin"
        stubs.mkdir()
        # 每個引數一行，每次呼叫以 END 結尾；fail-<子命令> 與 sleep-<子命令> 控制行為
        state = shlex.quote(str(self.directory))
        (stubs / "podman").write_text(
            "#!/bin/sh\n"
            f"printf '%s\\n' \"$@\" {END} >>{shlex.quote(str(self.log))}\n"
            f'[ ! -e {state}/sleep-"$1" ] || exec sleep 30\n'
            f'if [ -e {state}/fail-"$1" ]; then echo "podman $1 failed" >&2; exit 125; fi\n',
            encoding="utf-8",
        )
        (stubs / "podman").chmod(0o755)
        patcher = mock.patch.dict(os.environ, {"PATH": f"{stubs}{os.pathsep}{os.environ.get('PATH', os.defpath)}"})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.environment = get("container")

    def calls(self) -> list[list[str]]:
        if not self.log.exists():
            return []
        calls, current = [], []
        for line in self.log.read_text(encoding="utf-8").splitlines():
            if line == END:
                calls.append(current)
                current = []
            else:
                current.append(line)
        return calls

    def create(self, seconds: float = 30):
        return self.environment.create("alpine-3.25", SPEC, Deadline(seconds))

    def name_of(self, call: list[str]) -> str:
        return call[call.index("--name") + 1]

    def removal(self, name: str) -> list[str]:
        return ["rm", "--force", "--time", "0", "--ignore", name]

    def test_attributes(self) -> None:
        self.assertEqual("container", self.environment.name)
        self.assertEqual(600, self.environment.default_timeout)
        self.assertEqual([], self.environment.missing_tools())
        self.assertEqual([], self.calls())

    def test_missing_podman(self) -> None:
        with mock.patch.dict(os.environ, {"PATH": str(self.directory / "empty")}):
            self.assertEqual(["podman"], self.environment.missing_tools())
        self.assertEqual([], self.calls())

    def test_create_and_close(self) -> None:
        with self.create() as session:
            self.assertEqual(DIGEST, session.image)
            self.assertEqual("/opt/provision-test", session.base)
        session.close()
        first = self.calls()[0]
        name = self.name_of(first)
        self.assertRegex(name, r"^provision-test-[0-9a-f]{12}$")
        self.assertEqual(
            ["run", "--detach", "--init", "--cgroups=disabled", "--name", name, IMAGE, "tail", "-f", "/dev/null"],
            first,
        )
        self.assertEqual([self.removal(name)] * 2, self.calls()[1:])

    def test_new_name_for_every_create(self) -> None:
        self.create()
        self.create()
        first, second = self.calls()
        self.assertNotEqual(self.name_of(first), self.name_of(second))

    def test_copy(self) -> None:
        session = self.create()
        session.copy(self.directory, "scripts", Deadline(30))
        create, mkdir, copy = self.calls()
        name = self.name_of(create)
        self.assertEqual(["exec", name, "mkdir", "-p", "/opt/provision-test/scripts"], mkdir)
        self.assertEqual(["cp", f"{self.directory}/.", f"{name}:/opt/provision-test/scripts"], copy)

    def test_copy_failure(self) -> None:
        session = self.create()
        for subcommand in ("cp", "exec"):
            (self.directory / f"fail-{subcommand}").touch()
            with self.assertRaisesRegex(CreateFailed, f"podman {subcommand} failed"):
                session.copy(self.directory, "scripts", Deadline(30))

    def test_run(self) -> None:
        session = self.create()
        stub = self.directory / "bin" / "podman"
        stub.write_text(
            stub.read_text(encoding="utf-8") + 'if [ "$1" = exec ]; then echo out; echo err >&2; exit 3; fi\n',
            encoding="utf-8",
        )
        result = session.run(["bash", "a b.sh"], {"A": "1", "B": "x y"}, Deadline(30))
        self.assertEqual((3, "out\n", "err\n"), (result.returncode, result.stdout, result.stderr))
        create, run = self.calls()
        self.assertEqual(["exec", "--env", "A=1", "--env", "B=x y", self.name_of(create), "bash", "a b.sh"], run)

    def test_create_failure_removes_container(self) -> None:
        (self.directory / "fail-run").touch()
        with self.assertRaisesRegex(CreateFailed, "podman run failed"):
            self.create()
        create, remove = self.calls()
        self.assertEqual(self.removal(self.name_of(create)), remove)

    def test_create_timeout_removes_container(self) -> None:
        (self.directory / "sleep-run").touch()
        with self.assertRaises(Timeout):
            self.create(0.5)
        create, remove = self.calls()
        self.assertEqual(self.removal(self.name_of(create)), remove)

    def test_create_interrupt_removes_container(self) -> None:
        with mock.patch("tools.environments.container.execute", side_effect=[KeyboardInterrupt, None]) as execute:
            with self.assertRaises(KeyboardInterrupt):
                self.create()
        create, remove = (call.args[0] for call in execute.call_args_list)
        self.assertEqual(["podman", *self.removal(self.name_of(create))], remove)

    def test_run_timeout_then_close(self) -> None:
        with self.assertRaises(Timeout), self.create() as session:
            (self.directory / "sleep-exec").touch()
            session.run(["true"], {}, Deadline(0.5))
        calls = self.calls()
        self.assertEqual(self.removal(self.name_of(calls[0])), calls[-1])

    def test_close_ignores_failure(self) -> None:
        session = self.create()
        (self.directory / "fail-rm").touch()
        session.close()
        (self.directory / "sleep-rm").touch()
        with mock.patch("tools.environments.container.CLEANUP_SECONDS", 0.5):
            session.close()
        self.assertEqual(["run", "rm", "rm"], [call[0] for call in self.calls()])


if __name__ == "__main__":
    unittest.main()
