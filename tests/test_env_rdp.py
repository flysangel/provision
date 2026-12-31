"""遠端桌面登入的測試：用戶端、虛擬畫面、xdotool 與目標都是替身（US1-1、SC-001）。"""

import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from collections.abc import Callable
from pathlib import Path
from unittest import mock

from tests.support import posix_only
from tools.environments import Deadline, Session, Timeout, execute, rdp

PASSWORD = "correct-value"
KEYS = ["ctrl+space", "s", "u", "3", "c", "l", "3", "Return"]
ECHO = [sys.executable, "-c", "import os\nwhile data := os.read(0, 65536): os.write(1, data)"]


class Case(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.bin, self.log, self.tmp = (self.root / name for name in ("bin", "log", "tmp"))
        for directory in (self.bin, self.log, self.tmp):
            directory.mkdir()

    def stub(self, name: str, body: str) -> None:
        file = self.bin / name
        file.write_text(f"#!/bin/sh\nLOG={shlex.quote(str(self.log))}\n{body}\n", encoding="utf-8")
        file.chmod(0o755)

    def patch(self, *patches: object) -> None:
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)


class Target(Session):
    """替身的目標：依片段回應，並把步驟寫入與本機替身相同的紀錄。"""

    image = ""
    base = "/base"

    def __init__(self, log: Path):
        self._log = log
        self.calls: list[list[str]] = []
        self.ready = True
        self.focused = True
        self.output = "one\n"
        self.answer = "=你好"
        self.confirmed = 0  # 收到幾次確認後，文字輸入視窗才結束
        self.finish = 0
        self.run_error: Exception | None = None
        self._mark = ""

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        raise NotImplementedError

    def close(self) -> None:
        pass

    def _event(self, name: str) -> None:
        with (self._log / "events").open("a", encoding="utf-8") as events:
            events.write(f"{name}\n")

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        deadline.remaining()
        self.calls.append(command)
        code, stdout = self._respond(command)
        return subprocess.CompletedProcess(command, code, stdout, "")

    def _respond(self, command: list[str]) -> tuple[int, str]:
        if command[0] == "cat":
            confirmed = (self._log / "events").read_text(encoding="utf-8").count("xdotool key Return\n")
            return 0, f"warning\n\n{self._mark}{self.answer}\n" if confirmed >= self.confirmed else "warning\n"
        snippet = command[2]
        if snippet == rdp.FIND:
            # 等用戶端的替身收完參數，步驟的順序才固定
            if not self.ready or not (self._log / "stdin").exists():
                return 1, ""
            self._event("desktop")
            return 0, "4321\n"
        if snippet == rdp.FINISH:
            self._event("finish")
            return self.finish, ""
        assert snippet == rdp.RUN
        name = command[6].rpartition("/")[2]
        self._event(name)
        if name == "commands":
            if self.run_error:
                raise self.run_error
            return 0, self.output
        if name == "input":
            self._mark = re.search(r"provision-input-\w+", command[7])[0]
            return 0, ""
        return 0, "focused\n" if self.focused else "other\n"


@posix_only
class LoginTest(Case):
    def setUp(self) -> None:
        super().setUp()
        self.patch(
            mock.patch.dict(os.environ, {"PATH": f"{self.bin}{os.pathsep}{os.environ.get('PATH', os.defpath)}"}),
            mock.patch.object(tempfile, "tempdir", str(self.tmp)),
            *(mock.patch.object(rdp, name, 0.01) for name in ("POLL_SECONDS", "SETTLE_SECONDS", "KEY_SECONDS")),
        )
        self.stub(
            "Xvfb",
            'echo Xvfb >>"$LOG/events"\necho $$ >>"$LOG/pids"\necho "$*" >>"$LOG/arguments"\n'
            '[ "$1" = -displayfd ] || exit 1\necho 7 >&"$2"\nexec sleep 60',
        )
        self.stub_client("exec sleep 60")
        self.stub(
            "xdotool",
            'echo "xdotool $*" >>"$LOG/events"\necho "$DISPLAY" >>"$LOG/displays"\n'
            'if [ "$1" = search ]; then echo 42; fi',
        )
        self.target = Target(self.log)

    def stub_client(self, ending: str) -> None:
        self.stub(
            "xfreerdp3",
            'echo xfreerdp3 >>"$LOG/events"\necho $$ >>"$LOG/pids"\necho "$*" >>"$LOG/arguments"\n'
            'echo "$DISPLAY" >>"$LOG/displays"\ncat >"$LOG/stdin.new"\nmv "$LOG/stdin.new" "$LOG/stdin"\n' + ending,
        )

    def login(self, keys: list[str] | None = None, seconds: float = 30) -> subprocess.CompletedProcess:
        return rdp.login(self.target, ECHO, "bigred", PASSWORD, ["locale", "id"], keys, Deadline(seconds))

    def lines(self, name: str) -> list[str]:
        return (self.log / name).read_text(encoding="utf-8").splitlines()

    def assert_clean(self) -> None:
        """結束了目標的工作階段，也沒有留下本機的程序與暫存目錄。"""
        self.assertEqual(self.lines("events")[-1], "finish")
        self.assertEqual(self.lines("events").count("finish"), 1)
        self.assertEqual(list(self.tmp.iterdir()), [])
        pids = self.lines("pids")
        self.assertEqual(len(pids), 2)
        for pid in pids:
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid), 0)

    def test_steps(self) -> None:
        result = self.login(KEYS)
        self.assertEqual((result.returncode, result.stdout), (0, "one\ninput: 你好\n"), result.stderr)
        search = "xdotool search --onlyvisible --name ^provision-rdp$"
        self.assertEqual(
            self.lines("events"),
            [
                *["Xvfb", "xfreerdp3", "desktop", "commands", "input", search, "xdotool windowfocus 42", "focus"],
                *[f"xdotool key {key}" for key in [*KEYS, "Return"]],
                "finish",
            ],
        )
        self.assertEqual(set(self.lines("displays")), {":7"})
        self.assert_clean()

        [run] = [call for call in self.target.calls if call[2:3] == [rdp.RUN] and call[6].endswith("/commands")]
        self.assertEqual((run[4:6], run[7:]), (["bigred", "4321"], ["locale", "id"]))
        finish = self.target.calls[-1]
        self.assertEqual(finish[4], "bigred")
        self.assertEqual(run[6], f"{finish[5]}/commands")

    def test_password_is_only_in_stdin(self) -> None:
        result = self.login(KEYS)
        arguments = self.lines("stdin")
        self.assertRegex(arguments[0], r"^/v:127\.0\.0\.1:\d+$")
        for expected in ("/u:bigred", f"/p:{PASSWORD}", "/cert:ignore"):
            self.assertIn(expected, arguments)
        self.assertIn("/args-from:stdin", self.lines("arguments"))
        self.assertNotIn(PASSWORD, "\n".join(self.lines("arguments") + self.lines("events")))
        self.assertNotIn(PASSWORD, repr(self.target.calls))
        self.assertNotIn(PASSWORD, repr(result))

    def test_output_without_input(self) -> None:
        for output in ("one\n", "no newline", ""):
            with self.subTest(output=output):
                self.target.output = output
                self.assertEqual(self.login().stdout, output)
        self.assertNotIn("xdotool", "\n".join(self.lines("events")))

    def test_input_is_on_its_own_line(self) -> None:
        self.target.output = "no newline"
        self.target.answer = "="
        self.assertEqual(self.login(KEYS).stdout, "no newline\ninput: \n")

    def test_client_exits_early(self) -> None:
        self.target.ready = False
        self.stub_client(f"echo 'refused {PASSWORD}'\nexit 131")
        result = self.login()
        self.assertEqual(result.returncode, 1)
        self.assertIn("131", result.stderr)
        self.assertIn("refused ***", result.stderr)
        self.assertNotIn(PASSWORD, repr(result))
        self.assert_clean()

    def test_login_timeout_is_a_failed_login(self) -> None:
        """時限或總時限先到，都是登入失敗而不是逾時。"""
        self.target.ready = False
        for limit, seconds in ((1, 30), (30, 1)):
            with self.subTest(limit=limit), mock.patch.object(rdp, "LOGIN_SECONDS", limit):
                for name in ("events", "pids", "stdin"):
                    (self.log / name).unlink(missing_ok=True)
                result = self.login(seconds=seconds)
                self.assertEqual(result.returncode, 1)
                self.assertIn("沒有進入桌面", result.stderr)
                self.assert_clean()

    def test_error_in_commands_cleans_up(self) -> None:
        for error in (Timeout(), KeyboardInterrupt()):
            with self.subTest(type(error).__name__):
                for name in ("events", "pids", "stdin"):
                    (self.log / name).unlink(missing_ok=True)
                self.target.run_error = error
                with self.assertRaises(type(error)):
                    self.login()
                self.assert_clean()

    def test_input_window_fails(self) -> None:
        self.target.focused = False
        with mock.patch.object(rdp, "WINDOW_SECONDS", 0.2):
            result = self.login(KEYS)
        self.assertEqual((result.returncode, result.stdout), (1, "one\n"))
        self.assertNotIn("xdotool key", "\n".join(self.lines("events")))
        self.assert_clean()

    def test_lost_confirmation_is_sent_again(self) -> None:
        with mock.patch.object(rdp, "ANSWER_SECONDS", 3), mock.patch.object(rdp, "CONFIRM_SECONDS", 1):
            self.target.confirmed = 3  # KEYS 自己有一個 Return，所以是第二次送出確認時
            result = self.login(KEYS)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.lines("events").count("xdotool key Return"), 3)
            # 只重送確認，不重送文字
            self.assertEqual(self.lines("events").count("xdotool key s"), 1)
            self.target.confirmed = 99
            result = self.login(KEYS)
        self.assertEqual(result.returncode, 1)
        self.assertIn("沒有結束（有焦點）", result.stderr)

    def test_input_is_cancelled(self) -> None:
        self.target.answer = "!"
        self.assertEqual(self.login(KEYS).returncode, 1)
        self.assert_clean()

    def test_session_that_does_not_end(self) -> None:
        self.target.finish = 1
        self.assertEqual(self.login().returncode, 1)
        self.assert_clean()

    def test_display_does_not_start(self) -> None:
        self.stub("Xvfb", "echo 'no display' >&2\nexit 1")
        result = self.login()
        self.assertEqual(result.returncode, 1)
        self.assertIn("no display", result.stderr)
        self.assertEqual(self.target.calls, [], "還沒有連線，不必處理目標")
        self.assertEqual(list(self.tmp.iterdir()), [])


class ArgumentTest(Case):
    def test_invalid_password(self) -> None:
        for value in ("", f"{PASSWORD}\n/v:other", f"{PASSWORD}\r"):
            with self.subTest(empty=not value), self.assertRaises(ValueError) as caught:
                rdp.login(Target(self.log), ECHO, "bigred", value, [], None, Deadline(5))
            self.assertNotIn(PASSWORD, str(caught.exception))

    def test_missing_tools(self) -> None:
        with mock.patch.dict(os.environ, {"PATH": str(self.bin)}):
            self.assertEqual(rdp.missing_tools(), ["xfreerdp3", "Xvfb", "xdotool"])

    @posix_only
    def test_tools_are_not_executed(self) -> None:
        for name in ("xfreerdp3", "Xvfb"):
            self.stub(name, ': >"$LOG/executed"')
        with mock.patch.dict(os.environ, {"PATH": str(self.bin)}):
            self.assertEqual(rdp.missing_tools(), ["xdotool"])
        self.assertEqual(list(self.log.iterdir()), [])


def running(pid: int) -> bool:
    """程序仍在執行；已經結束但還沒有被回收的不算。"""
    try:
        os.kill(pid, 0)
        stat = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8", errors="replace")
    except ProcessLookupError:
        return False
    except OSError:  # 沒有 /proc 的系統
        return True
    return stat.rpartition(")")[2].split()[0] != "Z"


@posix_only
class ClientTest(Case):
    """windows_vm.py 也使用的公開部分。"""

    def setUp(self) -> None:
        super().setUp()
        self.patch(mock.patch.dict(os.environ, {"PATH": f"{self.bin}{os.pathsep}{os.environ.get('PATH', os.defpath)}"}))
        # 子程序代表用戶端啟動的其他程序；紀錄檔都寫好後才讓 stdin 出現
        self.stub(
            "xfreerdp3",
            'echo "$*" >"$LOG/arguments"\necho "$DISPLAY" >"$LOG/display"\ncat >"$LOG/stdin.new"\n'
            'sleep 60 &\necho $! >"$LOG/child"\nmv "$LOG/stdin.new" "$LOG/stdin"\nwait',
        )

    def read(self, name: str) -> str:
        return (self.log / name).read_text(encoding="utf-8")

    def wait_until(self, check: Callable[[], bool]) -> None:
        limit = time.monotonic() + 10
        while not check():
            self.assertLess(time.monotonic(), limit)
            time.sleep(0.01)

    def test_arguments_and_end(self) -> None:
        with rdp.client(":7", 1234, "bigred", PASSWORD, self.root / "client.log") as process:
            self.wait_until((self.log / "stdin").exists)
            self.assertIsNone(process.poll())
            child = int(self.read("child"))
        self.assertIsNotNone(process.poll())
        self.wait_until(lambda: not running(child))

        arguments = self.read("stdin").splitlines()
        for expected in ("/v:127.0.0.1:1234", "/u:bigred", f"/p:{PASSWORD}"):
            self.assertIn(expected, arguments)
        self.assertFalse([argument for argument in arguments if argument.startswith("/timeout")])
        self.assertEqual(self.read("arguments"), "/args-from:stdin\n")
        self.assertEqual(self.read("display"), ":7\n")
        self.assertNotIn(PASSWORD, repr(process.args))

    def test_invalid_values(self) -> None:
        cases = [("bigred", ""), ("bigred\n/v:other", PASSWORD)]
        cases += [("bigred", f"{PASSWORD}{separator}/v:other") for separator in "\r\n\0"]
        for index, (user, password) in enumerate(cases):
            with self.subTest(index=index), self.assertRaises(ValueError) as caught:
                with rdp.client(":7", 1234, user, password, self.root / "client.log"):
                    self.fail("不可啟動用戶端")
            for value in (PASSWORD, "bigred", "other"):
                self.assertNotIn(value, str(caught.exception))
        self.assertFalse((self.root / "client.log").exists())

    def test_display_failure_is_public(self) -> None:
        self.stub("Xvfb", "echo 'no display' >&2\nexit 1")
        with self.assertRaisesRegex(rdp.DesktopFailed, "no display"):
            with rdp.virtual_display(self.root / "display.log", Deadline(10)):
                self.fail("虛擬畫面不應啟動")


class LogTailTest(Case):
    def test_password_is_masked_before_truncation(self) -> None:
        log = self.root / "client.log"
        log.write_text(f"/p:{PASSWORD}\n", encoding="utf-8")
        self.assertEqual(rdp.log_tail(log, PASSWORD), "/p:***")
        # 截短的位置落在密碼中間時，也不可留下半個密碼
        log.write_text(PASSWORD + "x" * (rdp.LOG_CHARACTERS - 5), encoding="utf-8")
        self.assertEqual(rdp.log_tail(log, PASSWORD), "***" + "x" * (rdp.LOG_CHARACTERS - 5))

    def test_missing_log(self) -> None:
        self.assertEqual(rdp.log_tail(self.root / "none", PASSWORD), "")


@posix_only
class ForwardTest(Case):
    def test_each_connection_has_its_own_command(self) -> None:
        with rdp.Forward(ECHO, self.log / "forward") as forward:
            first, second = (socket.create_connection(("127.0.0.1", forward.port), 10) for _ in range(2))
            with first, second:
                data = bytes(range(256)) * 40
                for connection, content in ((first, data), (second, b"second")):
                    connection.sendall(content)
                    received = b""
                    while len(received) < len(content) and (chunk := connection.recv(65536)):
                        received += chunk
                    self.assertEqual(received, content)
            port = forward.port
        with self.assertRaises(OSError):
            socket.create_connection(("127.0.0.1", port), 2).close()

    def test_command_ends(self) -> None:
        command = [sys.executable, "-c", "import sys; sys.stderr.write('unreachable')"]
        with (
            rdp.Forward(command, self.log / "forward") as forward,
            socket.create_connection(("127.0.0.1", forward.port), 10) as connection,
        ):
            self.assertEqual(connection.recv(1), b"")
        self.assertEqual((self.log / "forward").read_text(encoding="utf-8"), "unreachable")

    def test_close_stops_a_waiting_command(self) -> None:
        started = time.monotonic()
        with rdp.Forward(["sleep", "60"], self.log / "forward") as forward:
            with socket.create_connection(("127.0.0.1", forward.port), 10):
                while not forward._connections:
                    self.assertLess(time.monotonic() - started, 10)
                    time.sleep(0.01)
        self.assertLess(time.monotonic() - started, 15)
        self.assertIsNotNone(forward._connections[0][1].returncode)


@unittest.skipUnless(sys.platform == "linux", "需要 Linux 的 /proc")
class SnippetTest(Case):
    """目標內的片段。"""

    @unittest.skipUnless(all(map(shutil.which, ("bash", "setsid"))), "需要 bash 與 setsid")
    def test_run(self) -> None:
        import pwd

        # 不需要 root：略過切換使用者的選項，直接執行命令
        self.stub("setpriv", 'while [ "${1#--}" != "$1" ]; do shift; done\nexec "$@"')
        environment = {
            "PATH": f"{self.bin}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
            "HOME": str(self.tmp),
            "VALUE": "two  words\nsecond=line",
        }
        desktop = subprocess.Popen(["sleep", "60"], env=environment)
        self.addCleanup(desktop.wait)
        self.addCleanup(desktop.kill)
        output = self.root / "work" / "commands"
        user = pwd.getpwuid(os.getuid()).pw_name
        commands = ['printf "%s\\n" "$VALUE"', "pwd", "cd /", "pwd", "false", "echo error >&2", 'sleep 30 & echo "$!"']
        command = ["bash", "-c", rdp.RUN, "bash", user, str(desktop.pid), str(output), *commands]

        started = time.monotonic()
        result = execute(command, Deadline(20))
        self.assertLess(time.monotonic() - started, 15, "背景程式不可讓命令一直等待")
        self.assertEqual(result.returncode, 0, result.stderr)
        *lines, background = result.stdout.splitlines()
        os.kill(int(background), 9)  # 仍在執行；已經結束時會丟出例外
        self.assertEqual(lines, ["two  words", "second=line", str(self.tmp), "/", "error"])
        self.assertEqual(output.read_text(encoding="utf-8"), result.stdout)
        self.assertEqual(output.parent.stat().st_mode & 0o777, 0o700)

        command[7:] = ["exit 3"]
        self.assertEqual(execute(command, Deadline(20)).returncode, 0, "命令的結束碼不影響結果")
        command[5] = "0"
        self.assertNotEqual(execute(command, Deadline(20)).returncode, 0, "工作階段已經不在")

    @unittest.skipUnless(shutil.which("pgrep"), "需要 pgrep")
    def test_find_and_finish_without_a_session(self) -> None:
        work = self.root / "work"
        work.mkdir()
        user = "provision-no-such-user"
        self.assertNotEqual(execute(["sh", "-c", rdp.FIND, "sh", user], Deadline(20)).returncode, 0)
        result = execute(["sh", "-c", rdp.FINISH, "sh", user, str(work)], Deadline(20))
        self.assertEqual((result.returncode, result.stdout), (0, ""), result.stderr)
        self.assertFalse(work.exists())

    def test_finish_only_ends_the_remote_desktop(self) -> None:
        base = {"PATH": os.environ.get("PATH", os.defpath)}
        inside = subprocess.Popen(["sleep", "60"], env=base | {"XRDP_SESSION": "1"})
        outside = subprocess.Popen(["sleep", "60"], env=base)
        for process in (inside, outside):
            self.addCleanup(process.wait)
            self.addCleanup(process.kill)
        # 只列出這兩個程序，不影響這台機器上的其他工作階段
        self.stub("pgrep", f"echo {inside.pid}\necho {outside.pid}")
        with mock.patch.dict(os.environ, {"PATH": f"{self.bin}{os.pathsep}{base['PATH']}"}):
            result = execute(["sh", "-c", rdp.FINISH, "sh", "me", str(self.root / "work")], Deadline(30))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNotNone(inside.poll())
        self.assertIsNone(outside.poll())

    @unittest.skipUnless(all(map(shutil.which, ("perl", "Xvfb"))), "需要 perl 與 Xvfb")
    def test_focus_talks_to_a_real_server(self) -> None:
        deadline = Deadline(30)
        with rdp.virtual_display(self.log / "display", deadline) as display:
            command = ["env", f"DISPLAY={display}", f"HOME={self.tmp}", "perl", "-e", rdp.FOCUS, "title"]
            result = execute(command, deadline)
        self.assertEqual((result.returncode, result.stdout), (0, "other\n"), result.stderr)


if __name__ == "__main__":
    unittest.main()
