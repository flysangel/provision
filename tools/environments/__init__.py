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
from contextlib import AbstractContextManager
from pathlib import Path


class CreateFailed(Exception):
    """無法建立環境。"""


class Timeout(Exception):
    """超過這支腳本在這個系統版本的總時限。"""


class RebootFailed(Exception):
    """無法重開機，或重開機後無法使用。"""


# 目標內以 root 執行 `sh -c PUT sh <絕對路徑>`，內容由標準輸入傳入；新建的目錄與檔案只有擁有者可讀
PUT = 'umask 077 && mkdir -p "${1%/*}" && rm -f "$1" && cat >"$1"'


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


def execute(command: list[str], deadline: Deadline, stdin: bytes | int | None = None) -> subprocess.CompletedProcess:
    """執行本機命令並擷取輸出；逾時就終止整個程序群組並丟出 Timeout。

    stdin 是 bytes 時送完就關閉標準輸入；是檔案描述子時直接交給命令，由呼叫端關閉。
    """
    timeout = deadline.remaining()
    process = subprocess.Popen(
        command,
        stdin=subprocess.DEVNULL if stdin is None else subprocess.PIPE if isinstance(stdin, bytes) else stdin,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        start_new_session=True,
    )
    try:
        stdout, stderr = process.communicate(stdin if isinstance(stdin, bytes) else None, timeout=timeout)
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

    def put(self, name: str, data: bytes, deadline: Deadline) -> None:
        """把 data 以標準輸入寫入環境內的 <base>/<name>，只有 root 可讀；失敗時丟出 CreateFailed。"""
        raise NotImplementedError

    def run_script(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        """以 root 執行受測腳本；連線可能中斷的層要覆寫。"""
        return self.run(command, env, deadline)

    def reboot(self, deadline: Deadline) -> None:
        """重開機並等到可以執行命令且網路就緒；失敗時丟出 RebootFailed，逾時丟出 Timeout。"""
        raise NotImplementedError

    def login(
        self,
        user: str,
        via: str,
        password: str | None,
        commands: list[str],
        deadline: Deadline,
        keys: list[str] | None = None,
    ) -> subprocess.CompletedProcess:
        """以 console、ssh 或 rdp 登入並逐行輸入 commands；輸出在 stdout，登入失敗時結束碼不是 0。

        keys 只用於 rdp：在桌面的文字輸入視窗送出的按鍵。
        """
        raise NotImplementedError

    def clones(self, deadline: Deadline) -> AbstractContextManager[tuple["Session", "Session"]]:
        """把目前環境存成暫時映像並給出兩個 Session；離開 with 時全部刪除。"""
        raise NotImplementedError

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
