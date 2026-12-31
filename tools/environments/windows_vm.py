"""Windows 的實測環境：QEMU 與 KVM，經虛擬序列埠下令與讀回（specs/006-windows-system-settings/research.md R9 到 R11）。

底層由 tools/windows_image.py 以本模組的 Machine、Agent、answer_disc 等建立；實測只把它當作唯讀底層，
每個工作階段使用全新的 overlay、光碟、SSH 金鑰與發佈站台。
VM 內的程式在 tools/environments/windows/；序列埠協定寫在 agent.ps1 開頭，兩端 MUST 一致。
"""

import base64
import binascii
import contextlib
import hashlib
import json
import math
import os
import re
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import threading
import time
import uuid
import zlib
from collections.abc import Callable, Iterator
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path, PurePosixPath
from urllib.parse import urlsplit
from xml.sax.saxutils import escape

from tools import records
from tools.environments import CreateFailed, Deadline, RebootFailed, Timeout, absent, execute, rdp
from tools.environments.vm import KVM, _free_port, _tool
from tools.scripts import ROOT
from tools.windows_scripts import VERIFY_SUFFIX, load_platforms

TOOLS = ["qemu-system-x86_64", "qemu-img", "genisoimage", "ssh", "ssh-keygen"]
TPM_TOOLS = ["swtpm"]
RDP_TOOLS = [rdp.CLIENT[0], "Xvfb"]
TPM_FIRMWARE = "uefi-tpm"
# 帶 Secure Boot 的 OVMF 程式與已登錄微軟金鑰的變數範本；使用第一組都存在的
OVMF = [
    (Path("/usr/share/OVMF/OVMF_CODE_4M.secboot.fd"), Path("/usr/share/OVMF/OVMF_VARS_4M.ms.fd")),
    (Path("/usr/share/OVMF/OVMF_CODE.secboot.fd"), Path("/usr/share/OVMF/OVMF_VARS.ms.fd")),
]
GUEST = Path(__file__).with_name("windows")

# 底層目錄內的檔案；VARS 與 TPM 只有 uefi-tpm 才有
BASE_DISK = "base.qcow2"
BASE_INFO = "base.json"
PASSWORD = "password"
VARS = "vars.fd"
TPM = "tpm"

DISK_SIZE = "64G"  # Windows 11 的最低需求；qcow2 只佔用實際寫入的量
MEMORY = 4096  # MiB，Windows 11 的最低需求

# 下列名稱與 VM 內的程式一致
STAGE_LABEL = "PROVISION"
ANSWER_LABEL = "PROVISIONSETUP"
AGENT_ROOT = r"C:\provision-agent"
SYSTEM = r"C:\Windows\System32"
POWERSHELL = rf"{SYSTEM}\WindowsPowerShell\v1.0\powershell.exe"
SHUTDOWN = rf"{SYSTEM}\shutdown.exe"
POWERSHELL_FILE = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"]

REQUEST_MARK = b"#PVQ1 "
RESPONSE_MARK = b"#PVR1 "
HELLO_ID = "0" * 32
PIECE = 65536  # 一次讀回的輸出位元組數
MAX_BUFFER = 1 << 20  # 沒有換行的資料超過這個長度就丟棄
MAX_REPLY = 4 << 20  # 解壓縮後的上限

SOCKET_SECONDS = 0.5
SEND_SECONDS = 10
ANSWER_SECONDS = 20  # 沒有收到回應時重送的間隔
POLL_SECONDS = 1
POLL_ERRORS = 5
START_SECONDS = 120  # 受測腳本從下令到開始執行的上限
DESKTOP_SECONDS = 600  # 等自動登入完成的上限
NETWORK_SECONDS = 60  # 開機後等網路的上限；受測設定可能讓網路無法使用，所以逾時仍繼續
RESEND_SECONDS = 60  # 要求重開機後仍是同一次開機時，再次要求的間隔
REBOOT_SECONDS = 900
LOGIN_SECONDS = 60  # 重開機後 sshd 可能較晚啟動
ATTEMPT_SECONDS = 20
TERMINAL_SECONDS = 60  # 有終端機的 SSH 登入，包含登入時執行的提醒
CLIENT_SECONDS = 5  # 兩個遠端桌面用戶端的間隔；同一瞬間連線時 Windows 10 偶爾會拒絕其中一個
# 用戶端等伺服器回應的上限。實測：授權伺服器無法連線時，Windows Server 2022 超過用戶端預設的 9 秒才完成連線
CLIENT_WAIT_SECONDS = 120
STOP_SECONDS = 5

VIAS = ("serial", "desktop", "ssh")
_ITEM = re.compile(r"[a-z0-9][a-z0-9-]*")
_FRAME = re.compile(rb"([0-9a-f]{32}) ([0-9]{1,9}) ([0-9a-f]{64}) ([A-Za-z0-9+/]*={0,2})\r?")
_TOKEN = re.compile(r"@@([A-Z]+)@@")


# ---- 底層 ----


def base_directory(platform: str) -> Path:
    """底層的目錄；只回傳位置，不建立。"""
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache").absolute()
    return cache / "provision" / "windows" / platform


def read_info(platform: str) -> dict | None:
    """底層的 BASE_INFO；沒有底層或內容不正確時為 None。"""
    directory = base_directory(platform)
    try:
        info = json.loads((directory / BASE_INFO).read_text(encoding="utf-8"))
        if info["platform"] != platform or not isinstance(info["iso_sha256"], str):
            return None
        _created(info)
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return info if (directory / BASE_DISK).is_file() else None


def write_info(directory: Path, platform: str, spec: dict, iso_sha256: str) -> None:
    """寫入 BASE_INFO；建立日期是現在。"""
    info = {
        "platform": platform,
        "iso_sha256": iso_sha256,
        "created": records.now(),
        "edition": spec["edition"],
        "edition_id": spec["edition_id"],
    }
    text = json.dumps(info, ensure_ascii=False, indent=2) + "\n"
    (directory / BASE_INFO).write_bytes(text.encode())


def _created(info: dict) -> datetime:
    created = datetime.fromisoformat(info["created"])
    if created.tzinfo is None:
        raise ValueError("created 沒有時區")
    return created


def ovmf() -> tuple[Path, Path] | None:
    """韌體的程式與變數範本；沒有安裝時為 None。"""
    return next((pair for pair in OVMF if all(file.is_file() for file in pair)), None)


def create_disk(disk: Path, deadline: Deadline) -> None:
    """建立要安裝 Windows 的空白磁碟。"""
    _tool(["qemu-img", "create", "-f", "qcow2", str(disk), DISK_SIZE], deadline)


def create_state(directory: Path, spec: dict) -> None:
    """在 directory 建立全新的 UEFI 變數與 TPM 狀態；使用 bios 的系統不需要，不做事。"""
    if spec["firmware"] != TPM_FIRMWARE:
        return
    firmware = ovmf()
    if firmware is None:
        raise CreateFailed("找不到帶 Secure Boot 的 OVMF")
    shutil.copyfile(firmware[1], directory / VARS)
    (directory / TPM).mkdir(mode=0o700)


# ---- 應答檔與光碟 ----


def new_password() -> str:
    """隨機的管理員密碼；開頭固定含大寫、小寫、數字與符號，符合複雜度的要求。"""
    return "Aa1-" + secrets.token_urlsafe(24)


def user_name(spec: dict) -> str:
    """自動登入與 SSH 使用的管理員。用戶端的內建 Administrator 預設停用，所以另建帳號。"""
    return "Administrator" if spec["installation_type"] == "Server" else "provision"


def answer_file(spec: dict, password: str) -> str:
    """這個系統的應答檔；內容含密碼，MUST 只寫入權限 0600 的檔案。"""
    template = "server.xml" if spec["installation_type"] == "Server" else "client.xml"
    uefi = spec["firmware"] == TPM_FIRMWARE
    values = {
        "DISK": (GUEST / f"disk-{spec['firmware']}.xml").read_text(encoding="utf-8").rstrip(),
        "PARTITION": "3" if uefi else "2",
        "IMAGE": escape(spec["image"]),
        "LABEL": ANSWER_LABEL,
        "USER": escape(user_name(spec)),
        "PASSWORD": escape(password),
    }
    return _TOKEN.sub(lambda match: values[match[1]], (GUEST / template).read_text(encoding="utf-8"))


def make_disc(source: Path, target: Path, label: str, deadline: Deadline) -> None:
    """把目錄 source 的內容做成唯讀光碟；Windows 讀取 Joliet 的長檔名。"""
    # 先建立檔案，權限不受 genisoimage 影響
    target.touch(mode=0o600)
    _tool(
        ["genisoimage", "-quiet", "-J", "-joliet-long", "-r", "-V", label, "-o", str(target), str(source)], deadline
    )


def answer_disc(spec: dict, password: str, target: Path, deadline: Deadline) -> None:
    """無人安裝用的光碟：應答檔、bootstrap.ps1 與代理程式。含密碼，安裝後 MUST 刪除。"""
    with tempfile.TemporaryDirectory(prefix="provision-answer-") as name:  # 權限為 0700
        directory = Path(name)
        (directory / "autounattend.xml").write_bytes(answer_file(spec, password).encode())
        for file in ("bootstrap.ps1", "agent.ps1", "runner.ps1"):
            shutil.copyfile(GUEST / file, directory / file)
        make_disc(directory, target, ANSWER_LABEL, deadline)


# ---- 序列埠協定 ----


def _digest(ident: str, payload: bytes) -> str:
    return hashlib.sha256(ident.encode() + b"\n" + payload).hexdigest()


def frame(mark: bytes, ident: str, payload: bytes) -> bytes:
    """一個訊框；前面的換行讓它不受先前的雜訊影響。"""
    text = f"{ident} {len(payload)} {_digest(ident, payload)} ".encode()
    return b"\n" + mark + text + base64.b64encode(payload) + b"\n"


def unframe(mark: bytes, line: bytes) -> tuple[str, bytes] | None:
    """取出一行中的編號與內容；沒有訊框、不完整或雜湊不符時為 None。"""
    start = line.rfind(mark)
    match = _FRAME.fullmatch(line, start + len(mark)) if start >= 0 else None
    if not match:
        return None
    try:
        payload = base64.b64decode(match[4], validate=True)
    except binascii.Error:
        return None
    ident = match[1].decode()
    if len(payload) != int(match[2]) or _digest(ident, payload) != match[3].decode():
        return None
    return ident, payload


def _reply(payload: bytes) -> tuple[dict, bytes] | None:
    """解開回應：第一行是 JSON 物件，其餘是資料。"""
    try:
        head, _, body = zlib.decompressobj(31).decompress(payload, MAX_REPLY).partition(b"\n")
        value = json.loads(head)
    except (zlib.error, ValueError):
        return None
    return (value, body) if isinstance(value, dict) else None


class AgentError(CreateFailed):
    """代理程式收到請求，但回報錯誤。"""


class Agent:
    """與 VM 內的代理程式連線。alive 在 QEMU 結束時 MUST 丟出 CreateFailed。"""

    def __init__(self, alive: Callable[[], None]):
        self.stage = ""  # stage 光碟在 VM 內的根目錄，例如 D:\
        self._alive = alive
        self._socket: socket.socket | None = None
        self._thread: threading.Thread | None = None
        self._condition = threading.Condition()  # 保護下列各項
        self._expected = ""
        self._answer: tuple[dict, bytes] | None = None
        self._hello: dict = {}
        self._hellos = 0
        self._ended = False

    def connect(self, path: Path, deadline: Deadline) -> None:
        """連到 QEMU 的序列埠；QEMU 剛啟動時 socket 可能還不存在。"""
        while True:
            self._alive()
            connection = socket.socket(socket.AF_UNIX)
            try:
                connection.settimeout(SOCKET_SECONDS)
                connection.connect(str(path))
                break
            except (FileNotFoundError, ConnectionRefusedError, TimeoutError):
                connection.close()
            except BaseException:
                connection.close()
                raise
            time.sleep(min(0.05, deadline.remaining()))
        self._socket = connection
        # 一直讀取：沒有人讀取時 QEMU 會丟棄 VM 送出的資料
        self._thread = threading.Thread(target=self._read, args=(connection,), daemon=True)
        self._thread.start()

    def _read(self, connection: socket.socket) -> None:
        buffer = bytearray()
        while True:
            try:
                data = connection.recv(65536)
            except TimeoutError:
                with self._condition:
                    if self._ended:
                        return
                continue
            except OSError:
                data = b""
            if not data:
                with self._condition:
                    self._ended = True
                    self._condition.notify_all()
                return
            buffer += data
            if b"\n" in data:
                *lines, rest = bytes(buffer).split(b"\n")
                buffer = bytearray(rest)
                for line in lines:
                    self._receive(line)
            elif len(buffer) > MAX_BUFFER:
                buffer.clear()

    def _receive(self, line: bytes) -> None:
        found = unframe(RESPONSE_MARK, line)
        answer = _reply(found[1]) if found else None
        if not found or not answer:
            return
        with self._condition:
            if found[0] == HELLO_ID:
                self._hello = answer[0]
                self._hellos += 1
            elif found[0] == self._expected:
                self._answer = answer
            else:
                return  # 先前請求的回應
            self._condition.notify_all()

    def _check(self) -> None:
        self._alive()
        with self._condition:
            if self._ended:
                raise CreateFailed("VM 的序列埠已中斷")

    def _wait(self, ready: Callable[[], bool], seconds: float, deadline: Deadline) -> bool:
        """等到 ready 成立；超過 seconds 時回傳 False，總時限用完時丟出 Timeout。"""
        end = time.monotonic() + min(seconds, deadline.remaining())
        while True:
            with self._condition:
                if ready() or self._condition.wait_for(ready, max(0, min(1, end - time.monotonic()))):
                    return True
            self._check()
            deadline.remaining()
            if time.monotonic() >= end:
                return False

    def _send(self, data: bytes, deadline: Deadline) -> None:
        """VM 沒有在讀取時可能送不完；這時放棄，由重送處理。"""
        assert self._socket
        end = time.monotonic() + SEND_SECONDS
        view = memoryview(data)
        while view and time.monotonic() < end:
            deadline.remaining()
            try:
                view = view[self._socket.send(view) :]
            except TimeoutError:
                self._check()
            except OSError as error:
                self._alive()
                raise CreateFailed("VM 的序列埠已中斷") from error

    def request(self, request: dict, deadline: Deadline) -> tuple[dict, bytes]:
        """送出請求並取得回應；沒有完整的回應就以相同的編號重送，直到時限用完。"""
        ident = uuid.uuid4().hex
        data = frame(REQUEST_MARK, ident, json.dumps(request).encode())
        with self._condition:
            self._expected, self._answer = ident, None
        while True:
            self._check()
            self._send(data, deadline)
            if self._wait(lambda: self._answer is not None, ANSWER_SECONDS, deadline):
                assert self._answer
                head, body = self._answer
                if head.get("ok") is not True:
                    raise AgentError(f"代理程式回報錯誤：{str(head.get('error', ''))[:500]}")
                return head, body

    def ping(self, deadline: Deadline) -> dict:
        """boot 是這次開機的識別，stage 是光碟的根目錄（沒有為空字串），network 表示有預設閘道。"""
        return self.request({"op": "ping"}, deadline)[0]

    def wait_ready(self, deadline: Deadline, need_stage: bool = True) -> dict:
        """等代理程式啟動，且光碟與網路就緒；回傳 ping 的內容。

        先等代理程式主動送出訊息：開機途中送資料到序列埠，Windows 可能把它當成滑鼠。
        """
        self._next_hello(0, deadline)
        network_end = time.monotonic() + NETWORK_SECONDS
        while True:
            status = self.ping(deadline)
            self.stage = status["stage"]
            if (self.stage or not need_stage) and (status["network"] or time.monotonic() >= network_end):
                return status
            time.sleep(min(POLL_SECONDS, deadline.remaining()))

    @staticmethod
    def _start(key: str, program: str, arguments: list[str], environment: dict[str, str], via: str, script: str) -> dict:
        job = json.dumps({"program": program, "arguments": arguments, "environment": environment})
        return {"op": "start", "key": key, "via": via, "job": job, "script": script}

    def run(
        self,
        program: str,
        arguments: list[str],
        deadline: Deadline,
        *,
        environment: dict[str, str] | None = None,
        via: str = "serial",
        script: str = "",
        launch: Callable[[str], subprocess.Popen] | None = None,
    ) -> tuple[int, str]:
        """執行程式；回傳結束碼與輸出（先 stdout 後 stderr，換行是 LF）。

        沒有開始執行，或沒有留下結束碼就消失時，結束碼是 1 並在輸出說明。
        script 有內容時改以 PowerShell 執行它，program 不使用。
        launch 用於 via="ssh"：代理程式只準備檔案，由它啟動 runner.ps1；參數是 VM 內的目錄。
        """
        key = uuid.uuid4().hex
        directory = rf"{AGENT_ROOT}\runs\{key}"
        if script:
            program, arguments = POWERSHELL, [*POWERSHELL_FILE, rf"{directory}\script.ps1", *arguments]
        request = self._start(key, program, arguments, environment or {}, via, script)
        end = time.monotonic() + DESKTOP_SECONDS
        while not self.request(request, deadline)[0]["ready"]:
            if time.monotonic() >= end:
                raise CreateFailed(f"等待 {DESKTOP_SECONDS} 秒後仍沒有登入的桌面")
            time.sleep(min(POLL_SECONDS, deadline.remaining()))
        process = launch(directory) if launch else None
        try:
            status = self._finish(key, process, deadline)
        finally:
            if process:
                _stop([process])
        if status["state"] not in ("done", "vanished"):
            return 1, "腳本沒有開始執行\n"
        output = self._output(key, status, deadline).decode("utf-8", "replace").replace("\r\n", "\n")
        if status["state"] == "done":
            return status["code"], output
        return 1, f"{output}\n腳本沒有留下結束碼就消失：被終止，或系統意外重開機\n"

    def _poll(self, key: str, deadline: Deadline) -> dict:
        """執行的狀態。檔案剛改名時代理程式可能讀不到，查詢可以重複執行，所以連續幾次錯誤才算失敗。"""
        for _ in range(POLL_ERRORS - 1):
            try:
                return self.request({"op": "poll", "key": key}, deadline)[0]
            except AgentError:
                time.sleep(min(POLL_SECONDS, deadline.remaining()))
        return self.request({"op": "poll", "key": key}, deadline)[0]

    def _finish(self, key: str, process: subprocess.Popen | None, deadline: Deadline) -> dict:
        """等到執行結束，或確定沒有開始。"""
        end = time.monotonic() + START_SECONDS
        while True:
            # 先看啟動它的行程是否已結束，再問狀態，才不會漏掉剛完成的執行
            ended = process is not None and process.poll() is not None
            status = self._poll(key, deadline)
            if status["state"] in ("done", "vanished", "unknown"):
                return status
            if status["state"] == "waiting" and (ended or time.monotonic() >= end):
                return status
            time.sleep(min(POLL_SECONDS, deadline.remaining()))

    def _output(self, key: str, status: dict, deadline: Deadline) -> bytes:
        content = bytearray()
        while len(content) < status["length"]:
            request = {"op": "read", "key": key, "offset": len(content), "count": PIECE}
            piece = self.request(request, deadline)[1]
            if not piece:
                raise CreateFailed("讀回的輸出不完整")
            content += piece
        if hashlib.sha256(content).hexdigest() != status["sha256"]:
            raise CreateFailed("讀回的輸出與 VM 內的雜湊不同")
        return bytes(content)

    def control(self, action: str, value: str, deadline: Deadline) -> tuple[int, str]:
        """執行 control.ps1 的動作：delete-record、authorize-key、install-sshd、system、activate、
        sessions、logoff-remote 或 logoff-console。

        system 輸出一行 JSON：build、installation_type、edition_id、licensed。
        sessions 輸出一行 JSON 陣列，每個遠端工作階段是 id、user、active、logon_ticks。
        """
        script = (GUEST / "control.ps1").read_bytes().decode("utf-8-sig")
        return self.run("", [action, value] if value else [action], deadline, script=script)

    def launch(self, key: str, program: str, arguments: list[str], deadline: Deadline) -> None:
        """啟動程式但不等結果，只嘗試一次；相同的 key 不會執行第二次。用於關機與重開機，VM 可能來不及回應。"""
        limit = Deadline(min(ANSWER_SECONDS, deadline.remaining()))
        try:
            self.request(self._start(key, program, arguments, {}, "serial", ""), limit)
        except Timeout:
            deadline.remaining()

    def reboot(self, deadline: Deadline) -> None:
        """下令重開機，等到開機識別改變（重開機後才消失的登錄機碼，內含開機時間）且代理程式回應。"""
        before = self.ping(deadline)["boot"]
        key = uuid.uuid4().hex
        with self._condition:
            seen = self._hellos
        while True:
            self.launch(key, SHUTDOWN, ["/r", "/t", "0"], deadline)
            resend = time.monotonic() + RESEND_SECONDS
            while True:
                # 只聽不送；過了一段時間仍是原本的代理程式在回報，才再次要求
                seen, boot = self._next_hello(seen, deadline)
                if boot != before:
                    self.wait_ready(deadline)
                    return
                if time.monotonic() >= resend:
                    break

    def _next_hello(self, seen: int, deadline: Deadline) -> tuple[int, object]:
        """等第 seen 次之後的主動訊息；回傳目前的次數與開機識別。"""
        self._wait(lambda: self._hellos > seen, math.inf, deadline)
        with self._condition:
            return self._hellos, self._hello.get("boot")

    def close(self) -> None:
        with self._condition:
            self._ended = True
        if self._socket:
            try:
                self._socket.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass  # QEMU 已經結束
        if self._thread:
            self._thread.join(STOP_SECONDS)
        if self._socket:
            self._socket.close()


# ---- QEMU ----


@contextlib.contextmanager
def _typed(keys: bytes) -> Iterator[int | None]:
    """內容是 keys 的標準輸入，離開 with 才關閉；keys 是空的時不提供。

    提早關閉時，Windows 11 的 sshd 會結束終端機，還沒執行的輸入就不會執行。
    """
    if not keys:
        yield None
        return
    reader, writer = os.pipe()
    try:
        os.write(writer, keys)
        yield reader
    finally:
        os.close(reader)
        os.close(writer)


def _spawn(command: list[str], log: Path) -> subprocess.Popen:
    with log.open("ab") as output:
        return subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=output, stderr=output, start_new_session=True)


def _stop(processes: list[subprocess.Popen]) -> None:
    """結束程序群組；沒有及時結束或等待途中被中斷時強制終止。"""
    try:
        for process in processes:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
        for process in processes:
            process.wait(STOP_SECONDS)
    except subprocess.TimeoutExpired:
        pass
    finally:
        for process in processes:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()


def _option(path: Path) -> str:
    """QEMU 選項中的路徑；逗號要重複。"""
    return str(path).replace(",", ",,")


class Machine:
    """一台 VM；建立底層與實測使用相同的虛擬硬體。離開 with 時結束並刪除 directory。"""

    def __init__(self, spec: dict):
        self.directory = Path(tempfile.mkdtemp(prefix="provision-windows-")).resolve()  # 權限為 0700
        self.agent = Agent(self.check_alive)
        self.port = 0  # 轉送到 VM 22 埠的本機埠
        self.rdp_port = 0  # 轉送到 VM 3389 埠的本機埠
        self._uefi = spec["firmware"] == TPM_FIRMWARE
        self._processes: list[subprocess.Popen] = []
        self._qemu: subprocess.Popen | None = None

    def command(self, disk: Path, discs: list[Path], state: Path, cache: str) -> list[str]:
        """QEMU 的命令列。硬體與位置固定，Windows 在底層與 overlay 才會認得同一組裝置。"""
        directory = _option(self.directory)
        firmware: list[str] = []
        if self._uefi:
            pair = ovmf()
            if pair is None:
                raise CreateFailed("找不到帶 Secure Boot 的 OVMF")
            firmware = [
                *["-global", "driver=cfi.pflash01,property=secure,value=on"],
                *["-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={_option(pair[0])}"],
                *["-drive", f"if=pflash,unit=1,format=raw,file={_option(state / VARS)}"],
                *["-chardev", f"socket,id=tpm0,path={directory}/tpm.sock"],
                *["-tpmdev", "emulator,id=tpm0,chardev=tpm0", "-device", "tpm-crb,tpmdev=tpm0"],
            ]
        drives = [
            *["-drive", f"if=none,id=disk0,format=qcow2,cache={cache},file={_option(disk)}"],
            *["-device", "ide-hd,drive=disk0,bus=ide.0,bootindex=1"],
        ]
        for number, disc in enumerate(discs, 1):
            drives += [
                *["-drive", f"if=none,id=disc{number},media=cdrom,format=raw,readonly=on,file={_option(disc)}"],
                *["-device", f"ide-cd,drive=disc{number},bus=ide.{number},bootindex={number + 1}"],
            ]
        forwards = ",".join(
            f"hostfwd=tcp:127.0.0.1:{port}-:{target}" for port, target in ((self.port, 22), (self.rdp_port, 3389))
        )
        return [
            *["qemu-system-x86_64", "-nodefaults"],
            *["-machine", "q35,accel=kvm,smm=on" if self._uefi else "q35,accel=kvm"],
            *["-cpu", "host,hv_relaxed,hv_vapic,hv_time,hv_spinlocks=0x1fff"],
            # 用戶端版本限制插槽數，所以用核心數
            *["-smp", "2,sockets=1,cores=2,threads=1", "-m", str(MEMORY)],
            # 閒置時不進入睡眠；休眠（S4）保留給 system-tweaks 驗證
            *["-rtc", "base=utc", "-global", "ICH9-LPC.disable_s3=1"],
            *["-display", "none", "-vga", "std", "-monitor", "none"],
            *firmware,
            *drives,
            *["-netdev", f"user,id=net0,{forwards}"],
            *["-device", "e1000,netdev=net0,mac=52:54:00:50:56:01,bus=pcie.0,addr=0x10"],
            # ipv6 的案例需要兩張網卡；第二張在另一個網段，沒有對外連線
            *["-netdev", "user,id=net1,net=10.0.3.0/24,restrict=on"],
            *["-device", "e1000,netdev=net1,mac=52:54:00:50:56:02,bus=pcie.0,addr=0x11"],
            *["-chardev", f"socket,id=com1,path={directory}/com1.sock,server=on,wait=off", "-serial", "chardev:com1"],
            *["-qmp", f"unix:{directory}/qmp.sock,server=on,wait=off"],
        ]

    def start(
        self, disk: Path, discs: list[Path], deadline: Deadline, state: Path | None = None, cache: str = "writeback"
    ) -> None:
        """啟動 VM 並連上序列埠，不等 Windows 就緒。

        discs 依序接在磁碟之後；state 是 VARS 與 TPM 所在的目錄（會寫入），預設是 self.directory。
        """
        state = state or self.directory
        self.port = self.rdp_port = _free_port()
        while self.rdp_port == self.port:  # 前一個埠已放開，可能再次取得
            self.rdp_port = _free_port()
        command = self.command(disk, discs, state, cache)
        if self._uefi:
            control = self.directory / "tpm.sock"
            tpm = ["swtpm", "socket", "--tpm2", "--tpmstate", f"dir={state / TPM}", "--ctrl", f"type=unixio,path={control}"]
            self._processes.append(_spawn(tpm, self.directory / "swtpm.log"))
            while not control.exists():
                if self._processes[0].poll() is not None:
                    raise CreateFailed(f"swtpm 提前結束：{self._log('swtpm.log')}")
                time.sleep(min(0.05, deadline.remaining()))
        deadline.remaining()
        self._qemu = _spawn(command, self.directory / "qemu.log")
        self._processes.append(self._qemu)
        self.agent.connect(self.directory / "com1.sock", deadline)

    def _log(self, name: str) -> str:
        return (self.directory / name).read_text(encoding="utf-8", errors="replace").strip()[-500:]

    def check_alive(self) -> None:
        if self._qemu is None or self._qemu.poll() is not None:
            raise CreateFailed(f"QEMU 提前結束：{self._log('qemu.log') if self._qemu else ''}")

    def press_key(self, key: str = "ret") -> None:
        """經 QMP 按一次鍵。UEFI 由安裝光碟開機時會要求按任意鍵，所以安裝開始的前一分鐘要重複呼叫。"""
        self.check_alive()
        try:
            with socket.socket(socket.AF_UNIX) as connection:
                connection.settimeout(STOP_SECONDS)
                connection.connect(str(self.directory / "qmp.sock"))
                with connection.makefile("rwb") as stream:
                    stream.readline()  # 問候
                    keys = {"keys": [{"type": "qcode", "data": key}]}
                    for request in ({"execute": "qmp_capabilities"}, {"execute": "send-key", "arguments": keys}):
                        stream.write(json.dumps(request).encode() + b"\n")
                        stream.flush()
                        # 中間可能有事件
                        while not (reply := json.loads(stream.readline())).keys() & {"return", "error"}:
                            pass
                        if "error" in reply:
                            raise CreateFailed("QEMU 拒絕送出按鍵")
        except (OSError, ValueError) as error:
            raise CreateFailed("無法連到 QEMU 的控制介面") from error

    def power_off(self, deadline: Deadline) -> None:
        """由 Windows 正常關機並等 QEMU 結束，磁碟內容才完整。"""
        assert self._qemu
        key = uuid.uuid4().hex
        while True:
            try:
                self.agent.launch(key, SHUTDOWN, ["/s", "/t", "0"], deadline)
            except CreateFailed:
                # 關機很快時，回應還沒收到序列埠就中斷
                try:
                    self._qemu.wait(min(STOP_SECONDS, deadline.remaining()))
                except subprocess.TimeoutExpired:
                    pass
                if self._qemu.poll() is None:
                    raise
            try:
                self._qemu.wait(min(RESEND_SECONDS, deadline.remaining()))
                break
            except subprocess.TimeoutExpired:
                deadline.remaining()
        if self._qemu.returncode != 0:
            raise CreateFailed(f"QEMU 沒有正常結束：{self._log('qemu.log')}")

    def close(self) -> None:
        """MUST 能在任何狀態下呼叫，且不受總時限影響。"""
        try:
            _stop(self._processes[::-1])
        finally:
            try:
                self.agent.close()
            finally:
                shutil.rmtree(self.directory, ignore_errors=True)

    def __enter__(self) -> "Machine":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()


# ---- 假的發佈站台 ----


class ReleaseSite:
    """本機的發佈站台，只聽 127.0.0.1；VM 以 10.0.2.2 取用。內容在建立時讀入。

    LATEST 與 stage 的內容相同，OLD 的每支 .ps1 結尾多一行註解；網址的形式與 GitHub 相同。
    """

    OLD = "0.0.1"
    LATEST = "0.0.2"
    NO_LATEST = "/no-latest"  # 這個前置路徑下，最新版的網址不會轉到任何版本

    def __init__(self, stage: Path):
        self._files: dict[str, bytes] = {}
        published = {
            file.name: file.read_bytes()
            for file in sorted(stage.iterdir())
            if file.is_file() and file.suffix in (".ps1", ".json") and not file.name.endswith(VERIFY_SUFFIX)
        }
        self._publish(self.LATEST, published)
        self._publish(self.OLD, {name: self._older(name, content) for name, content in published.items()})

        site = self

        class Handler(BaseHTTPRequestHandler):
            timeout = 60

            def do_GET(self) -> None:
                status, location, body = site.answer(urlsplit(self.path).path)
                self.send_response(status)
                if location:
                    # VM 與本機使用不同的位址，所以沿用請求的
                    self.send_header("Location", f"http://{self.headers.get('Host', '')}{location}")
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            do_HEAD = do_GET

            def log_message(self, format: str, *args: object) -> None:
                pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self._server.server_address[1]
        self._thread = threading.Thread(target=self._server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        self._thread.start()

    def _older(self, name: str, content: bytes) -> bytes:
        if not name.endswith(".ps1"):
            return content
        return content + (b"" if content.endswith(b"\n") else b"\n") + f"# {self.OLD}\n".encode()

    def _publish(self, version: str, files: dict[str, bytes]) -> None:
        download = f"/releases/download/v{version}"
        lines = [f"{hashlib.sha256(content).hexdigest()}  windows/{name}\n" for name, content in files.items()]
        self._files[f"{download}/SHA256SUMS"] = "".join(lines).encode()
        for name, content in files.items():
            self._files[f"/raw/v{version}/windows/{name}"] = content
            if name.endswith(".ps1"):
                self._files[f"{download}/{name}"] = content

    def answer(self, path: str) -> tuple[int, str, bytes]:
        """狀態碼、轉址的路徑與內容。"""
        prefix = self.NO_LATEST if path.startswith(f"{self.NO_LATEST}/") else ""
        path = path.removeprefix(prefix)
        if path == "/releases/latest":
            return 302, f"{prefix}/releases" if prefix else f"/releases/tag/v{self.LATEST}", b""
        if path in ("/releases", f"/releases/tag/v{self.LATEST}", f"/releases/tag/v{self.OLD}"):
            return 200, "", b"ok\n"
        content = self._files.get(path)
        return (404, "", b"404: Not Found\n") if content is None else (200, "", content)

    @property
    def env(self) -> dict[str, str]:
        base = f"http://10.0.2.2:{self.port}"
        return {
            "PROVISION_RELEASE_URL": f"{base}/releases",
            "PROVISION_RAW_URL": f"{base}/raw",
            "PROVISION_TEST_NO_LATEST_URL": f"{base}{self.NO_LATEST}/releases",
        }

    def close(self) -> None:
        self._server.shutdown()
        self._server.server_close()
        self._thread.join()


# ---- 工作階段 ----


class Session:
    """一台全新的 VM；離開 with 時清除 VM、overlay 與站台。由 WindowsMachine.open_session 建立。"""

    def __init__(self, platform: str, spec: dict, deadline: Deadline):
        self._platform = platform
        self._user = user_name(spec)
        self._deadline = deadline
        self.test_password = new_password()  # MUST NOT 出現在命令列與輸出
        self._ssh_ready = False
        self._console_closed = False  # 這次開機後是否已登出本機桌面
        self._clients: contextlib.ExitStack | None = None  # 執行中的用戶端與虛擬畫面
        self._client_logs: list[tuple[Path, str]] = []  # 最後一次連線的紀錄檔與要遮蔽的密碼
        self._site: ReleaseSite | None = None
        self._machine = Machine(spec)
        self._agent = self._machine.agent

    def start(self, stage: Path) -> None:
        directory, base, deadline = self._machine.directory, base_directory(self._platform), self._deadline
        overlay, disc, key = directory / "overlay.qcow2", directory / "stage.iso", directory / "key"
        make_disc(stage, disc, STAGE_LABEL, deadline)
        _tool(
            ["qemu-img", "create", "-f", "qcow2", "-F", "qcow2", "-b", str(base / BASE_DISK), str(overlay)], deadline
        )
        _tool(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "provision-test", "-f", str(key)], deadline)
        if (base / VARS).is_file():
            shutil.copyfile(base / VARS, directory / VARS)
            shutil.copytree(base / TPM, directory / TPM, copy_function=shutil.copyfile)
        self._site = ReleaseSite(stage)
        # overlay 用完即丟，不需要等資料寫入磁碟
        self._machine.start(overlay, [disc], deadline, cache="unsafe")
        self._agent.wait_ready(deadline)

    def run(
        self, path: str, args: list[str], via: str = "serial", environment: dict[str, str] | None = None
    ) -> tuple[int, str]:
        """執行 stage 內的腳本；path 以 / 分隔。回傳結束碼與輸出（stdout 之後接 stderr）。

        serial 是 SYSTEM，desktop 是已登入的桌面，ssh 由本機登入後執行；結果都經序列埠讀回。
        environment 併入發佈站台的環境變數，只經序列埠傳入。
        """
        relative = PurePosixPath(path)
        if relative.is_absolute() or ".." in relative.parts or "\\" in path:
            raise ValueError(f"path 必須是相對於 stage 的路徑：{path}")
        if via not in VIAS:
            raise ValueError(f"不認得的 via：{via}")
        if via == "ssh":
            self._prepare_ssh()
        assert self._site
        return self._agent.run(
            POWERSHELL,
            [*POWERSHELL_FILE, self._agent.stage + str(relative).replace("/", "\\"), *args],
            self._deadline,
            environment=self._site.env | (environment or {}),
            via=via,
            launch=self._launch_ssh if via == "ssh" else None,
        )

    def reboot(self) -> None:
        """結束用戶端、重開機並等到代理程式、光碟與網路就緒。"""
        self._stop_clients()
        self._ssh_ready = self._console_closed = False  # 重開機後會再次自動登入
        limit = Deadline(min(REBOOT_SECONDS, self._deadline.remaining()))
        try:
            self._agent.reboot(limit)
        except Timeout:
            self._deadline.remaining()  # 總時限用完算逾時
            raise RebootFailed(f"VM 在 {REBOOT_SECONDS} 秒內沒有完成重開機") from None
        except CreateFailed as error:
            raise RebootFailed(str(error)) from error

    def delete_record(self, item: str) -> None:
        """刪除項目的原值記錄檔，保留登錄的狀態。"""
        if not _ITEM.fullmatch(item):
            raise ValueError(f"項目名稱不正確：{item}")
        self._control("delete-record", item, f"無法刪除 {item} 的記錄")

    def _control(self, action: str, value: str, problem: str) -> str:
        """執行 control.ps1 的動作並回傳輸出；失敗時丟出以 problem 開頭的 CreateFailed。"""
        code, output = self._agent.control(action, value, self._deadline)
        if code != 0:
            raise CreateFailed(f"{problem}：{self._tail(output)}")
        return output

    def _tail(self, output: str) -> str:
        """錯誤訊息使用的輸出結尾；先遮蔽測試密碼再截短。"""
        return output.replace(self.test_password, "***").strip()[-500:]

    def connect(self, logins: list[tuple[str, str]]) -> None:
        """以（帳號, 密碼）依序啟動遠端桌面用戶端並全部保持連線；不等登入完成，由 remote_sessions 確認。"""
        if self._clients:
            self.disconnect()
        if not self._console_closed:
            # 本機桌面仍登入時，用戶端版本會詢問是否取代它
            self._control("logoff-console", "", "無法登出本機桌面")
            self._console_closed = True
        directory = self._machine.directory
        self._client_logs = []
        try:
            with contextlib.ExitStack() as stack:  # 途中失敗時結束已啟動的部分
                display = stack.enter_context(rdp.virtual_display(directory / "display.log", self._deadline))
                for number, (user, password) in enumerate(logins, 1):
                    if number > 1:
                        time.sleep(min(CLIENT_SECONDS, self._deadline.remaining()))
                    log = directory / f"client-{number}.log"
                    self._client_logs.append((log, password))
                    stack.enter_context(
                        rdp.client(display, self._machine.rdp_port, user, password, log, CLIENT_WAIT_SECONDS)
                    )
                self._clients = stack.pop_all()
        except (OSError, rdp.DesktopFailed) as error:
            raise CreateFailed(f"無法啟動遠端桌面用戶端：{self._tail(str(error))}") from error

    def remote_sessions(self) -> list[tuple[str, bool]]:
        """VM 內的遠端工作階段：（帳號, 是否使用中）。"""
        output = self._control("sessions", "", "無法列舉遠端工作階段")
        try:
            return [(item["user"], item["active"]) for item in json.loads(output)]
        except (ValueError, KeyError, TypeError):
            raise CreateFailed(f"遠端工作階段的內容不正確：{self._tail(output)}") from None

    def disconnect(self) -> None:
        """結束全部用戶端，並等 VM 內的遠端工作階段登出；沒有用戶端時也可呼叫。"""
        self._stop_clients()
        self._control("logoff-remote", "", "無法登出遠端工作階段")

    def _stop_clients(self) -> None:
        """只結束本機的用戶端與虛擬畫面，不對 VM 下令。"""
        clients, self._clients = self._clients, None
        if clients:
            clients.close()

    def connection_log(self) -> str:
        """最後一次連線的用戶端紀錄結尾，已遮蔽密碼；沒有時為空字串。"""
        return "\n".join(filter(None, (rdp.log_tail(log, password) for log, password in self._client_logs)))

    def remote_login_check(self) -> bool:
        """由本機經 22 埠登入並執行一個命令。只放入一次性的金鑰，不改動服務與防火牆。"""
        public = (self._machine.directory / "key.pub").read_text(encoding="utf-8").strip()
        # sshd 沒有安裝過時不能放入金鑰
        if self._agent.control("authorize-key", public, self._deadline)[0] != 0:
            return False
        accepted, _ = self._login(
            self._ssh("hostname"), lambda result: result.returncode == 0 and bool(result.stdout.strip())
        )
        return accepted

    def _login(
        self,
        command: list[str],
        accept: Callable[[subprocess.CompletedProcess], bool],
        keys: bytes = b"",
    ) -> tuple[bool, subprocess.CompletedProcess | None]:
        """在 LOGIN_SECONDS 內重試，直到 accept 成立；回傳是否成立與最後一次有結束的結果。

        有 keys 時當成終端機的輸入，並保持開啟到命令結束。
        """
        limit = TERMINAL_SECONDS if keys else ATTEMPT_SECONDS
        end = time.monotonic() + LOGIN_SECONDS
        result = None
        while True:
            try:
                with _typed(keys) as stdin:
                    result = execute(command, Deadline(min(limit, self._deadline.remaining())), stdin)
                if accept(result):
                    return True, result
            except Timeout:
                self._deadline.remaining()
            self._machine.check_alive()
            if time.monotonic() >= end:
                return False, result
            time.sleep(min(POLL_SECONDS, self._deadline.remaining()))

    def ssh_login(self, user: str) -> str:
        """以有終端機的 SSH 登入管理帳號 user 再離開；回傳原始輸出，可能含 ANSI 跳脫字元。"""
        self._prepare_ssh()
        # 輸入的回顯是 %USERNAME%，所以只有真的執行過才會出現帳號
        mark = f"provision-{user}".lower()
        accepted, result = self._login(
            self._ssh(user=user, tty=True),
            lambda result: mark in result.stdout.lower(),
            b"echo provision-%USERNAME%\r\nexit\r\n",
        )
        if accepted and result:
            return result.stdout
        output = result.stdout + result.stderr if result else "沒有在時限內結束"
        printable = "".join(character for character in output if character.isprintable() or character == "\n")
        raise CreateFailed(f"無法以 SSH 登入 {user}：{self._tail(printable)}")

    def _prepare_ssh(self) -> None:
        """確認可以登入；不能時以 Windows 內建的能力安裝並啟動 sshd（contracts/test-cases.md 的 via）。"""
        if not self._ssh_ready and not self.remote_login_check():
            self._control("install-sshd", "", "無法在 VM 內準備 sshd")
            if not self.remote_login_check():
                raise CreateFailed("sshd 已啟動，但無法由本機登入")
        self._ssh_ready = True

    def _launch_ssh(self, directory: str) -> subprocess.Popen:
        """在 SSH 工作階段啟動 runner.ps1；連線中斷也不影響讀回結果。"""
        # 預設的 shell 是 cmd.exe；下列參數都沒有空白
        remote = " ".join([POWERSHELL, *POWERSHELL_FILE, rf"{AGENT_ROOT}\runner.ps1", directory])
        return _spawn(self._ssh(remote), self._machine.directory / "ssh.log")

    def _ssh(self, remote: str = "", user: str = "", tty: bool = False) -> list[str]:
        """省略 user 時是自動登入的管理員；tty 要求終端機並使用標準輸入，省略 remote 時進入預設的 shell。"""
        options = [
            "BatchMode=yes",
            "ConnectTimeout=5",
            "ServerAliveInterval=15",
            "ServerAliveCountMax=4",
            "StrictHostKeyChecking=no",
            "UserKnownHostsFile=/dev/null",
            "LogLevel=ERROR",
            "IdentitiesOnly=yes",
        ]
        return [
            *["ssh", *(["-tt"] if tty else ["-n", "-T"]), "-F", "/dev/null"],
            *["-i", str(self._machine.directory / "key"), "-p", str(self._machine.port)],
            *[argument for option in options for argument in ("-o", option)],
            *[f"{user or self._user}@127.0.0.1", *([remote] if remote else [])],
        ]

    def close(self) -> None:
        """MUST 能在任何狀態下呼叫，且不受總時限影響。"""
        try:
            self._stop_clients()
        finally:
            try:
                self._machine.close()
            finally:
                site, self._site = self._site, None
                if site:
                    site.close()

    def __enter__(self) -> "Session":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()


class WindowsMachine:
    """tools/windows_judge.py 使用的環境（tasks.md「實測工具的介面」）。"""

    def __init__(self, root: Path = ROOT):
        self._root = root

    def missing_tools(self, platforms: list[str] | None = None, rdp: bool = False) -> list[str]:
        """實測 platforms 缺少的工具，省略為全部系統；rdp 表示案例需要遠端桌面。只確認是否存在，不執行。"""
        specs = load_platforms(self._root)
        missing = absent(TOOLS)
        if any(specs[platform]["firmware"] == TPM_FIRMWARE for platform in (specs if platforms is None else platforms)):
            missing += absent(TPM_TOOLS)
            if ovmf() is None:
                missing.append("OVMF（Secure Boot）")
        if rdp:
            missing += absent(RDP_TOOLS)
        return missing + ([] if os.access(KVM, os.R_OK | os.W_OK) else [KVM])

    def base_problem(self, platform: str) -> str | None:
        """底層不能使用的原因（records 的固定文字）；可以使用時為 None。"""
        spec = load_platforms(self._root)[platform]
        info = read_info(platform)
        # 由其他 ISO 建立的底層不是 windows-platforms.json 指定的驗證映像
        if info is None or info["iso_sha256"] != spec["sha256"]:
            return records.CREATE_FAILED
        state = base_directory(platform)
        if spec["firmware"] == TPM_FIRMWARE and not ((state / VARS).is_file() and (state / TPM).is_dir()):
            return records.CREATE_FAILED
        if datetime.now(timezone.utc) >= _created(info) + timedelta(days=spec["evaluation_days"]):
            return records.BASE_EXPIRED
        return None

    def image(self, platform: str) -> str:
        """底層所用 ISO 的 SHA-256；沒有底層時為空字串。"""
        info = read_info(platform)
        return info["iso_sha256"] if info else ""

    def open_session(self, root: Path, platform: str, stage: Path, deadline: Deadline) -> Session:
        """啟動全新的 VM 並等到可以下令；以 with 使用。失敗時丟出 CreateFailed 或 Timeout，並先清除已建立的部分。"""
        spec = load_platforms(root)[platform]
        if read_info(platform) is None:
            raise CreateFailed(f"沒有 {platform} 的底層；請先執行 tools windows-image build")
        try:
            session = Session(platform, spec, deadline)
            try:
                session.start(stage)
            except BaseException:
                session.close()
                raise
        except OSError as error:
            deadline.remaining()
            raise CreateFailed(f"無法建立 {platform} 的 VM：{error}") from error
        return session
