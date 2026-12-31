"""Windows 的離線檢查（specs/006-windows-system-settings 與 007-windows-accounts-rdp 的 contracts/tools-cli.md「check」）。

不連網、不需要 Windows，也不檢查 PowerShell 語法。一次回報全部問題；壞掉或缺少的檔案是問題，不是例外。
"""

import codecs
import json
import os
import re
import subprocess
from pathlib import Path

from tools import windows_cases, windows_scripts
from tools.scripts import _NAME, Problem, ScriptError
from tools.windows_scripts import (
    BUNDLES,
    COMMON,
    COMMON_END,
    ENTRIES,
    FLAGS,
    ITEM_PLATFORMS,
    ITEMS,
    MENU,
    PLATFORMS,
    REMOTE_DESKTOP,
    REMOTE_DESKTOP_BEGIN,
    REMOTE_DESKTOP_SCRIPTS,
    VERIFY_SUFFIX,
)

_MENU_FIELDS = {"name", "summary", "platforms"}
# 旗標必須是 false 的項目；其他都必須是 true
DISABLED = ("termwrap", "rds-host")
# 選單中必須依序排列的項目；只比對存在的
_ORDERS = (("openssh", "windows-update"), ("accounts", "termwrap", "rds-host"))


def _patterns(*pairs: tuple[str, str]) -> tuple[tuple[str, re.Pattern[str]], ...]:
    return tuple((label, re.compile(pattern, re.IGNORECASE)) for label, pattern in pairs)


# 等待輸入、開啟視窗或重開機的寫法；PowerShell 不分大小寫，註解行也算
_INTERACTIVE = _patterns(
    ("Read-Host", r"\bRead-Host\b"),
    ("pause", r"(?<![\w$.:-])pause(?![\w.-])"),
    ("ReadKey", r"\bReadKey\b"),
    # 只認主控台與 $Host.UI 的讀取；讀取檔案或子行程的 ReadToEnd、ReadAllLines 不算
    ("讀取主控台", r"(?:\[(?:System\.)?Console\]::(?:In\.)?|\$Host\.UI\.)Read\w*\s*\("),
    ("PromptForChoice", r"\bPromptFor(?:Choice|Credential)\b"),
    ("Out-GridView", r"\bOut-GridView\b"),
    ("Show-Command", r"\bShow-Command\b"),
    ("Get-Credential", r"\bGet-Credential\b"),
    ("MessageBox", r"\bMessageBox\b"),
    ("ShowDialog", r"\bShowDialog\b"),
    ("Restart-Computer", r"\bRestart-Computer\b"),
    ("Stop-Computer", r"\bStop-Computer\b"),
    ("shutdown", r"(?<![\w$-])shutdown(?![\w-])"),
    ("/reboot", r"/(?:reboot|forcerestart)(?![\w-])"),
    ("-Restart", r"(?<![\w-])-Restart(?![\w-])"),
)
# 更動防毒、檔案擁有權或 RDS 寬限期的寫法；只比對文字，不能證明腳本沒有這樣做
_TAMPERING = _patterns(
    ("RCM\\GracePeriod", r"RCM[\\/]+GracePeriod"),
    ("Set-MpPreference", r"\bSet-MpPreference\b"),
    ("Add-MpPreference", r"\bAdd-MpPreference\b"),
    ("takeown", r"(?<![\w$-])takeown(?![\w-])"),
)
_FORBIDDEN = (
    ("不得等待輸入、開啟視窗或重開機", _INTERACTIVE),
    ("不得更動防毒、檔案擁有權或 RDS 寬限期", _TAMPERING),
)

_BINARY_SUFFIXES = frozenset(
    ".exe .dll .msi .msix .msixbundle .msp .msu .appx .appxbundle .cab .sys .com .scr .ocx .cpl .drv .efi "
    ".so .dylib .a .lib .o .obj .ko .pyd .class .jar .deb .rpm .apk "
    ".iso .wim .esd .qcow2 .img .raw .vhd .vhdx .vmdk".split()
)
_BINARY_MAGIC = (
    (b"MZ", "PE"),
    (b"\x7fELF", "ELF"),
    (b"\xfe\xed\xfa\xce", "Mach-O"),
    (b"\xfe\xed\xfa\xcf", "Mach-O"),
    (b"\xce\xfa\xed\xfe", "Mach-O"),
    (b"\xcf\xfa\xed\xfe", "Mach-O"),
    (b"\xca\xfe\xba\xbe", "Mach-O 或 Java class"),
    (bytes.fromhex("D0CF11E0A1B11AE1"), "OLE（例如 MSI）"),
    (b"MSCF", "CAB"),
    (b"!<arch>", "ar 函式庫或套件"),
    (b"\xed\xab\xee\xdb", "RPM"),
)


def _read_json(root: Path, file: str, code: str) -> tuple[object, list[Problem]]:
    """無法讀取時回傳 None 與原因。"""
    try:
        text = (root / file).read_bytes().decode("utf-8-sig")
        return json.loads(text, object_pairs_hook=windows_cases._unique), []
    except FileNotFoundError:
        reason = "檔案不存在"
    except OSError:
        reason = "無法讀取"
    except UnicodeDecodeError:
        reason = "不是 UTF-8"
    except (ValueError, RecursionError):
        reason = "不是有效的 JSON，或同一個物件有重複的欄位"
    return None, [Problem(file, code, reason)]


def _tested_platforms(root: Path) -> dict[str, dict]:
    """PLATFORMS 的內容；無法讀取或格式不符時丟 OSError、ValueError 等。"""
    platforms = windows_scripts.load_platforms(root)
    if not isinstance(platforms, dict) or not all(isinstance(value, dict) for value in platforms.values()):
        raise ValueError("platforms 必須是物件")
    return platforms


def _encoding(root: Path, files: list[str]) -> list[Problem]:
    problems: list[Problem] = []

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "windows-encoding", reason))

    for file in files:
        try:
            content = (root / file).read_bytes()
        except OSError:
            bad(file, "無法讀取")
            continue
        if not content.startswith(codecs.BOM_UTF8):
            bad(file, "沒有 UTF-8 BOM")
        elif content.startswith(codecs.BOM_UTF8 * 2):
            bad(file, "有多個 UTF-8 BOM")
        try:
            content.decode("utf-8")
        except UnicodeDecodeError:
            bad(file, "不是合法的 UTF-8")
        if b"\r" in content:
            bad(file, "換行必須是 LF，不能有 CR")
    return problems


def _headers(root: Path) -> tuple[dict[str, windows_scripts.Script], list[Problem]]:
    try:
        return windows_scripts.scan(root)
    except OSError as error:
        file = Path(error.filename).relative_to(root).as_posix() if error.filename else "windows"
        return {}, [Problem(file, "windows-header", "無法讀取，其他腳本的檔頭也沒有檢查")]


def _common(root: Path) -> list[Problem]:
    try:
        common = windows_scripts.common_text(root).encode()
    except ScriptError as error:
        return error.problems
    except OSError:
        return [Problem(COMMON, "windows-common", "無法讀取")]
    problems: list[Problem] = []
    for name in windows_scripts.script_names(root):
        file = windows_scripts.script_path(name)
        try:
            text = (root / file).read_bytes().decode("utf-8-sig", "replace")
        except OSError:
            problems.append(Problem(file, "windows-common", "無法讀取"))
            continue
        section = windows_scripts.common_section(text)
        if section is None:
            problems.append(Problem(file, "windows-common", "沒有完整的共用區段"))
        elif section.encode() != common:
            problems.append(Problem(file, "windows-common", f"共用區段與 {COMMON} 不同，請執行 tools embed"))
    return problems


def _remote_desktop(root: Path) -> list[Problem]:
    """第二個內嵌區段；還沒有原稿也沒有使用它的腳本時不回報。"""
    names = windows_scripts.script_names(root)
    problems: list[Problem] = []

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "windows-common", reason))

    source = None
    needed = (root / REMOTE_DESKTOP).exists() or any(name in REMOTE_DESKTOP_SCRIPTS for name in names)
    try:
        source = windows_scripts.remote_desktop_text(root).encode()
    except ScriptError as error:
        if needed:
            problems += error.problems
    except OSError:
        if needed:
            bad(REMOTE_DESKTOP, "無法讀取")

    for name in names:
        file = windows_scripts.script_path(name)
        try:
            text = (root / file).read_bytes().decode("utf-8-sig", "replace")
        except OSError:
            bad(file, "無法讀取")
            continue
        if name not in REMOTE_DESKTOP_SCRIPTS:
            if windows_scripts.has_remote_desktop(text):
                bad(file, "不得有遠端桌面區段")
            continue
        section = windows_scripts.remote_desktop_section(text)
        if section is None:
            bad(file, "沒有完整的遠端桌面區段")
            continue
        if source is not None and section.encode() != source:
            bad(file, f"遠端桌面區段與 {REMOTE_DESKTOP} 不同，請執行 tools embed")
        if f"\n{COMMON_END}\n{REMOTE_DESKTOP_BEGIN}\n" not in text:
            bad(file, f"{REMOTE_DESKTOP_BEGIN} 必須是 {COMMON_END} 的下一行")
    return problems


def _flags(root: Path) -> tuple[set[str] | None, list[Problem]]:
    """旗標列出的項目；檔案無法使用時是 None。"""
    value, problems = _read_json(root, FLAGS, "windows-items")
    if problems:
        return None, problems
    if not isinstance(value, dict):
        return None, [Problem(FLAGS, "windows-items", "必須是物件")]
    problems = [
        Problem(FLAGS, "windows-items", f"項目 {name} 的旗標必須是 {'false' if name in DISABLED else 'true'}")
        for name, flag in value.items()
        if flag is not (name not in DISABLED)
    ]
    return set(value), problems


def _menu(root: Path, scripts: dict[str, windows_scripts.Script]) -> tuple[set[str] | None, list[Problem]]:
    """選單列出的項目；檔案無法使用時是 None。"""
    value, problems = _read_json(root, MENU, "windows-items")
    if problems:
        return None, problems
    if not isinstance(value, list):
        return None, [Problem(MENU, "windows-items", "必須是陣列")]

    def bad(reason: str) -> None:
        problems.append(Problem(MENU, "windows-items", reason))

    try:
        known = set(_tested_platforms(root))
    except (OSError, ValueError, KeyError, TypeError, RecursionError):
        # 原因由 windows-platforms 回報
        known = None
    names: list[str] = []
    for number, entry in enumerate(value, 1):
        if not isinstance(entry, dict):
            bad(f"第 {number} 個元素必須是物件")
            continue
        name = entry.get("name")
        where = f"項目 {name}" if isinstance(name, str) and name else f"第 {number} 個元素"
        if set(entry) != _MENU_FIELDS:
            bad(f"{where} 必須恰有 name、summary、platforms")
        if not isinstance(name, str) or not name:
            bad(f"{where} 的 name 必須是非空字串")
            continue
        if name in names:
            bad(f"項目 {name} 重複")
        names.append(name)
        if "summary" in entry and name in scripts and entry["summary"] != scripts[name].summary:
            bad(f"項目 {name} 的 summary 與 {scripts[name].path} 的檔頭不同")
        if "platforms" not in entry:
            continue
        platforms = entry["platforms"]
        if not isinstance(platforms, list) or not platforms or not all(isinstance(p, str) for p in platforms):
            bad(f"項目 {name} 的 platforms 必須是至少一個系統識別字的陣列")
            continue
        if len(set(platforms)) != len(platforms):
            bad(f"項目 {name} 的 platforms 有重複的值")
        for platform in platforms:
            if known is not None and platform not in known:
                bad(f"項目 {name} 有不認得的系統：{platform}")
        if name in ITEM_PLATFORMS and set(platforms) != set(ITEM_PLATFORMS[name]):
            bad(f"項目 {name} 的 platforms 必須是 {'、'.join(ITEM_PLATFORMS[name])}")

    # 套用順序就是元素順序
    for order in _ORDERS:
        present = [name for name in order if name in names]
        for first, second in zip(present, present[1:]):
            if names.index(first) > names.index(second):
                bad(f"項目 {first} 必須在 {second} 之前")
    return set(names), problems


def _items(root: Path, scripts: dict[str, windows_scripts.Script], cases: list[Problem]) -> list[Problem]:
    """任何一處出現的項目，其他每處都要有；cases 已回報的同一件事不再回報。"""
    flags, problems = _flags(root)
    menu, found = _menu(root, scripts)
    problems += found
    verifies = {f.name.removesuffix(VERIFY_SUFFIX) for f in (root / "windows").glob(f"*{VERIFY_SUFFIX}")}
    case_names = {f.stem for f in (root / windows_cases.CASES).glob("*.json") if _NAME.fullmatch(f.stem)}
    script_names = set(windows_scripts.script_names(root))
    names = script_names | verifies | case_names | (flags or set()) | (menu or set()) | set(BUNDLES)

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "windows-items", reason))

    for name in names:
        if name not in ITEMS and name not in ENTRIES:
            bad(windows_scripts.script_path(name), f"不認得的項目 {name}")
            continue
        for present, file, kind in ((flags, FLAGS, "旗標"), (menu, MENU, "選單元素")):
            if present is None:
                continue
            if name in ENTRIES:
                if name in present:
                    bad(file, f"{name} 是整批入口或選單，不得出現在{kind}")
            elif name not in present:
                bad(file, f"缺少項目 {name} 的{kind}")

        script, case = windows_scripts.script_path(name), windows_cases.case_file(name)
        if name not in script_names and Problem(case, "cases", f"沒有對應的腳本 {script}") not in cases:
            bad(script, f"缺少項目 {name} 的腳本")
        if name not in verifies:
            bad(windows_scripts.verify_path(name), f"缺少項目 {name} 的驗證腳本")
        if name not in case_names and Problem(case, "cases", f"缺少 {script} 的案例檔") not in cases:
            bad(case, f"缺少項目 {name} 的案例檔")
    return problems


def _forbidden(root: Path, files: list[str]) -> list[Problem]:
    problems: list[Problem] = []

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "windows-forbidden", reason))

    for file in files:
        try:
            lines = (root / file).read_bytes().decode("utf-8-sig", "replace").split("\n")
        except OSError:
            # 由 windows-encoding 回報
            continue
        for number, line in enumerate(lines, 1):
            for reason, patterns in _FORBIDDEN:
                for label, pattern in patterns:
                    if pattern.search(line):
                        bad(file, f"第 {number} 行：{reason}（{label}）")

    for directory in ("windows", windows_cases.CASES):
        for path in (root / directory).rglob("*"):
            file = path.relative_to(root).as_posix()
            if "rdpmultisession" in file.lower():
                bad(file, "檔名不得含有 RDPMultiSession")
            if not path.is_file():
                continue
            try:
                content = path.read_bytes()
            except OSError:
                bad(file, "無法讀取")
                continue
            # 去掉 NUL，UTF-16 的內容也比對得到
            if b"rdpmultisession" in content.replace(b"\0", b"").lower():
                bad(file, "內容不得含有 RDPMultiSession")
    return problems


def _platforms(root: Path) -> list[Problem]:
    problems: list[Problem] = []

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "windows-platforms", reason))

    supported = windows_scripts.supported_platforms(root)
    if supported is None:
        bad(COMMON, "沒有 $ProvisionPlatforms 清單，或格式不正確")
    try:
        tested = _tested_platforms(root)
    except FileNotFoundError:
        bad(PLATFORMS, "檔案不存在")
        return problems
    except (OSError, ValueError, KeyError, TypeError, RecursionError):
        bad(PLATFORMS, "無法讀取，或內容不是有效的 JSON 與 platforms 物件")
        return problems
    if supported is None:
        return problems

    for name in supported.keys() - tested.keys():
        bad(PLATFORMS, f"沒有 {COMMON} 支援的系統 {name}")
    for name in tested.keys() - supported.keys():
        bad(COMMON, f"支援清單沒有 {PLATFORMS} 的系統 {name}")
    for name in supported.keys() & tested.keys():
        for key in ("build", "installation_type"):
            if tested[name].get(key) != supported[name][key]:
                bad(PLATFORMS, f"{name} 的 {key} 與 {COMMON} 不同")
        if tested[name].get("edition_id") not in supported[name]["edition_ids"]:
            bad(PLATFORMS, f"{name} 的 edition_id 不在 {COMMON} 的 Editions 內")
    return problems


def _repo_files(root: Path) -> list[str]:
    """repo 內的檔案，含未追蹤但沒有忽略的；不能使用 git 時走訪目錄。"""
    try:
        result = subprocess.run(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            cwd=root,
            stdin=subprocess.DEVNULL,
            capture_output=True,
        )
        if result.returncode == 0:
            return sorted(set(filter(None, result.stdout.decode("utf-8", "surrogateescape").split("\0"))))
    except OSError:
        pass
    files: list[str] = []
    for directory, names, found in os.walk(root):
        names[:] = [name for name in names if name not in (".git", ".venv", "__pycache__")]
        files += [(Path(directory) / name).relative_to(root).as_posix() for name in found]
    return sorted(files)


def _binary(root: Path) -> list[Problem]:
    problems: list[Problem] = []
    length = max(len(magic) for magic, _ in _BINARY_MAGIC)
    for file in _repo_files(root):
        path = root / file
        # git 也會列出已刪除但還在索引內的檔案
        if not path.is_symlink() and not path.is_file():
            continue
        if path.suffix.lower() in _BINARY_SUFFIXES:
            problems.append(Problem(file, "binary", f"不得放入執行檔、安裝檔或函式庫（副檔名 {path.suffix}）"))
        # 連結指向的內容不屬於 repo
        if path.is_symlink():
            continue
        try:
            with path.open("rb") as stream:
                head = stream.read(length)
        except OSError:
            problems.append(Problem(file, "binary", "無法讀取"))
            continue
        for magic, kind in _BINARY_MAGIC:
            if head.startswith(magic):
                problems.append(Problem(file, "binary", f"不得放入執行檔、安裝檔或函式庫（開頭是 {kind}）"))
    return problems


def _cases(root: Path) -> list[Problem]:
    try:
        return windows_cases.check(root)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
        return [Problem(windows_cases.CASES, "cases", f"無法檢查：案例檔或 {PLATFORMS} 無法讀取")]


def check(root: Path) -> list[Problem]:
    """全部問題，依檔案、代號與原因排序且不重複。"""
    ps1 = windows_scripts.all_ps1_files(root)
    scripts, problems = _headers(root)
    cases = _cases(root)
    problems = problems + cases + _encoding(root, ps1) + _common(root) + _remote_desktop(root)
    problems += _items(root, scripts, cases)
    problems += _forbidden(root, ps1) + _platforms(root) + _binary(root)
    return sorted(set(problems))
