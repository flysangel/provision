"""VM 層：以 QEMU 與 KVM 啟動官方雲端映像（research.md R10）。

快取的映像只當作唯讀底層；每個 VM 使用全新的 overlay、SSH 金鑰與 cloud-init 設定。
"""

import hashlib
import http.client
import io
import json
import math
import os
import shlex
import shutil
import signal
import socket
import subprocess
import tarfile
import tempfile
import time
import urllib.request
import uuid
from pathlib import Path, PurePosixPath
from urllib.parse import urlsplit

from tools.environments import (
    PUT,
    CreateFailed,
    Deadline,
    Environment,
    RebootFailed,
    Session,
    Timeout,
    absent,
    execute,
    rdp,
    terminal,
)

TOOLS = ["qemu-system-x86_64", "qemu-img", "cloud-localds", "ssh", "ssh-keygen"]
KVM = "/dev/kvm"
CHUNK = 1 << 20
SOCKET_SECONDS = 30
RETRY_SECONDS = 2
ATTEMPT_SECONDS = 15  # 單次 SSH 嘗試的上限；開機途中連線可能停住
POLL_SECONDS = 1  # 查詢背景腳本是否結束的間隔
REBOOT_SECONDS = 300  # 重開機到就緒的上限
STOP_SECONDS = 5
DISCONNECTED = 255  # ssh 本身失敗時的結束碼
VANISHED = 76  # COLLECT 的結束碼：腳本已不在，也沒有留下結束碼
BOOT_ID = "/proc/sys/kernel/random/boot_id"
# 等第一次開機的工作完成；有警告時結束碼不是 0，所以忽略
SETTLE = "if command -v cloud-init >/dev/null; then cloud-init status --wait >/dev/null 2>&1 || true; fi"

# 下列片段以 root 執行，MUST 同時適用 dash 與 BusyBox ash

# `sh -c START sh <目錄> WORK <命令>...`：在背景執行命令。同一個目錄只會啟動一次，所以連線中斷後可以重試。
# 等到 pid 出現才結束：sudo 可能在結束時關閉它的 pty，太早結束會連同還沒脫離的子程序一起終止
START = r"""
umask 077
directory=$1 work=$2
shift 2
mkdir -p "${directory%/*}" || exit 1
if mkdir "$directory"; then
  setsid sh -c "$work" sh "$directory" "$@" </dev/null >/dev/null 2>&1 &
elif [ ! -d "$directory" ]; then
  exit 1
fi
count=0
until [ -s "$directory/pid" ]; do
  [ "$count" -lt 100 ] || { echo "無法在背景啟動腳本" >&2; exit 1; }
  count=$((count + 1))
  sleep 0.1
done
"""

# 背景程序：控制用的檔案只有 root 可讀，受測命令則使用一般的 umask。改名後才算寫完
WORK = rf"""
directory=$1
shift
cat {BOOT_ID} >"$directory/boot"
echo "$$" >"$directory/pid.new"
mv "$directory/pid.new" "$directory/pid"
(umask 022 && exec "$@") >"$directory/stdout" 2>"$directory/stderr"
echo "$?" >"$directory/code.new"
mv "$directory/code.new" "$directory/code"
"""

# `sh -c COLLECT sh <目錄>`：已結束時以 0 結束，stdout 的第一行是結束碼，其後是命令的輸出；執行中以 75 結束
COLLECT = rf"""
if [ ! -s "$1/code" ]; then
  if [ "$(cat "$1/boot")" = "$(cat {BOOT_ID})" ] && kill -0 "$(cat "$1/pid")" 2>/dev/null; then
    exit 75
  fi
  # 可能剛好在上面兩次檢查之間結束，所以再看一次
  if [ ! -s "$1/code" ]; then
    cat "$1/stdout"
    cat "$1/stderr" >&2
    echo "腳本沒有留下結束碼就消失：被終止，或系統意外重開機" >&2
    exit {VANISHED}
  fi
fi
cat "$1/code" "$1/stdout" && cat "$1/stderr" >&2
"""

# `sh -c REBOOT sh <原本的開機識別碼>`：識別碼已改變時以 0 結束；每次開機只要求一次重開機，所以可以重複執行
REBOOT = rf"""
[ "$(cat {BOOT_ID})" = "$1" ] || exit 0
mkdir "/run/provision-reboot-$1" 2>/dev/null && reboot
exit 1
"""

# 網路與開機流程都就緒時以 0 結束；有服務啟動失敗（degraded）仍算完成
READY = r"""
ip route | grep -q '^default' || exit 1
[ -s /etc/resolv.conf ] || exit 1
if [ -d /run/systemd/system ]; then
  case "$(systemctl is-system-running 2>/dev/null)" in
    running | degraded) ;;
    *) exit 1 ;;
  esac
elif [ -e /run/openrc/softlevel ]; then
  [ "$(cat /run/openrc/softlevel)" = default ] && [ ! -e /run/openrc/rc.starting ]
fi
"""


def _matches(file: Path, vm: dict, deadline: Deadline) -> bool:
    digest = hashlib.new(vm["algorithm"])
    with file.open("rb") as stream:
        while chunk := stream.read(CHUNK):
            digest.update(chunk)
            deadline.remaining()
    return digest.hexdigest() == vm["checksum"]


def _cached_image(vm: dict, deadline: Deadline) -> Path:
    """回傳校驗過的映像；快取沒有或內容不符時重新下載。"""
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache").absolute() / "provision" / "images"
    cache.mkdir(parents=True, exist_ok=True)
    image = cache / f"{vm['checksum'][:16]}-{PurePosixPath(urlsplit(vm['url']).path).name}"
    if image.is_file() and _matches(image, vm, deadline):
        return image
    # 先寫入同目錄的暫存檔，校驗通過才換上，快取不會出現不完整的映像
    descriptor, name = tempfile.mkstemp(prefix=".download-", dir=cache)
    temporary = Path(name)
    try:
        with (
            open(descriptor, "wb") as target,
            urllib.request.urlopen(vm["url"], timeout=min(SOCKET_SECONDS, deadline.remaining())) as response,
        ):
            # read1 每次最多等一次接收，速度很慢時仍能及時檢查時限
            while chunk := response.read1(CHUNK):
                target.write(chunk)
                deadline.remaining()
        if not _matches(temporary, vm, deadline):
            raise CreateFailed(f"映像的校驗碼不符：{vm['url']}")
        temporary.replace(image)
    finally:
        temporary.unlink(missing_ok=True)
    return image


def _tool(command: list[str], deadline: Deadline) -> None:
    result = execute(command, deadline)
    if result.returncode != 0:
        raise CreateFailed(f"{command[0]} 失敗：{result.stderr.strip()[-500:]}")


def _free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


class VirtualMachineSession(Session):
    base = "/opt/provision-test"

    def __init__(self, vm: dict):
        self.image = f"{vm['algorithm']}:{vm['checksum']}"
        self._user = vm["user"]
        self._elevate = vm["elevate"]
        self._qemu: subprocess.Popen | None = None
        self._port = 0
        self._directory = Path(tempfile.mkdtemp(prefix="provision-vm-")).resolve()  # 權限為 0700

    def start(self, image: Path, deadline: Deadline) -> None:
        """準備磁碟與金鑰、啟動 QEMU，並等到可以登入。"""
        directory = self._directory
        overlay, seed, key = directory / "overlay.qcow2", directory / "seed.img", directory / "key"
        user_data, meta_data = directory / "user-data", directory / "meta-data"

        _tool(
            ["qemu-img", "create", "-f", "qcow2", "-F", "qcow2", "-b", str(image), str(overlay), "20G"],
            deadline,
        )
        _tool(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "provision-test", "-f", str(key)], deadline)
        public = key.with_name("key.pub").read_text(encoding="utf-8").strip()
        # JSON 字串也是合法的 YAML
        user_data.write_text(
            f"#cloud-config\nssh_authorized_keys: {json.dumps([public])}\nssh_pwauth: false\n", encoding="utf-8"
        )
        meta_data.write_text(
            f"instance-id: provision-{uuid.uuid4().hex}\nlocal-hostname: provision-test\n", encoding="utf-8"
        )
        _tool(["cloud-localds", str(seed), str(user_data), str(meta_data)], deadline)

        deadline.remaining()
        self._port = _free_port()
        command = [
            *["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-smp", "2", "-m", "2048"],
            *["-display", "none", "-serial", f"file:{directory / 'console.log'}", "-monitor", "none"],
            *["-drive", f"file={overlay},if=virtio,format=qcow2"],
            *["-drive", f"file={seed},if=virtio,format=raw,readonly=on"],
            *["-netdev", f"user,id=net0,hostfwd=tcp:127.0.0.1:{self._port}-:22"],
            *["-device", "virtio-net-pci,netdev=net0", "-device", "virtio-rng-pci"],
            # guest agent 的通道；有這個裝置，目標內的服務才會啟動（research.md R9）
            *["-device", "virtio-serial-pci"],
            *["-chardev", f"socket,path={directory / 'qga.sock'},server=on,wait=off,id=qga0"],
            *["-device", "virtserialport,chardev=qga0,name=org.qemu.guest_agent.0"],
        ]
        with (directory / "qemu.log").open("wb") as log:
            self._qemu = subprocess.Popen(
                command, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True
            )
        self._until("true", ATTEMPT_SECONDS, deadline)
        # 第一次開機可能重新啟動 sshd 而中斷連線，所以同樣重試
        self._until(SETTLE, math.inf, deadline)

    def _connect(self, remote: str, limit: float, deadline: Deadline) -> subprocess.CompletedProcess:
        """執行遠端命令，連線失敗或中斷時重試，所以命令 MUST 可以重複執行；limit 是單次嘗試的秒數上限。"""
        assert self._qemu
        while True:
            if self._qemu.poll() is not None:
                log = (self._directory / "qemu.log").read_text(encoding="utf-8", errors="replace")
                raise CreateFailed(f"QEMU 提前結束：{log.strip()[-500:]}")
            try:
                result = execute(self._ssh(remote), Deadline(min(limit, deadline.remaining())))
                if result.returncode != DISCONNECTED:
                    return result
            except Timeout:
                pass  # 只有這次嘗試逾時就重試；總時限用完時由下一行丟出
            time.sleep(min(RETRY_SECONDS, deadline.remaining()))

    def _until(self, remote: str, limit: float, deadline: Deadline) -> None:
        """重試遠端命令直到成功。"""
        while self._connect(remote, limit, deadline).returncode != 0:
            time.sleep(min(RETRY_SECONDS, deadline.remaining()))

    def _root(self, *command: str) -> str:
        """以 root 執行 command 的遠端命令。"""
        return shlex.join([self._elevate, *command])

    def _ssh(self, remote: str, tty: bool = False) -> list[str]:
        """ssh 會以空白連接參數再交給遠端 shell，所以 remote MUST 是一個已加引號的字串。"""
        return [
            *["ssh", *(["-tt", "-e", "none"] if tty else [])],
            *self._ssh_options(),
            *[f"{self._user}@127.0.0.1", remote],
        ]

    def _ssh_options(self) -> list[str]:
        """每個 ssh 連線共用的選項。"""
        options = [
            "BatchMode=yes",
            "ConnectTimeout=5",
            "ServerAliveInterval=15",  # 約一分鐘沒有回應就結束，不會一直停住
            "ServerAliveCountMax=4",
            "StrictHostKeyChecking=no",
            "UserKnownHostsFile=/dev/null",
            "LogLevel=ERROR",
            "IdentitiesOnly=yes",
        ]
        return [
            *["-F", "/dev/null", "-i", str(self._directory / "key"), "-p", str(self._port)],
            *[argument for option in options for argument in ("-o", option)],
        ]

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        def as_root(member: tarfile.TarInfo) -> tarfile.TarInfo:
            member.uid = member.gid = 0
            member.uname = member.gname = "root"
            return member

        target = shlex.quote(f"{self.base}/{name}")
        script = f"mkdir -p {target} && tar -xf - -C {target}"
        archive = io.BytesIO()
        try:
            # GNU 格式沒有 PAX 標頭，BusyBox tar 也能完整處理
            with tarfile.open(fileobj=archive, mode="w", format=tarfile.GNU_FORMAT) as tar:
                tar.add(source.resolve(), arcname=".", filter=as_root)
        except OSError as error:
            raise CreateFailed(f"無法複製檔案到 VM：{error}") from error
        self._send(["sh", "-c", script], archive.getvalue(), deadline)

    def put(self, name: str, data: bytes, deadline: Deadline) -> None:
        self._send(["sh", "-c", PUT, "sh", f"{self.base}/{name}"], data, deadline)

    def _send(self, command: list[str], data: bytes, deadline: Deadline) -> None:
        """以 root 執行 command，data 由標準輸入傳入。"""
        try:
            result = execute(self._ssh(self._root(*command)), deadline, data)
        except OSError as error:
            raise CreateFailed(f"無法複製檔案到 VM：{error}") from error
        if result.returncode != 0:
            raise CreateFailed(f"無法複製檔案到 VM：{result.stderr.strip()[-500:]}")

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        assignments = [f"{key}={value}" for key, value in env.items()]
        return execute(self._ssh(self._root("env", *assignments, *command)), deadline)

    def run_script(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        """在背景執行，再重新連線取結果：腳本可能重新啟動網路或 sshd（research.md R19）。

        無法啟動，或腳本沒有留下結束碼就消失時，回傳的結束碼不是 0；QEMU 提前結束時丟出 CreateFailed。
        """
        directory = f"{self.base}/run-{uuid.uuid4().hex}"
        assignments = [f"{key}={value}" for key, value in env.items()]
        start = self._root("sh", "-c", START, "sh", directory, WORK, "env", *assignments, *command)
        result = self._connect(start, ATTEMPT_SECONDS, deadline)
        if result.returncode != 0:
            return subprocess.CompletedProcess(command, result.returncode, result.stdout, result.stderr)
        collect = self._root("sh", "-c", COLLECT, "sh", directory)
        while True:
            result = self._connect(collect, ATTEMPT_SECONDS, deadline)
            if result.returncode == 0:
                code, _, stdout = result.stdout.partition("\n")
                return subprocess.CompletedProcess(command, int(code), stdout, result.stderr)
            if result.returncode == VANISHED:
                return subprocess.CompletedProcess(command, 1, result.stdout, result.stderr)
            # 仍在執行；其他結束碼可能是腳本正在更新 sudo，所以同樣重試
            time.sleep(min(POLL_SECONDS, deadline.remaining()))

    def reboot(self, deadline: Deadline) -> None:
        limit = Deadline(min(REBOOT_SECONDS, deadline.remaining()))
        try:
            before = self._connect(f"cat {BOOT_ID}", ATTEMPT_SECONDS, limit)
            if before.returncode != 0:
                raise RebootFailed(f"無法讀取開機識別碼：{before.stderr.strip()[-500:]}")
            self._until(self._root("sh", "-c", REBOOT, "sh", before.stdout.strip()), ATTEMPT_SECONDS, limit)
            self._until(self._root("sh", "-c", READY), ATTEMPT_SECONDS, limit)
            self._until(SETTLE, math.inf, limit)
        except Timeout:
            deadline.remaining()  # 總時限用完算逾時
            raise RebootFailed(f"VM 在 {REBOOT_SECONDS} 秒內沒有完成重開機") from None
        except CreateFailed as error:
            raise RebootFailed(str(error)) from error

    def login(
        self,
        user: str,
        via: str,
        password: str | None,
        commands: list[str],
        deadline: Deadline,
        keys: list[str] | None = None,
    ) -> subprocess.CompletedProcess:
        if via == "rdp":
            # -W 把 ssh 的標準輸入輸出接到 VM 內的 3389，不執行遠端命令
            forward = ["ssh", *self._ssh_options(), "-W", "127.0.0.1:3389", f"{self._user}@127.0.0.1"]
            return rdp.login(self, forward, user, password, commands, keys, deadline)

        def open_terminal(target: list[str]) -> list[str]:
            return self._ssh(self._root(*target), tty=True)

        # 使用 sudo 的映像是 Ubuntu，登入要以 script 包住
        wrap = self._elevate == "sudo"
        return terminal.login(self, open_terminal, user, via, password, commands, deadline, wrap)

    def close(self) -> None:
        qemu = self._qemu
        try:
            if qemu and qemu.poll() is None:
                os.killpg(qemu.pid, signal.SIGTERM)
                qemu.wait(STOP_SECONDS)
        except subprocess.TimeoutExpired:
            pass
        finally:
            # 等待途中被中斷時也會執行到這裡
            if qemu and qemu.poll() is None:
                os.killpg(qemu.pid, signal.SIGKILL)
                qemu.wait()
            shutil.rmtree(self._directory, ignore_errors=True)


class VirtualMachine(Environment):
    name = "vm"
    default_timeout = 1800

    def missing_tools(self) -> list[str]:
        return absent(TOOLS) + ([] if os.access(KVM, os.R_OK | os.W_OK) else [KVM])

    def create(self, platform: str, spec: dict, deadline: Deadline) -> VirtualMachineSession:
        vm = spec["vm"]
        try:
            image = _cached_image(vm, deadline)
            session = VirtualMachineSession(vm)
            try:
                session.start(image, deadline)
            except BaseException:
                session.close()
                raise
        except (OSError, http.client.HTTPException) as error:  # URLError 是 OSError
            deadline.remaining()  # 因總時限用完而中斷的連線算逾時
            raise CreateFailed(f"無法建立 {platform} 的 VM：{error}") from error
        return session
