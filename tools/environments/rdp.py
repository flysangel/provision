"""遠端桌面的登入檢查（005 的 research.md R12、contracts/test-cases.md「流程」）。

各層只提供「標準輸入輸出接到目標 3389」的本機命令列。密碼只寫入用戶端的標準輸入，不進命令列。
"""

import os
import re
import secrets
import select
import shlex
import signal
import socket
import subprocess
import tempfile
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path

from tools.environments import Deadline, Session, Timeout, absent, execute

CLIENT = ["xfreerdp3", "/args-from:stdin"]
SIZE = "1280x800"
WINDOW = "provision-rdp"  # 用戶端視窗的標題，xdotool 以它找到視窗

LOGIN_SECONDS = 180  # 等待桌面的時限；密碼錯誤時用戶端不會結束，只能等到這裡
WINDOW_SECONDS = 60  # 等待輸入視窗取得焦點
ANSWER_SECONDS = 30  # 送出確認後等待輸入的結果
CONFIRM_SECONDS = 5  # 視窗還沒有結束時，重送確認的間隔
CLEANUP_SECONDS = 60  # 結束工作階段另有自己的時限，不受總時限影響
STOP_SECONDS = 5
POLL_SECONDS = 1.0
SETTLE_SECONDS = 1.0  # 視窗取得焦點後，輸入法還需要一點時間接上
KEY_SECONDS = 0.2  # 按鍵的間隔
ACCEPT_SECONDS = 0.2  # 轉送檢查是否要停止的間隔
LOG_CHARACTERS = 2000

# 下列片段在目標內以 root 執行。只處理 xrdp 的工作階段，不影響同一個使用者的其他登入
_IN_SESSION = """grep -qsz '^XRDP_SESSION=' "/proc/$pid/environ" """

# `sh -c FIND sh <使用者>`：桌面主程式與輸入法都在執行時，印出桌面主程式的 PID
FIND = rf"""
pgrep -u "$1" -x fcitx5 >/dev/null || exit 1
for pid in $(pgrep -u "$1" -x 'lxqt-session|xfce4-session'); do
  if {_IN_SESSION}; then
    echo "$pid"
    exit 0
  fi
done
exit 1
"""

# `bash -c RUN bash <使用者> <桌面主程式的 PID> <輸出檔> <命令>...`：以該使用者與桌面的環境逐一執行，最後印出輸出檔。
# 輸出寫入檔案而不是管道，留在背景的程式才不會讓呼叫端一直等待；setsid 讓它們不隨這次連線結束。
# 命令的結束碼不影響結果；工作階段已經不在時結束碼不是 0
RUN = r"""
user=$1 pid=$2 output=$3
shift 3
mapfile -d '' -t entries <"/proc/$pid/environ" || exit 1
environment=()
for entry in "${entries[@]}"; do
  if [[ $entry == *=* ]]; then environment+=("$entry"); fi
done
if [ "${#environment[@]}" -eq 0 ]; then
  echo "桌面工作階段已經結束" >&2
  exit 1
fi
uid=$(id -u "$user") && gid=$(id -g "$user") || exit 1
(umask 077 && mkdir -p "${output%/*}" && : >"$output") && chown "$uid" "$output" || exit 1
setsid --wait env -i "${environment[@]}" setpriv --reuid="$uid" --regid="$gid" --init-groups \
  bash -c 'cd; for command; do eval "$command"; done' bash "$@" </dev/null >"$output" 2>&1
cat "$output"
"""

# `sh -c FINISH sh <使用者> <工作目錄>`：結束工作階段的全部程序並刪除工作目錄；沒有工作階段時也能執行
FINISH = rf"""
session_pids() {{
  for pid in $(pgrep -u "$1" 2>/dev/null); do
    if {_IN_SESSION}; then echo "$pid"; fi
  done
}}
code=0 count=0 name=TERM
while found=$(session_pids "$1"); [ -n "$found" ]; do
  if [ "$count" -ge 40 ]; then
    echo "無法結束遠端桌面的工作階段" >&2
    code=1
    break
  fi
  if [ "$count" -ge 20 ]; then name=KILL; fi
  kill -s "$name" $found 2>/dev/null
  count=$((count + 1))
  sleep 0.5
done
rm -rf "$2" || code=1
exit "$code"
"""

# `perl -e FOCUS <標題>`：取得焦點的視窗或它的上層是這個標題時印出 focused，不是時印出 other。
# 桌面套件不含 xprop 或 xdotool，而 perl-base 一定存在，所以直接以 X11 協定詢問
FOCUS = r"""
use strict;
use warnings;
use Socket;
my $title = shift;
my ($number) = ($ENV{DISPLAY} // "") =~ /:(\d+)/ or die "沒有 DISPLAY\n";
my $x;
sub padded { my ($text) = @_; return $text . ("\0" x (-length($text) % 4)); }
sub receive {
  my ($size) = @_;
  my $data = "";
  while (length($data) < $size) {
    my $count = sysread($x, $data, $size - length($data), length($data));
    die "X 伺服器中斷連線\n" unless $count;
  }
  return $data;
}
sub request {
  my ($data) = @_;
  syswrite($x, $data);
  while (1) {
    my $reply = receive(32);
    my $type = unpack("C", $reply);
    return undef if $type == 0;
    return $reply . receive(4 * unpack("x4 V", $reply)) if $type == 1;
  }
}
my @keys;
if (open(my $file, "<:raw", $ENV{XAUTHORITY} || "$ENV{HOME}/.Xauthority")) {
  local $/;
  my $data = <$file> // "";
  while (length($data)) {
    my ($family, $address, $display, $name, $value, $rest) = unpack("n n/a* n/a* n/a* n/a* a*", $data);
    last unless defined $rest;
    push @keys, [$name, $value] if $display eq $number || $display eq "";
    $data = $rest;
  }
}
my $connected = 0;
for my $key (@keys, ["", ""]) {
  my ($name, $value) = @$key;
  socket($x, PF_UNIX, SOCK_STREAM, 0) or die "socket: $!\n";
  connect($x, sockaddr_un("/tmp/.X11-unix/X$number")) or die "connect: $!\n";
  syswrite($x, pack("a1 x v v v v x2", "l", 11, 0, length($name), length($value)) . padded($name) . padded($value));
  my ($status, $size) = unpack("C x5 v", receive(8));
  receive(4 * $size);
  if ($status == 1) { $connected = 1; last; }
  close($x);
}
die "X 伺服器拒絕連線\n" unless $connected;
my $reply = request(pack("C x v", 43, 1));
my $window = defined $reply ? unpack("x8 V", $reply) : 0;
while ($window > 1) {
  $reply = request(pack("C C v V V V V V", 20, 0, 6, $window, 39, 0, 0, 64));
  last unless defined $reply;
  if (substr($reply, 32, unpack("x16 V", $reply)) eq $title) { print "focused\n"; exit 0; }
  $reply = request(pack("C x v V", 15, 2, $window));
  last unless defined $reply;
  $window = unpack("x12 V", $reply);
}
print "other\n";
"""


class DesktopFailed(Exception):
    """虛擬畫面、登入或輸入失敗。

    login 把它轉成結束碼不是 0 的結果；直接使用 virtual_display 的呼叫端要自己處理。
    """


def missing_tools() -> list[str]:
    """缺少的本機工具；不執行它們。"""
    return absent([CLIENT[0], "Xvfb", "xdotool"])


def _stop(process: subprocess.Popen) -> None:
    """終止整個程序群組；不理會 TERM 時強制終止。"""
    for number in (signal.SIGTERM, signal.SIGKILL):
        if process.poll() is not None:
            return
        try:
            os.killpg(process.pid, number)
        except ProcessLookupError:
            pass
        try:
            process.wait(STOP_SECONDS)
        except subprocess.TimeoutExpired:
            pass


class Forward:
    """在 127.0.0.1 的隨機連接埠聽取，每個連線啟動一個 command 並轉送雙向內容；以 with 使用。"""

    def __init__(self, command: list[str], log: Path):
        self._command = command
        self._log = log
        self._stopping = threading.Event()
        self._lock = threading.Lock()
        self._connections: list[tuple[socket.socket, subprocess.Popen]] = []
        self._threads: list[threading.Thread] = []

    def __enter__(self) -> "Forward":
        self._listener = socket.create_server(("127.0.0.1", 0))
        self._listener.settimeout(ACCEPT_SECONDS)
        self.port = self._listener.getsockname()[1]
        self._acceptor = threading.Thread(target=self._accept, daemon=True)
        self._acceptor.start()
        return self

    def __exit__(self, *_: object) -> None:
        self._stopping.set()
        # 先等聽取的執行緒結束，之後就不會再有新的連線
        self._acceptor.join()
        self._listener.close()
        for connection, process in self._connections:
            self._shutdown(connection)
            _stop(process)
        for thread in self._threads:
            thread.join(STOP_SECONDS)
        for connection, _process in self._connections:
            connection.close()

    @staticmethod
    def _shutdown(connection: socket.socket) -> None:
        try:
            connection.shutdown(socket.SHUT_RDWR)
        except OSError:  # 另一端已經關閉
            pass

    def _accept(self) -> None:
        while not self._stopping.is_set():
            try:
                connection, _ = self._listener.accept()
            except TimeoutError:
                continue
            except OSError:
                return
            connection.settimeout(None)
            try:
                with self._log.open("ab") as log:
                    process = subprocess.Popen(
                        self._command,
                        stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE,
                        stderr=log,
                        start_new_session=True,
                    )
            except OSError as error:
                with self._log.open("a", encoding="utf-8") as log:
                    log.write(f"無法啟動轉送：{error}\n")
                connection.close()
                continue
            self._connections.append((connection, process))
            for target in (self._send, self._receive):
                thread = threading.Thread(target=target, args=(connection, process), daemon=True)
                self._threads.append(thread)
                thread.start()

    @staticmethod
    def _send(connection: socket.socket, process: subprocess.Popen) -> None:
        """用戶端到目標。"""
        try:
            while data := connection.recv(65536):
                process.stdin.write(data)
                process.stdin.flush()
        except (OSError, ValueError):
            pass
        try:
            process.stdin.close()
        except OSError:
            pass

    @classmethod
    def _receive(cls, connection: socket.socket, process: subprocess.Popen) -> None:
        """目標到用戶端。"""
        try:
            while data := process.stdout.read1(65536):
                connection.sendall(data)
        except (OSError, ValueError):
            pass
        cls._shutdown(connection)
        process.stdout.close()


@contextmanager
def virtual_display(log: Path, deadline: Deadline) -> Iterator[str]:
    """啟動 Xvfb 並給出它的 DISPLAY；編號由 Xvfb 自己選，所以可同時執行多個。"""
    deadline.remaining()
    reader, writer = os.pipe()
    try:
        try:
            with log.open("wb") as output:
                process = subprocess.Popen(
                    ["Xvfb", "-displayfd", str(writer), "-screen", "0", f"{SIZE}x24", "-nolisten", "tcp"],
                    stdin=subprocess.DEVNULL,
                    stdout=output,
                    stderr=output,
                    pass_fds=[writer],
                    start_new_session=True,
                )
        finally:
            os.close(writer)
        try:
            number = b""
            while not number.endswith(b"\n"):
                if not select.select([reader], [], [], deadline.remaining())[0]:
                    raise Timeout
                chunk = os.read(reader, 64)
                if not chunk:
                    raise DesktopFailed(f"Xvfb 無法啟動\n{log_tail(log)}")
                number += chunk
            yield f":{int(number)}"
        finally:
            _stop(process)
    finally:
        os.close(reader)


def _check_credentials(user: str, password: str) -> None:
    """用戶端的參數每行一個，所以換行會變成另一個參數；訊息不得含有值。"""
    if not password or any(character in value for value in (user, password) for character in "\r\n\0"):
        raise ValueError("rdp 需要密碼，且使用者名稱與密碼不得含有換行")


@contextmanager
def client(
    display: str, port: int, user: str, password: str, log: Path, seconds: int = 0
) -> Iterator[subprocess.Popen]:
    """啟動用戶端，連到 127.0.0.1 的 port；全部參數由標準輸入傳入，每行一個。離開時結束整個程序群組。

    seconds 是用戶端等伺服器回應的上限；0 是用戶端的預設值（FreeRDP 3 約 9 秒）。
    """
    _check_credentials(user, password)
    arguments = [
        f"/v:127.0.0.1:{port}",
        f"/u:{user}",
        f"/p:{password}",
        "/cert:ignore",
        f"/size:{SIZE}",
        f"/t:{WINDOW}",
        *([f"/timeout:{seconds * 1000}"] if seconds else []),
    ]
    with log.open("wb") as output:
        process = subprocess.Popen(
            CLIENT,
            stdin=subprocess.PIPE,
            stdout=output,
            stderr=output,
            env=os.environ | {"DISPLAY": display},
            start_new_session=True,
        )
    try:
        try:
            with process.stdin as stream:
                stream.write("".join(f"{argument}\n" for argument in arguments).encode())
        except BrokenPipeError:  # 用戶端已經結束，由等待桌面的步驟回報
            pass
        yield process
    finally:
        _stop(process)


def log_tail(log: Path, password: str = "") -> str:
    """紀錄檔的結尾；先遮蔽密碼再截短，才不會留下半個密碼。"""
    try:
        text = log.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    if password:
        text = text.replace(password, "***")
    return text.strip()[-LOG_CHARACTERS:]


def _pause(seconds: float, deadline: Deadline) -> None:
    time.sleep(min(seconds, deadline.remaining()))


def _until[T](check: Callable[[Deadline], T | None], seconds: float, deadline: Deadline) -> T | None:
    """重複 check 直到有結果；超過 seconds 時為 None，總時限用完時丟出 Timeout。"""
    limit = Deadline(min(seconds, deadline.remaining()))
    while True:
        try:
            if (value := check(limit)) is not None:
                return value
            _pause(POLL_SECONDS, limit)
        except Timeout:
            deadline.remaining()
            return None


class _Desktop:
    """已登入的桌面工作階段。"""

    def __init__(self, session: Session, user: str, pid: str, work: str, display: str, deadline: Deadline):
        self._session = session
        self._user = user
        self._pid = pid
        self._work = work
        self._display = display
        self._deadline = deadline

    def run(self, name: str, commands: list[str], deadline: Deadline | None = None) -> str:
        """在桌面的環境逐一執行 commands；回傳它們的輸出，同時留在工作目錄的 name。"""
        command = ["bash", "-c", RUN, "bash", self._user, self._pid, f"{self._work}/{name}", *commands]
        result = self._session.run(command, {}, deadline or self._deadline)
        if result.returncode != 0:
            raise DesktopFailed(f"無法在桌面執行命令：{result.stderr.strip()}")
        return result.stdout

    def _xdotool(self, *arguments: str) -> str:
        result = execute(["env", f"DISPLAY={self._display}", "xdotool", *arguments], self._deadline)
        if result.returncode != 0:
            raise DesktopFailed(f"xdotool {arguments[0]} 失敗：{result.stderr.strip()}")
        return result.stdout

    def _focus(self, mark: str, limit: Deadline) -> list[str]:
        return self.run("focus", [shlex.join(["perl", "-e", FOCUS, mark])], limit).splitlines()

    def type(self, keys: list[str]) -> str:
        """開啟文字輸入視窗、送出 keys 與確認；回傳收到的文字。"""
        mark = f"provision-input-{secrets.token_hex(4)}"
        dialog = shlex.join(["zenity", "--entry", f"--title={mark}", f"--text={mark}"])
        # 在背景等待；結果另起一行寫入同一個輸出檔，與 zenity 的警告以 mark 區別
        self.run(
            "input",
            [f"(if text=$({dialog}); then printf '\\n%s\\n' \"{mark}=$text\"; else printf '\\n%s\\n' '{mark}!'; fi) &"],
        )

        def content(limit: Deadline) -> str:
            return self._session.run(["cat", f"{self._work}/input"], {}, limit).stdout

        def focused(limit: Deadline) -> bool | None:
            return True if "focused" in self._focus(mark, limit) else None

        def answer(limit: Deadline) -> re.Match | None:
            return re.search(rf"^{mark}([=!])(.*)\n", content(limit), re.MULTILINE)

        # 虛擬畫面沒有視窗管理員，要自己把焦點交給用戶端
        windows = self._xdotool("search", "--onlyvisible", "--name", f"^{WINDOW}$").split()
        if not windows:
            raise DesktopFailed("找不到用戶端的視窗")
        self._xdotool("windowfocus", windows[0])
        if not _until(focused, WINDOW_SECONDS, self._deadline):
            raise DesktopFailed(f"文字輸入視窗沒有出現或沒有取得焦點\n{content(self._deadline)}".rstrip())
        _pause(SETTLE_SECONDS, self._deadline)
        for key in keys:
            self._xdotool("key", key)
            _pause(KEY_SECONDS, self._deadline)
        # 實測時曾有一次送出確認後視窗沒有結束，原因不明，所以重送。只重送確認而不重送文字，不會掩蓋錯誤的輸入
        found = None
        for _ in range(ANSWER_SECONDS // CONFIRM_SECONDS):
            self._xdotool("key", "Return")
            if found := _until(answer, CONFIRM_SECONDS, self._deadline):
                break
        if found is None:
            state = "有焦點" if "focused" in self._focus(mark, self._deadline) else "沒有焦點"
            raise DesktopFailed(f"送出確認後，文字輸入視窗沒有結束（{state}）")
        if found[1] != "=":
            raise DesktopFailed(f"文字輸入視窗沒有送出文字\n{content(self._deadline)}".rstrip())
        return found[2]


def _wait_desktop(session: Session, client: subprocess.Popen, user: str, deadline: Deadline) -> str:
    """等到桌面主程式與輸入法都在執行；回傳桌面主程式的 PID。超過時限或總時限用完都是登入失敗。"""

    def find(limit: Deadline) -> str | None:
        if client.poll() is not None:
            raise DesktopFailed(f"用戶端提早結束（結束碼 {client.returncode}）")
        result = session.run(["sh", "-c", FIND, "sh", user], {}, limit)
        return (result.stdout.strip() or None) if result.returncode == 0 else None

    try:
        pid = _until(find, LOGIN_SECONDS, deadline)
    except Timeout:
        pid = None
    if pid is None:
        raise DesktopFailed("時限內沒有進入桌面")
    return pid


def login(
    session: Session,
    forward_command: list[str],
    user: str,
    password: str,
    commands: list[str],
    keys: list[str] | None,
    deadline: Deadline,
) -> subprocess.CompletedProcess:
    """以遠端桌面登入 user，執行 commands，有 keys 時在桌面的文字輸入視窗輸入，最後結束工作階段。

    forward_command 是本機命令列，每個連線啟動一個，它的標準輸入輸出接到目標的 3389。
    stdout 是 commands 的輸出，以及有 keys 時的一行 `input: <收到的文字>`。登入、輸入或結束工作階段失敗時
    結束碼不是 0，原因在 stderr；commands 的結束碼不影響結果。登入後總時限用完時丟出 Timeout。
    """
    _check_credentials(user, password)
    deadline.remaining()
    output = ""
    with tempfile.TemporaryDirectory(prefix="provision-rdp-") as directory:
        logs = Path(directory)
        try:
            with (
                Forward(forward_command, logs / "forward.log") as forward,
                virtual_display(logs / "display.log", deadline) as display,
                client(display, forward.port, user, password, logs / "client.log") as process,
            ):
                work = f"{session.base}/rdp-{secrets.token_hex(4)}"
                try:
                    pid = _wait_desktop(session, process, user, deadline)
                    desktop = _Desktop(session, user, pid, work, display, deadline)
                    if commands:
                        output = desktop.run("commands", commands)
                    if keys:
                        text = desktop.type(keys)
                        separator = "" if not output or output.endswith("\n") else "\n"
                        output += f"{separator}input: {text}\n"
                finally:
                    finished = session.run(["sh", "-c", FINISH, "sh", user, work], {}, Deadline(CLEANUP_SECONDS))
        except DesktopFailed as error:
            details = [str(error)]
            for name in ("client", "forward"):
                if text := log_tail(logs / f"{name}.log", password):
                    details.append(f"{name}：\n{text}")
            return subprocess.CompletedProcess(CLIENT, 1, output, "\n".join(details) + "\n")
    # 工作階段沒有結束就會影響之後的登入與驗證，所以也算失敗
    return subprocess.CompletedProcess(CLIENT, finished.returncode, output, finished.stderr)
