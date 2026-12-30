"""系統容器層：以 Incus 建立全新的系統容器（research.md R9）。"""

import io
import secrets
import subprocess
import tarfile
import time
from pathlib import Path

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

POLL_SECONDS = 1.0
CLOSE_SECONDS = 60
REBOOT_SECONDS = 180  # 重開機到就緒的時限，另受總時限限制
SHUTDOWN_SECONDS = 60  # 正常關機的時限；超過就算失敗，不強制關機
PROBE_SECONDS = 15  # 每次檢查的時限；開機途中的命令可能卡住
# init 與網路就緒：有預設路由，且已經取得 DNS 設定
READY = 'ip route | grep -q "^default" && test -s /etc/resolv.conf'
EXTRACT = 'mkdir -p "$1" && tar -xf - -C "$1"'
# PID 1 的啟動時間（第 22 欄）。容器內的開機識別碼是主機的，重新啟動後不變；啟動時間由核心提供且只會增加，
# 也不像 /run 的標記檔那樣取決於 /run 是不是 tmpfs。第 2 欄的程式名稱可能含空格，所以先去除到最後一個 `)`
START_TIME = "sed 's/^.*) //' /proc/1/stat | cut -d ' ' -f 20"
# 開機流程已結束且網路就緒時，印出 PID 1 的啟動時間。
# softlevel 在啟動服務之前就會寫入，所以 OpenRC 另要確認 openrc 已結束
BOOTED = f"""
if [ -d /run/systemd/system ]; then
  case "$(systemctl is-system-running 2>/dev/null)" in
    running | degraded) ;;
    *) exit 1 ;;
  esac
else
  [ "$(cat /run/openrc/softlevel 2>/dev/null)" = default ] || exit 1
  if pidof openrc >/dev/null; then exit 1; fi
fi
{{ {READY}; }} || exit 1
{START_TIME}
"""
# 遠端桌面的轉送：在目標內以 Bash 的 /dev/tcp 連到 3389，標準輸入輸出接到該連線，目標不需另裝工具。
# 輸入結束後終止讀取端，才不會留下程序
FORWARD_RDP = "exec 3<>/dev/tcp/127.0.0.1/3389; cat <&3 & cat >&3; kill $!"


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

    def put(self, name: str, data: bytes, deadline: Deadline) -> None:
        target = ["sh", "-c", PUT, "sh", f"{self.base}/{name}"]
        try:
            result = execute(
                ["incus", "exec", self._name, "--mode=non-interactive", "--", *target], deadline, stdin=data
            )
        except OSError as error:
            raise CreateFailed(f"無法寫入檔案到容器：{error}") from error
        if result.returncode != 0:
            raise CreateFailed(f"無法寫入檔案到容器：{result.stderr.strip()}")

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
            forward = ["incus", "exec", self._name, "--mode=non-interactive", "--", "bash", "-c", FORWARD_RDP]
            return rdp.login(self, forward, user, password, commands, keys, deadline)

        def open_terminal(command: list[str]) -> list[str]:
            return ["incus", "exec", self._name, "--mode=interactive", "--", *command]

        return terminal.login(self, open_terminal, user, via, password, commands, deadline)

    def reboot(self, deadline: Deadline) -> None:
        limit = Deadline(min(REBOOT_SECONDS, deadline.remaining()))
        try:
            self._restart(limit)
        except Timeout:
            deadline.remaining()  # 總時限用完時丟出 Timeout
            raise RebootFailed(f"重開機後 {REBOOT_SECONDS} 秒內沒有就緒") from None
        except OSError as error:
            raise RebootFailed(f"無法重新啟動容器：{error}") from error

    def _restart(self, limit: Deadline) -> None:
        found = self.run(["sh", "-c", START_TIME], {}, limit)
        before = found.stdout.strip()
        if found.returncode != 0 or not before:
            raise RebootFailed(f"無法取得 PID 1 的啟動時間：{found.stderr.strip()}")
        result = execute(["incus", "restart", self._name, "--timeout", str(SHUTDOWN_SECONDS)], limit)
        if result.returncode != 0:
            raise RebootFailed(f"無法重新啟動容器：{result.stderr.strip()}")
        while True:
            try:
                probe = self.run(["sh", "-c", BOOTED], {}, Deadline(min(PROBE_SECONDS, limit.remaining())))
                after = probe.stdout.strip() if probe.returncode == 0 else ""
            except Timeout:  # 只是這次檢查逾時；limit 用完時由下面的 remaining 丟出
                after = ""
            if after == before:
                raise RebootFailed("容器沒有重新啟動：PID 1 的啟動時間沒有改變")
            if after:
                return
            time.sleep(min(POLL_SECONDS, limit.remaining()))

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
        # 系統容器內要執行 CRI-O 或建立 podman 的網路時，MUST 允許巢狀容器
        nesting = ["--config", "security.nesting=true"] if spec.get("nesting") else []
        try:
            launched = execute(["incus", "launch", spec["incus"], name, "--ephemeral", *nesting], deadline)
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
