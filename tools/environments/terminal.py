"""登入檢查的終端機互動（research.md R19）。

各層只提供「在目標內開終端機執行命令」的本機命令列。密碼只寫入 pty，不進命令列。
"""

import os
import re
import secrets
import select
import shlex
import signal
import struct
import subprocess
import time
from collections.abc import Callable

from tools.environments import Deadline, Session, Timeout

QUIET_SECONDS = 0.3  # 這段時間沒有輸出，才視為正在等待輸入
ECHO_OFF_SECONDS = 0.2  # 有些 login 先印提示才關閉回顯
RETRY_SECONDS = 3.0  # login 可能清掉先輸入的內容，所以重送標記；間隔逐次加倍
RETRY_LIMIT_SECONDS = 30.0
CLEANUP_SECONDS = 60  # 移除金鑰另有自己的時限，不受總時限影響
ROWS, COLUMNS = 50, 500  # 夠寬，輸入的命令才不會被折行

ESCAPES = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b\[[0-?]*[ -/]*[@-~]|\x1b[()][0-9A-Z]|\x1b[=>78]")
PASSWORD = re.compile(r"(?:^|\n)[^\n]{0,60}(?:password|密碼)[^\n:：]{0,40}[:：][ \t]*\Z", re.IGNORECASE)
INCORRECT = re.compile(r"^\s*(?:login incorrect|authentication failure)", re.IGNORECASE | re.MULTILINE)

# 以 root 執行 `sh -c PREPARE_KEY sh <使用者> <目錄>`：在目錄產生一次性金鑰並授權；目錄 MUST 不存在。
# 目錄內另記下原本沒有的項目，REMOVE_KEY 才能復原
PREPARE_KEY = r"""
set -eu
umask 077
entry=$(getent passwd "$1") || { echo "找不到使用者：$1" >&2; exit 1; }
owner=$(printf '%s\n' "$entry" | cut -d: -f3,4)
ssh=$(printf '%s\n' "$entry" | cut -d: -f6)/.ssh
file=$ssh/authorized_keys
mkdir -p "${2%/*}"
mkdir "$2"
ssh-keygen -q -t ed25519 -N '' -C provision-test-login -f "$2/key" >/dev/null
if [ ! -d "$ssh" ]; then
  : >"$2/new-directory"
  mkdir "$ssh"
  chown "$owner" "$ssh"
fi
if [ ! -e "$file" ]; then
  : >"$2/new-file"
  : >"$file"
  chown "$owner" "$file"
elif [ -n "$(tail -c 1 "$file")" ]; then
  : >"$2/no-newline"
  echo >>"$file"
fi
cat "$2/key.pub" >>"$file"
"""

# 參數同 PREPARE_KEY；只移除自己加入的那一行。可重複執行，準備到一半失敗時也能使用
REMOVE_KEY = r"""
set -eu
umask 077
export LC_ALL=C
[ -d "$2" ] || exit 0
if entry=$(getent passwd "$1"); then
  ssh=$(printf '%s\n' "$entry" | cut -d: -f6)/.ssh
  file=$ssh/authorized_keys
  if [ -f "$file" ] && [ -s "$2/key.pub" ]; then
    grep -vxF -f "$2/key.pub" "$file" >"$2/rest" || [ "$?" -eq 1 ]
    if [ -e "$2/no-newline" ]; then
      printf '%s' "$(cat "$2/rest")" >"$file"
    else
      cat "$2/rest" >"$file"
    fi
  fi
  if [ -e "$2/new-file" ] && [ -f "$file" ] && [ ! -s "$file" ]; then
    rm -f "$file"
  fi
  if [ -e "$2/new-directory" ]; then
    rmdir "$ssh" 2>/dev/null || :
  fi
fi
rm -rf "$2"
"""


def console_command(user: str, password: bool, wrap: bool = False) -> list[str]:
    """目標內以 root 執行的 console 登入；沒有密碼時由 root 代為登入。

    wrap 以 script 另開一層終端機：Ubuntu 26.04 的 `sudo login` 沒有輸出。
    """
    command = ["login", user] if password else ["login", "-f", user]
    return ["script", "-qec", shlex.join(command), "/dev/null"] if wrap else command


def ssh_command(user: str, key: str) -> list[str]:
    """目標內以 root 執行、連到目標自己的 SSH 登入；key 是目標內的私鑰路徑。"""
    options = [
        "BatchMode=yes",
        "ConnectTimeout=10",
        "StrictHostKeyChecking=no",
        "UserKnownHostsFile=/dev/null",
        "LogLevel=ERROR",
        "IdentitiesOnly=yes",
    ]
    return [
        *["ssh", "-tt", "-e", "none", "-F", "/dev/null", "-i", key],
        *[argument for option in options for argument in ("-o", option)],
        f"{user}@127.0.0.1",
    ]


def login(
    session: Session,
    open_terminal: Callable[[list[str]], list[str]],
    user: str,
    via: str,
    password: str | None,
    commands: list[str],
    deadline: Deadline,
    wrap: bool = False,
) -> subprocess.CompletedProcess:
    """各層 Session.login 的共同實作。

    open_terminal 把目標內的命令轉成「以 root 在目標的終端機執行它」的本機命令。
    """
    if via == "console":
        target = console_command(user, password is not None, wrap)
        return interact(open_terminal(target), password, commands, deadline)
    if via != "ssh" or password is not None:
        raise ValueError("via 只能是 console 或 ssh，且密碼只用於 console")
    directory = f"{session.base}/login-key"
    try:
        result = session.run(["sh", "-c", PREPARE_KEY, "sh", user, directory], {}, deadline)
        if result.returncode == 0:
            result = interact(open_terminal(ssh_command(user, f"{directory}/key")), None, commands, deadline)
    finally:
        removed = session.run(["sh", "-c", REMOVE_KEY, "sh", user, directory], {}, Deadline(CLEANUP_SECONDS))
    # 金鑰沒有移除就會影響之後的驗證，所以也算失敗
    return removed if result.returncode == 0 and removed.returncode != 0 else result


class _Terminal:
    """pty 的主控端與其中的程序。"""

    def __init__(self, process: subprocess.Popen, master: int, deadline: Deadline):
        self.process = process
        self.data = bytearray()
        self._master = master
        self._deadline = deadline
        self._closed = False

    @property
    def ended(self) -> bool:
        return self._closed or self.process.poll() is not None

    def text(self, start: int = 0) -> str:
        return self.data[start:].decode("utf-8", "replace").replace("\r", "")

    def read(self, seconds: float) -> bool:
        """最多等 seconds 秒；回傳是否讀到輸出。總時限用完時丟出 Timeout。"""
        timeout = min(seconds, self._deadline.remaining())
        if self._closed or not select.select([self._master], [], [], timeout)[0]:
            return False
        try:
            chunk = os.read(self._master, 65536)
        except OSError:  # Linux 在另一端全部關閉後回報 EIO
            chunk = b""
        self._closed = not chunk
        self.data += chunk
        return bool(chunk)

    def drain(self) -> None:
        while self.read(0.1):
            pass

    def send(self, line: str) -> None:
        data = f"{line}\n".encode()
        try:
            while data:
                data = data[os.write(self._master, data) :]
        except OSError:
            self._closed = True

    def wait_password(self) -> bool:
        while not PASSWORD.search(ESCAPES.sub("", self.text())):
            if self.ended:
                return False
            self.read(QUIET_SECONDS)
        return True

    def wait_shell(self, start: int, logging_in: bool = False) -> bool:
        """等到 shell 執行了標記命令；不依賴提示字元的樣子。start 是開始檢查的位置。"""
        token = secrets.token_hex(4)
        marks: list[str] = []
        due, interval = 0.0, RETRY_SECONDS
        while True:
            text = self.text(start)
            if any(mark in text for mark in marks):
                return True
            if self.ended or (logging_in and INCORRECT.search(ESCAPES.sub("", text))):
                return False
            if self.read(QUIET_SECONDS):
                continue
            if logging_in and PASSWORD.search(ESCAPES.sub("", self.text(start))):
                return False  # 再次要求密碼
            if time.monotonic() >= due:
                # 分成兩段輸入，回顯的內容就不會與輸出相同
                tail = f"{token}-{len(marks)}."
                marks.append(f"mark-{tail}")
                self.send(f"printf '%s%s\\n' mark- {tail}")
                due = time.monotonic() + interval
                interval = min(interval * 2, RETRY_LIMIT_SECONDS)


def _converse(terminal: _Terminal, password: str | None, commands: list[str], deadline: Deadline) -> bool:
    """登入、輸入命令並離開；回傳是否全部完成。"""
    start = 0
    if password is not None:
        if not terminal.wait_password():
            return False
        time.sleep(min(ECHO_OFF_SECONDS, deadline.remaining()))
        start = len(terminal.data)
        terminal.send(password)
    if not terminal.wait_shell(start, logging_in=True):
        return False
    for command in commands:
        start = len(terminal.data)
        terminal.send(command)
        if not terminal.wait_shell(start):
            return False
    terminal.send("exit")
    while not terminal.ended:
        terminal.read(QUIET_SECONDS)
    try:
        terminal.process.wait(deadline.remaining())
    except subprocess.TimeoutExpired:
        raise Timeout from None
    return True


def interact(
    command: list[str], password: str | None, commands: list[str], deadline: Deadline
) -> subprocess.CompletedProcess:
    """在新的 pty 執行本機命令 command，登入後逐行輸入 commands，最後輸入 exit。

    stdout 是終端機的全部輸出（含回顯與標記，去除 CR 與控制碼）。登入失敗或提早結束時結束碼不是 0；
    commands 本身的結束碼不影響結果。逾時就終止整個程序群組並丟出 Timeout。
    """
    # 只有 POSIX 有這些模組；在這裡載入，其他系統仍能載入各層
    import fcntl
    import pty
    import termios

    deadline.remaining()
    master, slave = pty.openpty()
    try:
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLUMNS, 0, 0))
            process = subprocess.Popen(
                command,
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env=os.environ | {"TERM": "dumb"},  # 減少控制碼
                start_new_session=True,
                preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0),
            )
        finally:
            os.close(slave)
        terminal = _Terminal(process, master, deadline)
        try:
            completed = _converse(terminal, password, commands, deadline)
            terminal.drain()
            code = process.poll()
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
    finally:
        os.close(master)
    output = ESCAPES.sub("", terminal.text())
    return subprocess.CompletedProcess(command, (code or 0) if completed else (code or 1), output, "")
