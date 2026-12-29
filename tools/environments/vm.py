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

from tools.environments import CreateFailed, Deadline, Environment, Session, Timeout, absent, execute

TOOLS = ["qemu-system-x86_64", "qemu-img", "cloud-localds", "ssh", "ssh-keygen"]
KVM = "/dev/kvm"
CHUNK = 1 << 20
SOCKET_SECONDS = 30
RETRY_SECONDS = 2
ATTEMPT_SECONDS = 15  # 單次 SSH 嘗試的上限；開機途中連線可能停住
STOP_SECONDS = 5
# 等第一次開機的工作完成；有警告時結束碼不是 0，所以忽略
SETTLE = "if command -v cloud-init >/dev/null; then cloud-init status --wait >/dev/null 2>&1 || true; fi"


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
        ]
        with (directory / "qemu.log").open("wb") as log:
            self._qemu = subprocess.Popen(
                command, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True
            )
        self._until("true", ATTEMPT_SECONDS, deadline)
        # 第一次開機可能重新啟動 sshd 而中斷連線，所以同樣重試
        self._until(SETTLE, math.inf, deadline)

    def _until(self, remote: str, limit: float, deadline: Deadline) -> None:
        """重試遠端命令直到成功；limit 是單次嘗試的秒數上限。"""
        assert self._qemu
        while True:
            if self._qemu.poll() is not None:
                log = (self._directory / "qemu.log").read_text(encoding="utf-8", errors="replace")
                raise CreateFailed(f"QEMU 提前結束：{log.strip()[-500:]}")
            try:
                if execute(self._ssh(remote), Deadline(min(limit, deadline.remaining()))).returncode == 0:
                    return
            except Timeout:
                pass  # 只有這次嘗試逾時就重試；總時限用完時由下一行丟出
            time.sleep(min(RETRY_SECONDS, deadline.remaining()))

    def _ssh(self, remote: str) -> list[str]:
        """ssh 會以空白連接參數再交給遠端 shell，所以 remote MUST 是一個已加引號的字串。"""
        options = [
            "BatchMode=yes",
            "ConnectTimeout=5",
            "StrictHostKeyChecking=no",
            "UserKnownHostsFile=/dev/null",
            "LogLevel=ERROR",
            "IdentitiesOnly=yes",
        ]
        return [
            *["ssh", "-F", "/dev/null", "-i", str(self._directory / "key"), "-p", str(self._port)],
            *[argument for option in options for argument in ("-o", option)],
            *[f"{self._user}@127.0.0.1", remote],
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
            remote = shlex.join([self._elevate, "sh", "-c", script])
            result = execute(self._ssh(remote), deadline, archive.getvalue())
        except OSError as error:
            raise CreateFailed(f"無法複製檔案到 VM：{error}") from error
        if result.returncode != 0:
            raise CreateFailed(f"無法複製檔案到 VM：{result.stderr.strip()[-500:]}")

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        assignments = [f"{key}={value}" for key, value in env.items()]
        return execute(self._ssh(shlex.join([self._elevate, "env", *assignments, *command])), deadline)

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
