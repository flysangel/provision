"""Podman 容器層（research.md R8）。

映像以 digest 釘住，本機沒有時由 podman 下載。
"""

import secrets
import subprocess
from pathlib import Path

from tools.environments import CreateFailed, Deadline, Environment, Session, Timeout, absent, execute

CLEANUP_SECONDS = 60  # 清除另有自己的時限，不受總時限影響


def _remove(name: str) -> None:
    """強制移除容器；容器不存在或清除失敗都不回報，以免蓋掉原本的結果。"""
    try:
        execute(["podman", "rm", "--force", "--time", "0", "--ignore", name], Deadline(CLEANUP_SECONDS))
    except (Timeout, OSError):
        pass


def _checked(command: list[str], deadline: Deadline) -> None:
    """執行建立環境所需的命令；失敗時丟出 CreateFailed。"""
    try:
        result = execute(command, deadline)
    except OSError as error:
        raise CreateFailed(str(error)) from None
    if result.returncode != 0:
        raise CreateFailed(result.stderr)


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

    def close(self) -> None:
        _remove(self._name)


class Container(Environment):
    name = "container"
    default_timeout = 600

    def missing_tools(self) -> list[str]:
        return absent(["podman"])

    def create(self, platform: str, spec: dict, deadline: Deadline) -> ContainerSession:
        name = f"provision-test-{secrets.token_hex(6)}"
        image = spec["container"]
        try:
            _checked(
                ["podman", "run", "--detach", "--init", "--cgroups=disabled", "--name", name, image]
                + ["tail", "-f", "/dev/null"],
                deadline,
            )
        except BaseException:
            # 失敗、逾時或中斷時，容器可能已經建立
            _remove(name)
            raise
        return ContainerSession(name, image.partition("@")[2])
