"""讀取 windows/ 的腳本、支援清單、內容指紋與校驗碼，以及 embed 與 windows-syntax（specs/006-windows-system-settings）。"""

import argparse
import base64
import codecs
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

from tools.scripts import _NAME, ROOT, Problem, ScriptError, _sha256

# 設定項目的套用順序；還原順序相反
ITEMS = (
    *("7zip", "system-tweaks", "tls", "ipv6", "power", "openssh", "windows-update"),
    *("logon-settings", "accounts", "hide-shutdown", "termwrap", "rds-host"),
)
# 整批入口、選單與狀態檢查；param 依各自的用法
BUNDLES = ("provision", "menu")
ENTRIES = (*BUNDLES, "remote-desktop-status")
COMMON = "windows/lib/common.ps1"
# 遠端桌面共用的部分；只寫入 REMOTE_DESKTOP_SCRIPTS
REMOTE_DESKTOP = "windows/lib/remote-desktop.ps1"
REMOTE_DESKTOP_SCRIPTS = ("accounts", "termwrap", "rds-host", "remote-desktop-status")
VERIFY_SUFFIX = ".verify.ps1"
FLAGS = "windows/flags.json"
MENU = "windows/menu.json"
PLATFORMS = "tools/windows-platforms.json"

_SERVERS = ("windows-server-2022", "windows-server-2025")
_CLIENTS = ("windows-10-22h2", "windows-11-24h2")
# 適用的系統（specs/007-windows-accounts-rdp/data-model.md「設定項目」）；沒有列出的項目適用全部系統
ITEM_PLATFORMS = {
    "logon-settings": (*_SERVERS, *_CLIENTS),
    "accounts": (*_SERVERS, *_CLIENTS),
    "hide-shutdown": (*_SERVERS, *_CLIENTS),
    "termwrap": _CLIENTS,
    "rds-host": _SERVERS,
}

ITEM_PARAM = (
    "param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', "
    "[string]$Version = '')"
)
STRICT = ("$ErrorActionPreference = 'Stop'", "Set-StrictMode -Version Latest")
COMMON_BEGIN = "# provision:common begin"
COMMON_END = "# provision:common end"
REMOTE_DESKTOP_BEGIN = "# provision:remote-desktop begin"
REMOTE_DESKTOP_END = "# provision:remote-desktop end"
_MARKERS = (COMMON_BEGIN, COMMON_END, REMOTE_DESKTOP_BEGIN, REMOTE_DESKTOP_END)

_HEADER = re.compile(r"# provision:([a-z-]+)(?: (.*))?")
_PLATFORM_LIST = re.compile(r"^\$ProvisionPlatforms = @\(\n(.*?)^\)$", re.MULTILINE | re.DOTALL)
_PLATFORM = re.compile(
    r"\s*@\{ Id = '([a-z0-9-]+)'; Build = ([0-9]+); Type = '(\w+)'; Editions = @\(('\w+'(?:, '\w+')*)\) \}\s*"
)
_SYNTAX_TIMEOUT = 600
# 檔案清單與結果都經由 UTF-8 的暫存檔傳遞：不受命令列長度與主控台編碼影響
_SYNTAX_COMMAND = r"""
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8 = New-Object System.Text.UTF8Encoding $false
[Console]::OutputEncoding = $utf8
$lines = New-Object 'System.Collections.Generic.List[string]'
$lines.Add("version`t$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)")
$index = 0
foreach ($file in [IO.File]::ReadAllLines($env:PROVISION_SYNTAX_FILES, $utf8)) {
    $tokens = $null
    $found = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$found)
    foreach ($item in $found) {
        $message = $item.Message -replace '\s+', ' '
        $lines.Add("error`t$index`t$($item.Extent.StartLineNumber)`t$message")
    }
    $index++
}
$lines.Add("parsed`t$index")
[IO.File]::WriteAllLines($env:PROVISION_SYNTAX_RESULT, $lines, $utf8)
"""


class SyntaxUnavailable(Exception):
    """無法以 Windows PowerShell 5.1 檢查語法。"""


@dataclass(frozen=True)
class Script:
    name: str
    summary: str
    reboot: bool

    @property
    def path(self) -> str:
        """相對於 repo，例如 windows/openssh.ps1。"""
        return script_path(self.name)

    @property
    def verify_path(self) -> str:
        return verify_path(self.name)


def script_path(name: str) -> str:
    return f"windows/{name}.ps1"


def verify_path(name: str) -> str:
    return f"windows/{name}{VERIFY_SUFFIX}"


def script_names(root: Path) -> list[str]:
    """全部腳本的名稱，不含驗證腳本與 lib/。"""
    return sorted(
        file.name.removesuffix(".ps1")
        for file in (root / "windows").glob("*.ps1")
        if not file.name.endswith(VERIFY_SUFFIX)
    )


def _read(file: Path, errors: str = "strict") -> str:
    """去掉 BOM 的內容；不轉換換行，才能逐位元組比較。"""
    return file.read_bytes().decode("utf-8-sig", errors)


def _section_lines(lines: list[str], begin: str = COMMON_BEGIN, end: str = COMMON_END) -> tuple[int, int] | None:
    """begin 與 end 標記的行索引；缺少、重複或順序相反時為 None。"""
    if lines.count(begin) != 1 or lines.count(end) != 1:
        return None
    first, last = lines.index(begin), lines.index(end)
    return (first, last) if first < last else None


def _section(text: str, begin: str, end: str) -> str | None:
    lines = text.split("\n")
    section = _section_lines(lines, begin, end)
    return "".join(f"{line}\n" for line in lines[section[0] + 1 : section[1]]) if section else None


def common_section(text: str) -> str | None:
    """begin 與 end 兩行之間的內容；標記缺少、重複或順序相反時為 None。"""
    return _section(text, COMMON_BEGIN, COMMON_END)


def remote_desktop_section(text: str) -> str | None:
    """遠端桌面區段的內容；標記缺少、重複或順序相反時為 None。"""
    return _section(text, REMOTE_DESKTOP_BEGIN, REMOTE_DESKTOP_END)


def has_remote_desktop(text: str) -> bool:
    """有任何一個遠端桌面區段的標記，包含不完整的。"""
    lines = text.split("\n")
    return REMOTE_DESKTOP_BEGIN in lines or REMOTE_DESKTOP_END in lines


def _param_lines(lines: list[str]) -> int | None:
    """開頭的 param(...) 佔幾行；不是 param、括號沒有結束或同一行還有其他內容時為 None。"""
    if not lines or not lines[0].startswith("param("):
        return None
    text = "\n".join(lines)
    depth = 0
    position = 0
    while position < len(text):
        char = text[position]
        if char == "'":
            position = text.find("'", position + 1)
        elif char == '"':
            position += 1
            while position < len(text) and text[position] != '"':
                position += 2 if text[position] == "`" else 1
        elif text.startswith("<#", position):
            position = text.find("#>", position)
        elif char == "#":
            position = text.find("\n", position)
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                rest = text[position + 1 :].split("\n", 1)[0]
                return None if rest.strip() else text.count("\n", 0, position) + 1
        if position < 0:
            return None
        position += 1
    return None


def _strict(file: str, lines: list[str], item: bool) -> tuple[int | None, list[Problem]]:
    """lines 開頭依序是 param 與嚴格模式的兩行；回傳它們佔的行數，不符時為 None。"""
    if item:
        count = 1 if lines[:1] == [ITEM_PARAM] else None
        reason = f"檔頭之後必須是這一行：{ITEM_PARAM}"
    else:
        count = _param_lines(lines)
        reason = "檔頭之後必須是 param(...)，且同一行沒有其他內容"
    if count is None:
        return None, [Problem(file, "windows-header", reason)]
    if tuple(lines[count : count + 2]) != STRICT:
        return None, [Problem(file, "windows-header", f"param 之後的兩行必須依序是 {STRICT[0]} 與 {STRICT[1]}")]
    return count + 2, []


def _script(root: Path, name: str) -> tuple[Script, list[Problem]]:
    file = script_path(name)
    problems: list[Problem] = []

    def bad(reason: str) -> None:
        problems.append(Problem(file, "windows-header", reason))

    if not _NAME.fullmatch(name):
        bad("檔名必須符合 [a-z0-9][a-z0-9-]*")
    lines = _read(root / file, "replace").split("\n")
    order: list[str] = []
    values: dict[str, str] = {}
    for line in lines:
        match = _HEADER.fullmatch(line)
        if not match or line in (COMMON_BEGIN, COMMON_END):
            break
        order.append(match[1])
        values[match[1]] = (match[2] or "").strip()
    if order != ["summary", "reboot"]:
        bad("檔頭必須從第一行起依序是 summary 與 reboot")
    if not values.get("summary") or "\t" in values["summary"]:
        bad("summary 必須有內容且不含 tab")
    reboot = values.get("reboot")
    if reboot not in ("yes", "no"):
        bad("reboot 必須是 yes 或 no")
    elif name in ENTRIES and reboot != "no":
        bad(f"{name} 的 reboot 必須是 no")

    body = lines[len(order) :]
    count, found = _strict(file, body, name not in ENTRIES)
    problems += found
    if _section_lines(lines) is None:
        bad(f"{COMMON_BEGIN} 與 {COMMON_END} 必須依序各有一行")
    elif count is not None and body[count : count + 1] != [COMMON_BEGIN]:
        bad(f"嚴格模式的下一行必須是 {COMMON_BEGIN}")
    return Script(name, values.get("summary", ""), reboot == "yes"), problems


def _verify_script(root: Path, file: str) -> list[Problem]:
    """param 之前只能有註解與空行；不得使用共用區段。"""
    lines = _read(root / file, "replace").split("\n")
    start = 0
    while start < len(lines) and (not lines[start].strip() or lines[start].startswith("#")):
        start += 1
    problems = _strict(file, lines[start:], False)[1]
    if any(line.strip() in _MARKERS for line in lines):
        problems.append(Problem(file, "windows-header", "驗證腳本不得有 common 或 remote-desktop 區段"))
    return problems


def scan(root: Path) -> tuple[dict[str, Script], list[Problem]]:
    """讀取全部腳本；回傳可解析的內容與 windows-header 的問題。是否成對由 windows-items 檢查。"""
    scripts: dict[str, Script] = {}
    problems: list[Problem] = []
    for name in script_names(root):
        scripts[name], found = _script(root, name)
        problems += found
    for file in sorted((root / "windows").glob(f"*{VERIFY_SUFFIX}")):
        problems += _verify_script(root, f"windows/{file.name}")
    return scripts, problems


def load(root: Path) -> dict[str, Script]:
    """讀取全部腳本；有問題就以 ScriptError 停止。"""
    scripts, problems = scan(root)
    if problems:
        raise ScriptError(problems)
    return scripts


def _library_text(root: Path, file: str) -> str:
    """要嵌入的內容：原稿去掉 BOM；不能嵌入時丟 ScriptError。"""

    def error(reason: str) -> ScriptError:
        return ScriptError([Problem(file, "windows-common", reason)])

    try:
        text = _read(root / file)
    except FileNotFoundError:
        raise error("檔案不存在") from None
    except UnicodeDecodeError:
        raise error("不是 UTF-8") from None
    if "\r" in text:
        raise error("換行必須是 LF")
    if text and not text.endswith("\n"):
        raise error("最後一行必須有換行")
    if any(line.strip() in _MARKERS for line in text.split("\n")):
        raise error("內容不能有 common 或 remote-desktop 的 begin、end 標記行")
    return text


def common_text(root: Path) -> str:
    """COMMON 的內容；不能嵌入時丟 ScriptError。"""
    return _library_text(root, COMMON)


def remote_desktop_text(root: Path) -> str:
    """REMOTE_DESKTOP 的內容；不能嵌入時丟 ScriptError。"""
    return _library_text(root, REMOTE_DESKTOP)


def _embedded(text: str, begin: str, end: str, content: str) -> str | None:
    """把 content 寫入一個區段；標記不完整時為 None。"""
    lines = text.split("\n")
    section = _section_lines(lines, begin, end)
    if section is None:
        return None
    return "\n".join(lines[: section[0] + 1]) + "\n" + content + "\n".join(lines[section[1] :])


def embed(root: Path) -> list[str]:
    """把 COMMON 寫入每支腳本，REMOTE_DESKTOP 寫入有它的標記的腳本；回傳有改變的檔案。

    有任何問題時不寫入任何檔案。
    """
    common = common_text(root)
    remote_desktop: str | None = None  # 有腳本使用時才讀取
    changed: dict[str, bytes] = {}
    problems: list[Problem] = []
    for file in map(script_path, script_names(root)):
        content = (root / file).read_bytes()
        bom = codecs.BOM_UTF8 if content.startswith(codecs.BOM_UTF8) else b""
        try:
            text = content.removeprefix(bom).decode("utf-8")
        except UnicodeDecodeError:
            problems.append(Problem(file, "windows-common", "不是 UTF-8"))
            continue
        sections = [(COMMON_BEGIN, COMMON_END, common)]
        if has_remote_desktop(text):
            if remote_desktop is None:
                remote_desktop = remote_desktop_text(root)
            sections.append((REMOTE_DESKTOP_BEGIN, REMOTE_DESKTOP_END, remote_desktop))
        for begin, end, library in sections:
            updated = _embedded(text, begin, end, library)
            if updated is None:
                problems.append(Problem(file, "windows-common", f"{begin} 與 {end} 必須依序各有一行，換行是 LF"))
                break
            text = updated
        else:
            if bom + text.encode() != content:
                changed[file] = bom + text.encode()
    if problems:
        raise ScriptError(problems)
    for file, data in changed.items():
        (root / file).write_bytes(data)
    return list(changed)


def embed_main(args: argparse.Namespace, root: Path = ROOT) -> int:
    try:
        changed = embed(root)
    except ScriptError as error:
        print(error, file=sys.stderr)
        return 1
    for file in changed:
        print(f"已更新：{file}")
    if not changed:
        print("全部都是最新的")
    return 0


def all_ps1_files(root: Path) -> list[str]:
    """repo 內全部 .ps1，路徑相對於 repo；不能使用 git 時走訪目錄。"""
    try:
        result = subprocess.run(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            cwd=root,
            stdin=subprocess.DEVNULL,
            capture_output=True,
        )
        files = result.stdout.decode("utf-8", "surrogateescape").split("\0") if result.returncode == 0 else None
    except FileNotFoundError:
        files = None
    if files is None:
        files = []
        for directory, names, found in os.walk(root):
            names[:] = [name for name in names if name not in (".git", ".venv")]
            files += [(Path(directory) / name).relative_to(root).as_posix() for name in found]
    # git 也會列出已刪除但還在索引內的檔案
    return sorted({file for file in files if file.lower().endswith(".ps1") and (root / file).is_file()})


def _syntax_result(text: str, files: list[str]) -> list[Problem]:
    """解讀剖析結果；版本不是 5.1 或沒有檢查完全部檔案時丟 SyntaxUnavailable。"""
    rows = [line.split("\t", 3) for line in text.rstrip("\n").split("\n")]
    version = rows[0][1] if rows and rows[0][0] == "version" else "不明"
    if version != "5.1":
        raise SyntaxUnavailable(f"需要 Windows PowerShell 5.1，目前是 {version}")
    if rows[-1] != ["parsed", str(len(files))]:
        raise SyntaxUnavailable("剖析器沒有檢查完全部檔案")
    return [
        Problem(files[int(row[1])], "windows-syntax", f"第 {row[2]} 行：{row[3]}") for row in rows if row[0] == "error"
    ]


def syntax(root: Path, files: list[str]) -> list[Problem]:
    """以一次 powershell.exe 剖析全部檔案，不執行它們；無法檢查時丟 SyntaxUnavailable。"""
    if sys.platform != "win32":
        raise SyntaxUnavailable("windows-syntax 只能在 Windows 執行")
    program = shutil.which("powershell.exe")
    if not program:
        raise SyntaxUnavailable("找不到 powershell.exe")
    with tempfile.TemporaryDirectory() as directory:
        listing, output = Path(directory) / "files.txt", Path(directory) / "result.txt"
        listing.write_bytes("".join(f"{(root / file).resolve()}\n" for file in files).encode())
        command = base64.b64encode(_SYNTAX_COMMAND.encode("utf-16-le")).decode("ascii")
        try:
            result = subprocess.run(
                [program, "-NoProfile", "-NonInteractive", "-OutputFormat", "Text", "-EncodedCommand", command],
                env=os.environ | {"PROVISION_SYNTAX_FILES": str(listing), "PROVISION_SYNTAX_RESULT": str(output)},
                stdin=subprocess.DEVNULL,
                capture_output=True,
                encoding="utf-8",
                errors="replace",
                timeout=_SYNTAX_TIMEOUT,
            )
        except subprocess.TimeoutExpired:
            raise SyntaxUnavailable(f"powershell.exe 超過 {_SYNTAX_TIMEOUT} 秒沒有完成") from None
        if result.returncode != 0 or not output.is_file():
            detail = " ".join(result.stderr.split())
            raise SyntaxUnavailable(f"powershell.exe 執行失敗，結束碼為 {result.returncode}：{detail}")
        return _syntax_result(output.read_text(encoding="utf-8"), files)


def syntax_main(args: argparse.Namespace, root: Path = ROOT) -> int:
    files = all_ps1_files(root)
    try:
        problems = syntax(root, files)
    except SyntaxUnavailable as error:
        print(f"沒有檢查語法：{error}", file=sys.stderr)
        return 1
    for problem in problems:
        print(problem)
    count = f"{len(files)} 個檔案"
    print(f"語法檢查未通過：{count}，{len(problems)} 個問題" if problems else f"語法檢查通過：{count}")
    return 1 if problems else 0


def _own_files(root: Path, name: str) -> set[str]:
    """腳本、驗證腳本與案例的檔案中存在的部分；名稱不含點，所以不會配對到其他項目的案例。"""
    if not (root / script_path(name)).is_file():
        raise FileNotFoundError(f"腳本不存在：{script_path(name)}")
    files = {script_path(name), verify_path(name), f"cases/windows/{name}.json"}
    # 前置、改變與 steps 流程的腳本：<項目>.<案例>.<名稱>.ps1
    return files | {f"cases/windows/{f.name}" for f in (root / "cases/windows").glob(f"{name}.*.*.ps1")}


def fingerprint_files(root: Path, name: str) -> list[str]:
    """內容指紋的輸入中存在的檔案，路徑相對於 repo；腳本本身不存在時丟 FileNotFoundError。"""
    files = _own_files(root, name)
    if name in BUNDLES:
        # menu 的輸入包含 provision 的全部輸入
        files |= _own_files(root, "provision") | {FLAGS, MENU}
        files |= {script_path(item) for item in script_names(root) if item not in ENTRIES}
    return sorted(file for file in files if (root / file).is_file())


def fingerprint(root: Path, name: str) -> str:
    """內容指紋；算法與 Linux 相同。"""
    lines = [f"{_sha256(root / file)}  {file}\n" for file in fingerprint_files(root, name)]
    return hashlib.sha256("".join(lines).encode()).hexdigest()


def published_files(root: Path) -> list[str]:
    """可取用的檔案，路徑相對於 repo；不含驗證腳本與 lib/。"""
    return sorted([*map(script_path, script_names(root)), *(f for f in (FLAGS, MENU) if (root / f).is_file())])


def release_assets(root: Path) -> list[str]:
    """發佈檔案中要作為 Release 附件的 .ps1。"""
    return [file for file in published_files(root) if file.endswith(".ps1")]


def manifest(root: Path) -> str:
    """Release 附件 SHA256SUMS 中 windows/ 的行。"""
    return "".join(f"{_sha256(root / file)}  {file}\n" for file in published_files(root))


def load_platforms(root: Path) -> dict[str, dict]:
    """PLATFORMS 的 platforms：識別字對應到實測映像。"""
    return json.loads((root / PLATFORMS).read_text(encoding="utf-8"))["platforms"]


def supported_platforms(root: Path) -> dict[str, dict] | None:
    """COMMON 內的支援清單，每個系統一行；找不到或格式錯誤時為 None。"""
    try:
        blocks = _PLATFORM_LIST.findall(_read(root / COMMON))
    except (OSError, UnicodeDecodeError):
        return None
    if len(blocks) != 1:
        return None
    platforms: dict[str, dict] = {}
    for line in blocks[0].splitlines():
        match = _PLATFORM.fullmatch(line)
        if not match or match[1] in platforms:
            return None
        platforms[match[1]] = {
            "build": int(match[2]),
            "installation_type": match[3],
            "edition_ids": re.findall(r"\w+", match[4]),
        }
    return platforms or None
