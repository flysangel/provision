"""終端機互動、一次性金鑰與本機環境的 put。"""

import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from tests.support import posix_only
from tools.environments import CreateFailed, Deadline, Session, Timeout, execute, terminal
from tools.environments.local import Local

SHELL = "PS1='test$ ' exec sh -i\n"
# 假的 login：正確的密碼在旁邊的檔案，並記下自己的命令列
ASK = """
tr '\\0' ' ' </proc/$$/cmdline >"$0.cmdline"
stty -echo
printf 'Password: '
read -r given
stty echo
echo
if [ "$given" != "$(cat "$0.password")" ]; then
  sleep 0.1
  %s
fi
"""


class Case(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()

    def fake(self, body: str) -> list[str]:
        file = self.directory / "login"
        file.write_text(f"#!/bin/sh\n{body}", encoding="utf-8")
        (self.directory / "login.password").write_text("correct-value\n", encoding="utf-8")
        return ["sh", str(file)]


@posix_only
class InteractTest(Case):
    def test_password(self) -> None:
        command = self.fake(ASK % "exit 1" + "echo welcome\n" + SHELL)
        result = terminal.interact(command, "correct-value", ["echo one-$((1 + 1))", "false"], Deadline(20))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("welcome\n", result.stdout)
        self.assertIn("one-2\n", result.stdout)
        self.assertNotIn("\r", result.stdout)
        self.assertNotIn("correct-value", result.stdout)
        cmdline = (self.directory / "login.cmdline").read_text(encoding="utf-8")
        self.assertIn("login", cmdline)
        self.assertNotIn("correct-value", cmdline)

    def test_wrong_password(self) -> None:
        for name, reaction in {
            "incorrect": "echo 'Login incorrect'; printf 'host login: '; read -r _",
            "asked again": "printf 'Password: '; read -r _",
            "exit": "exit 0",
        }.items():
            with self.subTest(name):
                started = time.monotonic()
                result = terminal.interact(self.fake(ASK % reaction + SHELL), "wrong-value", [], Deadline(20))
                self.assertNotEqual(result.returncode, 0)
                self.assertLess(time.monotonic() - started, 10)

    def test_control_codes_are_removed(self) -> None:
        body = "printf '\\033[?2004l\\033]0;title\\007plain\\n'\n" + SHELL
        result = terminal.interact(self.fake(body), None, [], Deadline(20))
        self.assertIn("plain", result.stdout.splitlines())

    def test_without_password(self) -> None:
        result = terminal.interact(self.fake(SHELL), None, ["echo two-$((1 + 1))"], Deadline(20))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("two-2\n", result.stdout)

    def test_unexpected_password_prompt(self) -> None:
        result = terminal.interact(self.fake("printf 'Password: '\nread -r _\n"), None, [], Deadline(20))
        self.assertNotEqual(result.returncode, 0)

    def test_early_exit(self) -> None:
        for password in (None, "correct-value"):
            with self.subTest(password=password is not None):
                result = terminal.interact(self.fake("echo refused\n"), password, [], Deadline(20))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("refused", result.stdout)

    def test_message_that_looks_like_a_prompt(self) -> None:
        body = "printf 'line one\\ncost in $ '\nsleep 0.6\nprintf '\\nroot # '\nsleep 0.6\necho reminder\n" + SHELL
        result = terminal.interact(self.fake(body), None, ["echo three-$((1 + 2))"], Deadline(20))
        self.assertEqual(result.returncode, 0, result.stdout)
        for text in ("line one\n", "reminder\n", "three-3\n"):
            self.assertIn(text, result.stdout)

    def test_discarded_input_is_sent_again(self) -> None:
        with mock.patch.object(terminal, "RETRY_SECONDS", 0.3):
            result = terminal.interact(self.fake("read -r _\n" + SHELL), None, [], Deadline(20))
        self.assertEqual(result.returncode, 0, result.stdout)

    @unittest.skipUnless(shutil.which("bash"), "需要 bash")
    def test_prompt_with_control_sequences(self) -> None:
        prompt = r"\[\e]0;title\a\]\[\e[?2004h\e[01;32m\]user\[\e[00m\]\$ "
        body = f"PS1='{prompt}' exec bash --noprofile --norc -i\n"
        result = terminal.interact(self.fake(body), None, ["echo four-$((2 + 2))"], Deadline(20))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("four-4\n", result.stdout)

    def test_timeout_kills_the_process(self) -> None:
        command = self.fake('echo $$ >"$0.pid"\nexec sleep 60\n')
        started = time.monotonic()
        with self.assertRaises(Timeout):
            terminal.interact(command, None, [], Deadline(1))
        self.assertLess(time.monotonic() - started, 10)
        pid = int((self.directory / "login.pid").read_text(encoding="utf-8"))
        with self.assertRaises(ProcessLookupError):
            os.kill(pid, 0)


class CommandTest(unittest.TestCase):
    def test_console(self) -> None:
        self.assertEqual(terminal.console_command("bigred", True), ["login", "bigred"])
        self.assertEqual(terminal.console_command("bigred", False), ["login", "-f", "bigred"])
        self.assertEqual(
            terminal.console_command("bigred", False, wrap=True), ["script", "-qec", "login -f bigred", "/dev/null"]
        )

    def test_ssh(self) -> None:
        command = terminal.ssh_command("bigred", "/x/key")
        self.assertEqual(command[-1], "bigred@127.0.0.1")
        self.assertIn("-tt", command)
        self.assertEqual(command[command.index("-i") + 1], "/x/key")


class HomeSession(Session):
    """以替身 getent 把使用者的家目錄指到暫存目錄。"""

    image = ""

    def __init__(self, directory: Path):
        self.base = str(directory / "base")
        self.home = directory / "home"
        self.home.mkdir()
        stubs = directory / "bin"
        stubs.mkdir()
        entry = f"me:x:{os.getuid()}:{os.getgid()}::{self.home}:/bin/sh"
        (stubs / "getent").write_text(f"#!/bin/sh\n[ \"$2\" = me ] && echo '{entry}'\n", encoding="utf-8")
        (stubs / "getent").chmod(0o755)
        self._path = f"{stubs}{os.pathsep}{os.environ.get('PATH', os.defpath)}"

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        raise NotImplementedError

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        return execute(["env", f"PATH={self._path}", *command], deadline)

    def close(self) -> None:
        pass


@posix_only
@unittest.skipUnless(shutil.which("ssh-keygen"), "需要 ssh-keygen")
class KeyTest(Case):
    def setUp(self) -> None:
        super().setUp()
        self.session = HomeSession(self.directory)
        self.file = self.session.home / ".ssh" / "authorized_keys"
        self.key = Path(self.session.base) / "login-key" / "key"

    def login(self, user: str = "me", body: str = SHELL) -> subprocess.CompletedProcess:
        def open_terminal(command: list[str]) -> list[str]:
            self.assertEqual(command[0], "ssh")
            self.authorized = self.file.read_text(encoding="utf-8")
            self.public = self.key.with_name("key.pub").read_text(encoding="utf-8")
            self.modes = [path.stat().st_mode & 0o777 for path in (self.file.parent, self.file, self.key)]
            return self.fake(body)

        return terminal.login(self.session, open_terminal, user, "ssh", None, [], Deadline(20))

    def test_new_directory_is_removed(self) -> None:
        result = self.login()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.authorized, self.public)
        self.assertEqual(self.modes, [0o700, 0o600, 0o600])
        self.assertFalse(self.file.parent.exists())
        self.assertFalse(self.key.parent.exists())

    def test_existing_content_is_kept(self) -> None:
        self.file.parent.mkdir()
        for content in ("ssh-rsa AAAA old\n", "ssh-rsa AAAA old", ""):
            with self.subTest(content=content):
                self.file.write_text(content, encoding="utf-8")
                self.assertEqual(self.login().returncode, 0)
                self.assertIn(self.public, self.authorized.splitlines(keepends=True))
                self.assertEqual(self.file.read_text(encoding="utf-8"), content)

    def test_key_is_removed_after_failed_login(self) -> None:
        self.assertNotEqual(self.login(body="exit 255\n").returncode, 0)
        self.assertFalse(self.file.parent.exists())
        self.assertFalse(self.key.parent.exists())

    def test_unknown_user(self) -> None:
        self.assertNotEqual(self.login(user="nobody-here").returncode, 0)
        self.assertFalse(self.key.parent.exists())

    def test_password_is_only_for_console(self) -> None:
        with self.assertRaises(ValueError):
            terminal.login(self.session, list, "me", "ssh", "value", [], Deadline(20))


@posix_only
class LocalTest(unittest.TestCase):
    def test_put(self) -> None:
        with Local().create("ubuntu-24.04", {}, Deadline(20)) as session:
            session.put("values/env", b"first", Deadline(20))
            session.put("values/env", b"a\0b\n", Deadline(20))
            file = Path(session.base) / "values" / "env"
            self.assertEqual(file.read_bytes(), b"a\0b\n")
            self.assertEqual(file.stat().st_mode & 0o777, 0o600)
            self.assertEqual(file.parent.stat().st_mode & 0o777, 0o700)
            with self.assertRaises(CreateFailed):
                session.put("values/env/below", b"", Deadline(20))

    def test_defaults(self) -> None:
        with Local().create("ubuntu-24.04", {}, Deadline(20)) as session:
            session.reboot(Deadline(20))
            result = session.run_script(["sh", "-c", 'echo "$NAME"'], {"NAME": "value"}, Deadline(20))
            self.assertEqual(result.stdout, "value\n")
            with self.assertRaises(NotImplementedError):
                session.login("root", "console", None, [], Deadline(20))
            with self.assertRaises(NotImplementedError):
                session.clones(Deadline(20))


if __name__ == "__main__":
    unittest.main()
