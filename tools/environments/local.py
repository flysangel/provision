"""只在暫存目錄執行的本機環境，供自我檢查與單元測試使用。

不使用網路、容器或 VM：發佈網址指向不通的位址，套件命令以失敗的替身取代。
腳本 MUST 只寫入 PROVISION_SELFTEST_STATE 指定的目錄。
"""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tools.environments import PUT, CreateFailed, Deadline, Environment, Session, execute


class LocalSession(Session):
    image = ""

    def __init__(self, platform: str):
        self._directory = Path(tempfile.mkdtemp(prefix="provision-local-")).resolve()
        self.base = str(self._directory / "files")
        distro, _, version = platform.partition("-")
        (self._directory / "os-release").write_text(f'ID={distro}\nVERSION_ID="{version}"\n', encoding="utf-8")
        (self._directory / "state").mkdir()
        stubs = self._directory / "bin"
        stubs.mkdir()
        for name, body in {"uname": "echo x86_64", "apk": "exit 1", "apt-get": "exit 1"}.items():
            (stubs / name).write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
            (stubs / name).chmod(0o755)
        nowhere = "http://127.0.0.1:9"
        self._env = {
            "PATH": f"{stubs}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
            "LC_ALL": "C.UTF-8",
            "PROVISION_OS_RELEASE": str(self._directory / "os-release"),
            "PROVISION_RELEASE_URL": f"{nowhere}/releases",
            "PROVISION_RAW_URL": f"{nowhere}/raw",
            "PROVISION_SELFTEST_STATE": str(self._directory / "state"),
        }

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        deadline.remaining()
        shutil.copytree(source, Path(self.base) / name)

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        assignments = [f"{key}={value}" for key, value in (self._env | env).items()]
        return execute(["env", "-i", *assignments, *command], deadline)

    def put(self, name: str, data: bytes, deadline: Deadline) -> None:
        result = execute(["sh", "-c", PUT, "sh", f"{self.base}/{name}"], deadline, stdin=data)
        if result.returncode != 0:
            raise CreateFailed(f"無法寫入檔案：{result.stderr.strip()}")

    def reboot(self, deadline: Deadline) -> None:
        """本機不能重開機；狀態都在檔案中，所以不做事。"""
        deadline.remaining()

    def close(self) -> None:
        shutil.rmtree(self._directory, ignore_errors=True)


class Local(Environment):
    """name 可指定要扮演的層；missing 模擬缺少的工具。"""

    def __init__(self, name: str = "container", missing: tuple[str, ...] = (), default_timeout: int = 60):
        self.name = name
        self.default_timeout = default_timeout
        self._missing = missing

    def missing_tools(self) -> list[str]:
        return list(self._missing)

    def create(self, platform: str, spec: dict, deadline: Deadline) -> LocalSession:
        deadline.remaining()
        return LocalSession(platform)
