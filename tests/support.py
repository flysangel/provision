"""共用測試輔助：模擬 GitHub 的發佈版、假的系統資訊與 PATH 替身。"""

import hashlib
import os
import shlex
import shutil
import subprocess
import tempfile
import threading
import unittest
from collections.abc import Callable
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

REPO = Path(__file__).resolve().parents[1]

posix_only = unittest.skipUnless(os.name == "posix", "需要 POSIX shell")


class ReleaseServer:
    """在 127.0.0.1 模擬 Release 與 raw 網址；以 with 使用。"""

    def __init__(self) -> None:
        self.latest: str | None = None
        self.requests: list[str] = []
        self.on_request: Callable[[str], None] | None = None
        self._files: dict[str, bytes] = {}  # 網址路徑對應到內容
        self._lock = threading.RLock()
        self._server: ThreadingHTTPServer | None = None
        self._thread: threading.Thread | None = None

    def __enter__(self) -> "ReleaseServer":
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self) -> None:
                status, headers, body = owner._answer(urlsplit(self.path).path)
                self.send_response(status)
                for name, value in headers.items():
                    self.send_header(name, value)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            do_HEAD = do_GET

            def log_message(self, format: str, *args: object) -> None:
                pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._thread = threading.Thread(target=self._server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        self._thread.start()
        return self

    def __exit__(self, *_: object) -> None:
        assert self._server and self._thread
        self._server.shutdown()
        self._server.server_close()
        self._thread.join()

    @property
    def _base(self) -> str:
        assert self._server, "ReleaseServer 必須以 with 使用"
        return f"http://127.0.0.1:{self._server.server_address[1]}"

    @property
    def env(self) -> dict[str, str]:
        return {"PROVISION_RELEASE_URL": f"{self._base}/releases", "PROVISION_RAW_URL": f"{self._base}/raw"}

    def _answer(self, path: str) -> tuple[int, dict[str, str], bytes]:
        with self._lock:
            self.requests.append(path)
        # 在鎖外呼叫，回呼才能發佈新版本而不擋住其他請求
        if self.on_request:
            self.on_request(path)
        with self._lock:
            if path == "/releases/latest":
                target = "/releases" if self.latest is None else f"/releases/tag/v{self.latest}"
                return 302, {"Location": self._base + target}, b""
            if path == "/releases" or path.startswith("/releases/tag/"):
                return 200, {"Content-Type": "text/plain"}, b"ok\n"
            body = self._files.get(path)
        if body is None:
            return 404, {"Content-Type": "text/plain"}, b"404: Not Found\n"
        return 200, {"Content-Type": "application/octet-stream"}, body

    def publish(self, version: str, files: dict[str, str], latest: bool = True, released: bool = True) -> None:
        """發佈一版；files 的路徑相對於 linux/。released=False 表示只有 tag。"""
        contents = {path: text.encode() for path, text in files.items()}
        with self._lock:
            for path, content in contents.items():
                self._files[self._raw(version, path)] = content
            if not released:
                return
            download = f"/releases/download/v{version}"
            self._files[f"{download}/SHA256SUMS"] = "".join(
                f"{hashlib.sha256(contents[path]).hexdigest()}  linux/{path}\n" for path in sorted(contents)
            ).encode()
            if "run.sh" in contents:
                self._files[f"{download}/run.sh"] = contents["run.sh"]
            if latest:
                self.latest = version

    def tamper(self, version: str, path: str, content: str) -> None:
        """替換 raw 的內容，SHA256SUMS 不變。"""
        with self._lock:
            self._files[self._raw(version, path)] = content.encode()

    def remove(self, version: str, path: str) -> None:
        """讓 raw 的檔案回應 404，SHA256SUMS 仍列出它。"""
        with self._lock:
            del self._files[self._raw(version, path)]

    @staticmethod
    def _raw(version: str, path: str) -> str:
        return f"/raw/v{version}/linux/{path}"


def release_files(scripts: dict[str, str]) -> dict[str, str]:
    """repo 真正的 run.sh 與 lib/，加上指定的腳本；路徑相對於 linux/。"""
    linux = REPO / "linux"
    real = [linux / "run.sh", *sorted((linux / "lib").glob("*.sh"))]
    return {file.relative_to(linux).as_posix(): file.read_text(encoding="utf-8") for file in real} | scripts


def script(body: str, summary: str = "示範") -> str:
    """符合 script-contract.md 的完整腳本。"""
    return (
        "#!/usr/bin/env bash\n"
        f"# provision:summary {summary}\n"
        "# provision:environments container system-container vm\n"
        "set -euo pipefail\n"
        '. "$(dirname "$0")/../lib/common.sh"\n'
        f"{body.rstrip()}\n"
    )


def os_release(directory: Path, distro: str = "ubuntu", version: str = "24.04") -> Path:
    file = directory / "os-release"
    file.write_text(f'ID={distro}\nVERSION_ID="{version}"\n', encoding="utf-8")
    return file


def _executables(path: str) -> dict[str, str]:
    """PATH 上的執行檔：名稱對應到絕對路徑，先出現的優先。"""
    found: dict[str, str] = {}
    for directory in filter(None, path.split(os.pathsep)):
        try:
            names = os.listdir(directory)
        except OSError:
            continue
        for name in names:
            file = os.path.abspath(os.path.join(directory, name))
            if name not in found and os.path.isfile(file) and os.access(file, os.X_OK):
                found[name] = file
    return found


def _stub(file: Path, body: str) -> None:
    file.write_text(f"#!/bin/sh\n{body}", encoding="utf-8")
    file.chmod(0o755)


def stub_path(
    directory: Path, machine: str = "x86_64", missing: tuple[str, ...] = (), uid: int = 0
) -> tuple[str, Path]:
    """建立 uname、id、apk、apt-get 的替身；回傳 PATH 與套件命令的紀錄檔。

    missing 的命令在 PATH 上找不到，直到替身的 apk add 或 apt-get install 被呼叫。
    """
    directory = directory.resolve()
    bin_dir = directory / "bin"
    bin_dir.mkdir(parents=True)
    log = directory / "install.log"
    original = os.environ.get("PATH", os.defpath)
    path = f"{bin_dir}{os.pathsep}{original}"
    install = ":"
    stubs = ("uname", "id", "apk", "apt-get")

    if missing:
        path = str(bin_dir)
        real = _executables(original)
        for name, file in real.items():
            if name not in missing and name not in stubs:
                (bin_dir / name).symlink_to(file)
        links = [
            shlex.join([real["ln"], "-sf", real[name], str(bin_dir / name)])
            for name in missing
            if name in real and name not in stubs
        ]
        install = "\n    ".join(links) or ":"

    _stub(
        bin_dir / "uname",
        f'case "$*" in\n*-m*) echo {shlex.quote(machine)} ;;\n*) echo Linux ;;\nesac\n',
    )
    _stub(bin_dir / "id", f"echo {uid}\n")
    for name in ("apk", "apt-get"):
        _stub(
            bin_dir / name,
            f"printf '%s\\n' \"{name} $*\" >>{shlex.quote(str(log))}\n"
            'for arg in "$@"; do\n'
            '  case "$arg" in\n'
            "  add | install)\n"
            f"    {install}\n"
            "    ;;\n"
            "  esac\n"
            "done\n",
        )
    return path, log


def run_entry(
    args: list[str],
    *,
    server: ReleaseServer | None,
    directory: Path,
    shell: str | None = "sh",
    entry: Path | None = None,
    distro: str = "ubuntu",
    version: str = "24.04",
    machine: str = "x86_64",
    missing: tuple[str, ...] = (),
    uid: int = 0,
    env: dict[str, str] | None = None,
    cwd: Path | None = None,
) -> subprocess.CompletedProcess:
    """在假的系統上執行入口；結果另有 install_log（套件命令的紀錄）。

    shell 為 None 時直接執行 entry。暫存目錄是 directory/tmp，供測試確認沒有殘留。
    """
    directory = directory.resolve()
    tmp = directory / "tmp"
    tmp.mkdir(parents=True, exist_ok=True)
    stubs = Path(tempfile.mkdtemp(prefix="stubs-", dir=directory))
    path, log = stub_path(stubs, machine, missing, uid)

    full_env = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
    # 沒有伺服器時指向不通的位址，測試不會連到真正的 GitHub
    nowhere = {"PROVISION_RELEASE_URL": "http://127.0.0.1:9/releases", "PROVISION_RAW_URL": "http://127.0.0.1:9/raw"}
    full_env |= server.env if server else nowhere
    full_env |= {
        "PROVISION_OS_RELEASE": str(os_release(stubs, distro, version)),
        "PATH": path,
        "LC_ALL": "C.UTF-8",
        "TMPDIR": str(tmp),
    }
    full_env |= env or {}

    command = [str(entry or REPO / "linux" / "run.sh"), *args]
    if shell is not None:
        # 先以原本的 PATH 找出 shell，missing 含有它時仍能啟動
        command.insert(0, shutil.which(shell) or shell)
    result = subprocess.run(
        command,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=60,
        env=full_env,
        cwd=cwd,
    )
    result.install_log = log.read_text(encoding="utf-8") if log.exists() else ""
    return result
