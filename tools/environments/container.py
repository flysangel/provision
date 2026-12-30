"""Podman 容器層（research.md R8）。

映像以 digest 釘住，本機沒有時由 podman 下載。
"""

import secrets
import subprocess
from collections.abc import Iterator
from contextlib import ExitStack, contextmanager
from pathlib import Path

from tools.environments import PUT, CreateFailed, Deadline, Environment, Session, Timeout, absent, execute, terminal

CLEANUP_SECONDS = 60  # 每次清除另有自己的時限，不受總時限影響


def _clean(command: list[str]) -> None:
    """執行清除命令；失敗時不回報，以免蓋掉原本的結果。"""
    try:
        execute(command, Deadline(CLEANUP_SECONDS))
    except (Timeout, OSError):
        pass


def _remove(name: str) -> None:
    """強制移除容器；容器可以不存在。"""
    _clean(["podman", "rm", "--force", "--time", "0", "--ignore", name])


def _remove_image(image: str) -> None:
    """強制移除映像；映像可以不存在。"""
    _clean(["podman", "rmi", "--force", "--ignore", image])


def _checked(command: list[str], deadline: Deadline, stdin: bytes | None = None) -> None:
    """執行建立環境所需的命令；失敗時丟出 CreateFailed。"""
    try:
        result = execute(command, deadline, stdin)
    except OSError as error:
        raise CreateFailed(str(error)) from None
    if result.returncode != 0:
        raise CreateFailed(result.stderr)


def _new_name() -> str:
    return f"provision-test-{secrets.token_hex(6)}"


def _start(name: str, image: str, deadline: Deadline) -> None:
    """在背景啟動容器；失敗時容器可能已經建立，由呼叫端移除。"""
    _checked(
        ["podman", "run", "--detach", "--init", "--cgroups=disabled", "--name", name, image]
        + ["tail", "-f", "/dev/null"],
        deadline,
    )


class ContainerSession(Session):
    base = "/opt/provision-test"

    def __init__(self, name: str, image: str):
        self._name = name
        self.image = image

    def copy(self, source: Path, name: str, deadline: Deadline) -> None:
        target = f"{self.base}/{name}"
        # 目的目錄先存在，`/.` 才是複製內容而不是多一層目錄
        _checked(["podman", "exec", self._name, "mkdir", "-p", target], deadline)
        _checked(["podman", "cp", f"{source}/.", f"{self._name}:{target}"], deadline)

    def run(self, command: list[str], env: dict[str, str], deadline: Deadline) -> subprocess.CompletedProcess:
        options = [part for key, value in env.items() for part in ("--env", f"{key}={value}")]
        return execute(["podman", "exec", *options, self._name, *command], deadline)

    def put(self, name: str, data: bytes, deadline: Deadline) -> None:
        command = ["podman", "exec", "--interactive", self._name, "sh", "-c", PUT, "sh", f"{self.base}/{name}"]
        _checked(command, deadline, data)

    def login(
        self, user: str, via: str, password: str | None, commands: list[str], deadline: Deadline
    ) -> subprocess.CompletedProcess:
        def open_terminal(command: list[str]) -> list[str]:
            return ["podman", "exec", "--interactive", "--tty", self._name, *command]

        return terminal.login(self, open_terminal, user, via, password, commands, deadline)

    @contextmanager
    def clones(self, deadline: Deadline) -> Iterator[tuple[Session, Session]]:
        image = f"localhost/{_new_name()}"
        first, second = _new_name(), _new_name()
        # 先登記清除再建立，失敗或中斷時才不會遺漏；離開時先移除容器再移除映像
        with ExitStack() as cleanup:
            cleanup.callback(_remove_image, image)
            # 沒有 cgroup 的容器不能暫停
            _checked(["podman", "commit", "--quiet", "--pause=false", self._name, image], deadline)
            for name in (first, second):
                cleanup.callback(_remove, name)
                _start(name, image, deadline)
            yield ContainerSession(first, self.image), ContainerSession(second, self.image)

    def close(self) -> None:
        _remove(self._name)


class Container(Environment):
    name = "container"
    default_timeout = 600

    def missing_tools(self) -> list[str]:
        return absent(["podman"])

    def create(self, platform: str, spec: dict, deadline: Deadline) -> ContainerSession:
        name = _new_name()
        image = spec["container"]
        try:
            _start(name, image, deadline)
        except BaseException:
            # 失敗、逾時或中斷時，容器可能已經建立
            _remove(name)
            raise
        return ContainerSession(name, image.partition("@")[2])
