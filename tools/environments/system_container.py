"""系統容器層：以 Incus 建立全新的系統容器（research.md R9）。"""

import io
import secrets
import subprocess
import tarfile
import time
from pathlib import Path

from tools.environments import CreateFailed, Deadline, Environment, Session, Timeout, absent, execute

POLL_SECONDS = 1.0
CLOSE_SECONDS = 60
# init 與網路就緒：有預設路由，且已經取得 DNS 設定
READY = 'ip route | grep -q "^default" && test -s /etc/resolv.conf'
EXTRACT = 'mkdir -p "$1" && tar -xf - -C "$1"'


def _delete(name: str) -> None:
    """清除容器；失敗時忽略，且不受總時限影響。"""
    try:
        execute(["incus", "delete", "--force", name], Deadline(CLOSE_SECONDS))
    except (Timeout, OSError):
        pass


def _as_root(info: tarfile.TarInfo) -> tarfile.TarInfo:
    info.uid = info.gid = 0
    info.uname = info.gname = "root"
    return info


def _archive(source: Path) -> bytes:
    """把 source 的內容打包在最上層。"""
    buffer = io.BytesIO()
    # GNU 格式：Alpine 的 BusyBox tar 不必處理 PAX 延伸標頭
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.GNU_FORMAT) as archive:
        for item in sorted(source.iterdir()):
            archive.add(item, arcname=item.name, filter=_as_root)
    return buffer.getvalue()


class IncusSession(Session):
    base = "/opt/provision-test"

    def __init__(self, name: str, image: str):
        self._name = name
        self._closed = False
        self.image = image

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        try:
            data = _archive(source)
        except (OSError, tarfile.TarError) as error:
            raise CreateFailed(f"無法打包要複製的檔案：{error}") from error
        command = ["incus", "exec", self._name, "--", "sh", "-c", EXTRACT, "sh", f"{self.base}/{name}"]
        result = execute(command, deadline, stdin=data)
        if result.returncode != 0:
            raise CreateFailed(f"無法複製檔案到容器：{result.stderr.strip()}")

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        options = [part for key, value in env.items() for part in ("--env", f"{key}={value}")]
        # 非互動模式，stdout 與 stderr 才會分開
        return execute(["incus", "exec", self._name, "--mode=non-interactive", *options, "--", *command], deadline)

    def close(self) -> None:
        if not self._closed:
            _delete(self._name)
            self._closed = True


class SystemContainer(Environment):
    name = "system-container"
    default_timeout = 900

    def missing_tools(self) -> list[str]:
        return absent(["incus"])

    def create(self, platform: str, spec: dict, deadline: Deadline) -> IncusSession:
        name = f"provision-test-{secrets.token_hex(6)}"
        try:
            launched = execute(["incus", "launch", spec["incus"], name, "--ephemeral"], deadline)
            if launched.returncode != 0:
                raise CreateFailed(launched.stderr.strip())
            while execute(["incus", "exec", name, "--", "sh", "-c", READY], deadline).returncode != 0:
                time.sleep(min(POLL_SECONDS, deadline.remaining()))
            found = execute(["incus", "config", "get", name, "volatile.base_image"], deadline)
            image = found.stdout.strip()
            if found.returncode != 0 or not image:
                raise CreateFailed(f"無法取得映像的 fingerprint：{found.stderr.strip()}")
        except BaseException:
            _delete(name)
            raise
        return IncusSession(name, image)
