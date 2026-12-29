"""實測環境的共同介面。

各層只負責建立環境、複製檔案、執行指令與清除；判定在 tools/judge.py（research.md R11）。
"""

import importlib
import os
import shutil
import signal
import subprocess
import time
from abc import ABC, abstractmethod
from pathlib import Path


class CreateFailed(Exception):
    """無法建立環境。"""


class Timeout(Exception):
    """超過這支腳本在這個系統版本的總時限。"""


class Deadline:
    """從建立開始計算的總時限。"""

    def __init__(self, seconds: float):
        self._end = time.monotonic() + seconds

    def remaining(self) -> float:
        """剩餘秒數；已經用完時丟出 Timeout。"""
        left = self._end - time.monotonic()
        if left <= 0:
            raise Timeout
        return left


def execute(command: list[str], deadline: Deadline, stdin: bytes | None = None) -> subprocess.CompletedProcess:
    """執行本機命令並擷取輸出；逾時就終止整個程序群組並丟出 Timeout。"""
    timeout = deadline.remaining()
    process = subprocess.Popen(
        command,
        stdin=subprocess.DEVNULL if stdin is None else subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        start_new_session=True,
    )
    try:
        stdout, stderr = process.communicate(stdin, timeout=timeout)
    except BaseException as error:
        # 子程序可能仍持有輸出的管道，所以終止整個群組
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.communicate()
        if isinstance(error, subprocess.TimeoutExpired):
            raise Timeout from None
        raise
    return subprocess.CompletedProcess(
        command, process.returncode, stdout.decode("utf-8", "replace"), stderr.decode("utf-8", "replace")
    )


def absent(commands: list[str]) -> list[str]:
    """找不到的命令。只確認檔案是否存在，不執行（research.md R18）。"""
    return [command for command in commands if shutil.which(command) is None]


class Session(ABC):
    """一個全新的環境；離開 with 時清除。"""

    image: str  # 映像的 digest、fingerprint 或校驗碼
    base: str  # 環境內放置檔案的目錄，由 copy 建立

    @abstractmethod
    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        """把本機目錄 source 複製成環境內的 <base>/<name>，保留執行權限；失敗時丟出 CreateFailed。"""

    @abstractmethod
    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        """以 root 執行命令；stdout 與 stderr 分開擷取。逾時丟出 Timeout。"""

    @abstractmethod
    def close(self) -> None:
        """清除環境；MUST 能在任何狀態下呼叫，且不受總時限影響。"""

    def __enter__(self) -> "Session":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()


class Environment(ABC):
    name: str  # container、system-container 或 vm
    default_timeout: int  # 秒

    @abstractmethod
    def missing_tools(self) -> list[str]:
        """缺少的實測工具；MUST NOT 執行它們。"""

    @abstractmethod
    def create(self, platform: str, spec: dict, deadline: Deadline) -> Session:
        """建立全新的環境；spec 是 platforms.json 中該版本的內容。

        失敗時丟出 CreateFailed 或 Timeout，並且 MUST 先清除已建立的部分。
        """


def get(name: str) -> Environment:
    """依名稱取得一層實測環境。"""
    module, cls = {
        "container": ("container", "Container"),
        "system-container": ("system_container", "SystemContainer"),
        "vm": ("vm", "VirtualMachine"),
    }[name]
    return getattr(importlib.import_module(f"tools.environments.{module}"), cls)()
