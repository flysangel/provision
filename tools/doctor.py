"""檢查開發環境；只回報，不安裝任何東西（contracts/tools-cli.md「doctor」、research.md R18）。"""

import argparse
import os
import re
import subprocess

from tools.environments import absent, rdp
from tools.environments.vm import VirtualMachine

SECONDS = 10

# 命令對應到 --version 輸出的樣式，用來確認種類；群組是版本
REQUIRED = {
    "git": r"git version (\S+)",
    "bash": r"GNU bash, .*?version (\S+)",
    "shellcheck": r"ShellCheck - shell script analysis tool\s+version: (\S+)",
    "shfmt": r"v?([0-9]+\.[0-9]+\.[0-9]+)\s*\Z",
    "gh": r"gh version (\S+)",
}
# 與 .github/workflows/check.yml 相同的版本，本機與 CI 才有相同結果
PINNED = {"shellcheck": "0.11.0", "shfmt": "3.8.0"}
# Windows 11 需要的 Secure Boot 韌體（Ubuntu 的 ovmf 套件），缺任一個就算缺少 OVMF
OVMF_CODE = "/usr/share/OVMF/OVMF_CODE_4M.ms.fd"
OVMF_VARS = "/usr/share/OVMF/OVMF_VARS_4M.ms.fd"


def _version(command: str) -> tuple[str | None, str]:
    """回傳版本與問題；沒有問題時為空字串。"""
    if absent([command]):
        return None, "找不到命令"
    try:
        result = subprocess.run(
            [command, "--version"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=SECONDS,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None, "無法查詢版本"
    match = re.match(REQUIRED[command], result.stdout)
    if result.returncode != 0 or not match:
        return None, "同名但不是預期的軟體"
    return match[1], ""


def missing_test_tools() -> list[str]:
    """缺少的實測工具。只確認檔案是否存在：有的系統以會觸發安裝的替身代替這些命令。"""
    return absent(["podman", "incus"]) + VirtualMachine().missing_tools()


def missing_windows_tools() -> list[str]:
    """Windows 實測另外需要、缺少的工具。只確認命令或檔案是否存在，不執行。"""
    missing = absent(["genisoimage", "swtpm"])
    if not all(os.path.isfile(path) for path in (OVMF_CODE, OVMF_VARS)):
        missing.append("OVMF")
    return missing


def main(args: argparse.Namespace) -> int:
    failed = False
    for command in REQUIRED:
        version, problem = _version(command)
        if problem:
            failed = True
            print(f"失敗：{command}：{problem}")
            continue
        print(f"通過：{command} {version}")
        if version != PINNED.get(command, version):
            print(f"提示：{command} 的固定版本是 {PINNED[command]}，檢查結果可能與 GitHub Actions 不同")
    for tool in missing_test_tools():
        print(f"提示：缺少實測工具 {tool}，需要它的那一層無法實測")
    for tool in missing_windows_tools():
        print(f"提示：缺少 {tool}，Windows 實測無法進行")
    # 遠端桌面登入需要的本機工具；缺少時只提示，不影響結束碼
    for tool in rdp.missing_tools():
        print(f"提示：缺少 {tool}，使用遠端桌面登入的案例無法實測")
    print("環境檢查未通過" if failed else "環境檢查通過")
    return 1 if failed else 0
