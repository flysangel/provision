"""Windows 腳本的共用測試輔助：假的發佈內容、測試用腳本、暫時的登錄機碼，以及以 powershell.exe 執行。

腳本的文字以 BOM 開頭、換行是 LF；寫入檔案時使用 write_bytes(text.encode())，write_text 在 Windows 會改變換行。
"""

import contextlib
import hashlib
import os
import re
import shutil
import subprocess
import sys
import unittest
import uuid
from collections.abc import Iterator
from pathlib import Path

from tests import support
from tools import windows_scripts

BOM = "\ufeff"
# common.ps1 頂端供測試替換的變數
STATE_DIRECTORY = "ProvisionStateDirectory"
STATE_KEY = "ProvisionStateKey"
SYSTEM_KEY = "ProvisionSystemKey"
# 受支援的系統，作為 temporary_key 的內容；PLATFORM 是它的識別字
SUPPORTED_SYSTEM = {"CurrentBuildNumber": "26100", "InstallationType": "Server", "EditionID": "ServerDatacenter"}
PLATFORM = "windows-server-2025"

_TIMEOUT = 300

# 在 Windows 找不到 powershell.exe 時不略過，由 powershell() 讓測試失敗
powershell_only = unittest.skipUnless(
    sys.platform == "win32", "需要 Windows PowerShell 5.1（powershell.exe），只在 Windows 執行"
)


class WindowsReleaseServer(support.ReleaseServer):
    """發佈 windows/ 的檔案；tamper 與 remove 的路徑同樣相對於 windows/。"""

    def publish(self, version: str, files: dict[str, str], latest: bool = True, released: bool = True) -> None:
        """發佈一版；files 的鍵是檔名，例如 power.ps1、flags.json。released=False 表示只有 tag。"""
        contents = {name: text.encode() for name, text in files.items()}
        with self._lock:
            for name, content in contents.items():
                self._files[self._raw(version, name)] = content
            if not released:
                return
            download = f"/releases/download/v{version}"
            self._files[f"{download}/SHA256SUMS"] = "".join(
                f"{hashlib.sha256(contents[name]).hexdigest()}  windows/{name}\n" for name in sorted(contents)
            ).encode()
            for name, content in contents.items():
                if name.endswith(".ps1"):
                    self._files[f"{download}/{name}"] = content
            if latest:
                self.latest = version

    @staticmethod
    def _raw(version: str, path: str) -> str:
        return f"/raw/v{version}/windows/{path}"


def _quote(text: str) -> str:
    return "'" + text.replace("'", "''") + "'"


def _replace_once(pattern: str, replacement: str, text: str) -> str:
    # 以函式傳入取代的內容，路徑中的反斜線才不會被當成跳脫字元
    text, count = re.subn(pattern, lambda _: replacement, text, flags=re.MULTILINE | re.DOTALL)
    if count != 1:
        raise ValueError(f"必須剛好有一處符合 {pattern}，實際是 {count} 處")
    return text


def replace_variables(text: str, variables: dict[str, str]) -> str:
    """替換共用區段頂端的變數；鍵是 STATE_DIRECTORY 等名稱。text 是 common.ps1 或已嵌入它的腳本。"""
    for name, value in variables.items():
        text = _replace_once(rf"^\${re.escape(name)} = [^\n]*$", f"${name} = {_quote(value)}", text)
    return text


def replace_platforms(text: str, platforms: dict[str, dict]) -> str:
    """替換支援清單；platforms 的格式與 windows_scripts.supported_platforms 的回傳值相同。"""
    rows = "".join(
        f"    @{{ Id = {_quote(name)}; Build = {platform['build']}; Type = {_quote(platform['installation_type'])}; "
        f"Editions = @({', '.join(map(_quote, platform['edition_ids']))}) }}\n"
        for name, platform in platforms.items()
    )
    return _replace_once(r"^\$ProvisionPlatforms = @\(\n.*?^\)$", f"$ProvisionPlatforms = @(\n{rows})", text)


def embed_common(text: str, variables: dict[str, str] | None = None) -> str:
    """把 repo 的 common.ps1 寫入腳本的共用區段，再替換變數；原本的區段可以是空的。"""
    if windows_scripts.common_section(text) is None:
        raise ValueError("腳本必須依序各有一行 common begin 與 common end")
    begin, end = f"\n{windows_scripts.COMMON_BEGIN}\n", f"{windows_scripts.COMMON_END}\n"
    head, rest = text.split(begin, 1)
    tail = rest.split(end, 1)[1]
    common = replace_variables(windows_scripts.common_text(support.REPO), variables or {})
    return head + begin + common + end + tail


def script(
    body: str,
    *,
    variables: dict[str, str] | None = None,
    param: str = windows_scripts.ITEM_PARAM,
    summary: str = "示範",
    reboot: str = "no",
) -> str:
    """符合 contracts/scripts.md 的完整腳本，含 BOM 與共用區段。"""
    lines = [
        f"{BOM}# provision:summary {summary}",
        f"# provision:reboot {reboot}",
        param,
        *windows_scripts.STRICT,
        windows_scripts.COMMON_BEGIN,
        windows_scripts.COMMON_END,
        body.rstrip(),
    ]
    return embed_common("\n".join(lines) + "\n", variables)


def _delete_key(path: str) -> None:
    import winreg

    access = winreg.KEY_READ | winreg.KEY_WOW64_64KEY
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, path, 0, access) as key:
        children = [winreg.EnumKey(key, index) for index in range(winreg.QueryInfoKey(key)[0])]
    for child in children:
        _delete_key(rf"{path}\{child}")
    winreg.DeleteKeyEx(winreg.HKEY_CURRENT_USER, path, winreg.KEY_WOW64_64KEY)


@contextlib.contextmanager
def temporary_key(values: dict[str, str] | None = None) -> Iterator[str]:
    """在 HKCU 建立這次專用的機碼並寫入字串值；產生 'HKCU\\...' 的路徑，結束時連同子機碼刪除。只能在 Windows 使用。"""
    import winreg

    path = rf"Software\provision-test-{uuid.uuid4().hex}"
    try:
        # 腳本一律讀取 64 位元的檢視
        access = winreg.KEY_WRITE | winreg.KEY_WOW64_64KEY
        with winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, path, 0, access) as key:
            for name, value in (values or {}).items():
                winreg.SetValueEx(key, name, 0, winreg.REG_SZ, value)
        yield rf"HKCU\{path}"
    finally:
        # 腳本可能已經刪除它
        with contextlib.suppress(FileNotFoundError):
            _delete_key(path)


def powershell() -> str:
    """powershell.exe 的路徑；找不到時測試失敗。"""
    program = shutil.which("powershell.exe")
    if not program:
        raise AssertionError("找不到 powershell.exe")
    return program


def run_script(
    file: Path,
    args: list[str],
    *,
    server: support.ReleaseServer | None,
    env: dict[str, str] | None = None,
    cwd: Path | None = None,
    timeout: float = _TIMEOUT,
) -> subprocess.CompletedProcess:
    """以 powershell.exe -File 執行腳本；輸出是文字。"""
    # 由 PowerShell 7 啟動測試時，繼承的 PSModulePath 會讓 5.1 載入不相容的模組；移除後 5.1 使用自己的預設值
    full_env = {
        name: value
        for name, value in os.environ.items()
        if not name.upper().startswith("PROVISION_") and name.upper() != "PSMODULEPATH"
    }
    # 沒有伺服器時指向不通的位址，測試不會連到真正的 GitHub
    nowhere = {"PROVISION_RELEASE_URL": "http://127.0.0.1:9/releases", "PROVISION_RAW_URL": "http://127.0.0.1:9/raw"}
    full_env |= server.env if server else nowhere
    full_env |= env or {}
    return subprocess.run(
        [powershell(), "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(file), *args],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        encoding="utf-8",
        # 共用區段的輸出是 UTF-8；PowerShell 自己的錯誤可能不是，仍要能顯示
        errors="replace",
        timeout=timeout,
        env=full_env,
        cwd=cwd,
    )
