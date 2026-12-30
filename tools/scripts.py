"""讀取 linux/ 的腳本宣告、串接關係、內容指紋與校驗碼（data-model.md）。"""

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
DISTROS = ("alpine", "ubuntu")
ENVIRONMENTS = ("container", "system-container", "vm")
VERIFY_SUFFIX = ".verify.sh"

_NAME = re.compile(r"[a-z0-9][a-z0-9-]*")
_HEADER = re.compile(r"# provision:([a-z-]+)(?: (.*))?")
_CALL = re.compile(r"\bprovision_run\b(.*)")
_LITERAL = re.compile(r"""\s+(["']?)([a-z0-9-]+/[a-z0-9-]+\.sh)\1(?=$|[\s;&|)])""")
# 只在命令的位置辨認 . 與 source；路徑可含引號與最多兩層的 $(...)
_SUBSTITUTION = r"\$\((?:[^()]|\([^()]*\))*\)"
_SOURCE = re.compile(
    r"(?:^|[;&|(){`!]|\b(?:then|do|else|elif|if|while|until|command|builtin)\b)\s*(?:\w+=\S*\s+)*(?:\.|source)\s+"
    rf"""((?:"(?:{_SUBSTITUTION}|[^"])*"|'[^']*'|{_SUBSTITUTION}|[^\s;&|()<>"'])+)"""
)
_LIBRARY = re.compile(r'"\$PROVISION_RUN_DIR/(lib/[a-z0-9][a-z0-9-]*\.sh)"')
_FETCH = re.compile(r'\bsh\s+"\$PROVISION_RUN_DIR/run\.sh"\s+--fetch\s([^;&|()<>#]*)')
# 位於 provision 目錄的路徑；不含 /etc、/lib 與 /usr/lib 這類系統目錄
_PROVISION_PATH = re.compile(r"PROVISION_RUN_DIR|BASH_SOURCE|^lib/|^[^/].*(?<!/usr)/lib/")
_SUPPORTED = re.compile(r'^SUPPORTED_PLATFORMS="([^"]*)"$', re.MULTILINE)


class Problem(NamedTuple):
    """離線檢查的一個問題；file 相對於 repo。"""

    file: str
    code: str
    reason: str

    def __str__(self) -> str:
        return f"{self.file}: {self.code}: {self.reason}"


class ScriptError(Exception):
    """腳本的宣告或串接有問題，無法繼續。"""

    def __init__(self, problems: list[Problem]):
        super().__init__("\n".join(map(str, problems)))
        self.problems = problems


@dataclass(frozen=True)
class Script:
    path: str  # 相對於 linux/，例如 ubuntu/demo-base.sh
    summary: str
    environments: tuple[str, ...]
    image_build: bool
    calls: tuple[str, ...]
    libraries: tuple[str, ...] = ()  # 相對於 linux/，例如 lib/system.sh；不含 lib/common.sh

    @property
    def distro(self) -> str:
        return self.path.split("/")[0]

    @property
    def verify_path(self) -> str:
        return verify_path(self.path)


def verify_path(path: str) -> str:
    return path.removesuffix(".sh") + VERIFY_SUFFIX


def script_paths(root: Path) -> list[str]:
    """全部腳本的路徑，不含驗證腳本。"""
    return sorted(
        f"{distro}/{file.name}"
        for distro in DISTROS
        for file in (root / "linux" / distro).glob("*.sh")
        if not file.name.endswith(VERIFY_SUFFIX)
    )


def _declaration(file: str, lines: list[str]) -> tuple[dict[str, str], list[Problem]]:
    """檔頭從第二行起，依序是 summary、environments 與可省略的 image-build。"""
    problems: list[Problem] = []

    def bad(reason: str, code: str = "declaration") -> None:
        problems.append(Problem(file, code, reason))

    if not lines or lines[0] != "#!/usr/bin/env bash":
        bad("第一行必須是 #!/usr/bin/env bash")
    values: dict[str, str] = {}
    order: list[str] = []
    for line in lines[1:]:
        match = _HEADER.fullmatch(line)
        if not match:
            break
        order.append(match[1])
        values[match[1]] = (match[2] or "").strip()
    if order not in (["summary", "environments"], ["summary", "environments", "image-build"]):
        bad("檔頭必須依序是 summary、environments 與可省略的 image-build")
    if not values.get("summary") or "\t" in values["summary"]:
        bad("summary 必須有內容且不含 tab")
    environments = values.get("environments", "").split()
    if not environments:
        bad("沒有宣告支援的實測環境（environments）")
    for name in environments:
        if name not in ENVIRONMENTS:
            bad(f"不認得的實測環境：{name}")
    if len(set(environments)) != len(environments):
        bad("environments 有重複的值")
    image_build = values.get("image-build", "no")
    if image_build not in ("yes", "no"):
        bad("image-build 必須是 yes 或 no")
    if image_build == "yes" and "container" not in environments:
        bad("供映像建置使用的腳本必須宣告 container", "image-build")
    return values, problems


def _calls(file: str, text: str) -> tuple[tuple[str, ...], list[Problem]]:
    calls: list[str] = []
    problems: list[Problem] = []
    for line in text.replace("\\\n", " ").splitlines():
        if line.lstrip().startswith("#"):
            continue
        # 同一行可能有多次呼叫，逐段處理
        for part in re.split(r"(?=\bprovision_run\b)", line):
            match = _CALL.match(part)
            if not match:
                continue
            literal = _LITERAL.match(match[1])
            if literal:
                calls.append(literal[2])
            else:
                problems.append(Problem(file, "call", "provision_run 的路徑必須是字面值 <發行版>/<名稱>.sh"))
    return tuple(dict.fromkeys(calls)), problems


def _code_lines(text: str) -> list[str]:
    """去掉整行註解，並接合以反斜線續行的內容。"""
    lines = [line for line in text.splitlines() if not line.lstrip().startswith("#")]
    return "\n".join(lines).replace("\\\n", " ").splitlines()


def _library_loads(line: str) -> list[str]:
    """這一行以 . 或 source 載入的 provision 函式檔，保留原本的寫法；系統檔案不算。"""
    return [word for word in _SOURCE.findall(line) if _PROVISION_PATH.search(re.sub("[\"']", "", word))]


def _libraries(root: Path, file: str, text: str) -> tuple[tuple[str, ...], list[Problem]]:
    """腳本載入的函式檔；lib/common.sh 由 strict-mode 檢查，這裡不列出。"""
    libraries: list[str] = []
    problems: list[Problem] = []
    fetched: set[str] = set()

    def bad(reason: str) -> None:
        problems.append(Problem(file, "library", reason))

    for line in _code_lines(text):
        for word in _library_loads(line):
            if word.replace('"', "").endswith("/lib/common.sh"):
                continue
            literal = _LIBRARY.fullmatch(word)
            if not literal:
                bad('函式檔必須以 . "$PROVISION_RUN_DIR/lib/<名稱>.sh" 載入，路徑是字面值')
                continue
            library = literal[1]
            libraries.append(library)
            if not (root / "linux" / library).is_file():
                bad(f"載入的函式檔不存在：{library}")
            if library not in fetched:
                bad(f"載入前沒有先以 run.sh --fetch 取得：{library}")
        # 載入之後才記下這一行取得的檔案，所以取得必須在更早的一行
        for arguments in _FETCH.findall(line):
            fetched |= {argument.strip("\"'") for argument in arguments.split()}
    return tuple(dict.fromkeys(libraries)), problems


def _nested_libraries(root: Path) -> list[Problem]:
    return [
        Problem(f"linux/lib/{file.name}", "library", "函式檔不能再載入其他函式檔")
        for file in sorted((root / "linux" / "lib").glob("*.sh"))
        if any(map(_library_loads, _code_lines(file.read_text(encoding="utf-8", errors="replace"))))
    ]


def _cycles(scripts: dict[str, Script]) -> list[Problem]:
    return [
        Problem(f"linux/{path}", "call", "串接關係有循環")
        for path, script in scripts.items()
        if any(path in closure(scripts, call) for call in script.calls if call in scripts)
    ]


def scan(root: Path) -> tuple[dict[str, Script], list[Problem]]:
    """讀取全部腳本；回傳可解析的內容與 declaration、image-build、call、library 的問題。"""
    scripts: dict[str, Script] = {}
    problems: list[Problem] = []
    for path in script_paths(root):
        file = f"linux/{path}"
        text = (root / file).read_text(encoding="utf-8", errors="replace")
        if not _NAME.fullmatch(Path(path).stem):
            problems.append(Problem(file, "declaration", "檔名必須符合 [a-z0-9][a-z0-9-]*"))
        values, found = _declaration(file, text.splitlines())
        calls, call_problems = _calls(file, text)
        libraries, library_problems = _libraries(root, file, text)
        problems += found + call_problems + library_problems
        scripts[path] = Script(
            path,
            values.get("summary", ""),
            tuple(values.get("environments", "").split()),
            values.get("image-build") == "yes",
            calls,
            libraries,
        )
    for path, script in scripts.items():
        for call in script.calls:
            if call.split("/")[0] != script.distro:
                problems.append(Problem(f"linux/{path}", "call", f"只能串接同一發行版的腳本：{call}"))
            elif call not in scripts:
                problems.append(Problem(f"linux/{path}", "call", f"串接的腳本不存在：{call}"))
    return scripts, problems + _cycles(scripts) + _nested_libraries(root)


def load(root: Path) -> dict[str, Script]:
    """讀取全部腳本；有問題就以 ScriptError 停止。"""
    scripts, problems = scan(root)
    if problems:
        raise ScriptError(problems)
    return scripts


def closure(scripts: dict[str, Script], path: str) -> set[str]:
    """path 自己，以及它直接與間接串接的腳本。"""
    found: set[str] = set()
    pending = [path]
    while pending:
        current = pending.pop()
        if current not in found and current in scripts:
            found.add(current)
            pending += scripts[current].calls
    return found


def _sha256(file: Path) -> str:
    return hashlib.sha256(file.read_bytes()).hexdigest()


def _case_files(root: Path, path: str) -> set[str]:
    """這支腳本自己的案例定義與前置腳本中存在的檔案，路徑相對於 repo。"""
    base = f"cases/linux/{path.removesuffix('.sh')}"
    return {file for file in (f"{base}.json", f"{base}.setup.sh") if (root / file).is_file()}


def fingerprint(root: Path, scripts: dict[str, Script], path: str) -> str:
    """內容指紋；scripts 是 load(root) 的結果。"""
    called = closure(scripts, path)
    files = called | {verify_path(path), "run.sh", "lib/common.sh"}
    files |= {library for name in called for library in scripts[name].libraries}
    paths = {f"linux/{file}" for file in files} | _case_files(root, path)
    lines = [f"{_sha256(root / file)}  {file}\n" for file in sorted(paths)]
    return hashlib.sha256("".join(lines).encode()).hexdigest()


def published_files(root: Path, distro: str | None = None) -> list[str]:
    """可取用的檔案，路徑相對於 linux/；指定 distro 時只列那一組。"""
    linux = root / "linux"
    files = {"run.sh"} | {f"lib/{f.name}" for f in (linux / "lib").glob("*.sh")}
    files |= {p for p in script_paths(root) if distro in (None, p.split("/")[0])}
    files |= {f"{d}/index.tsv" for d in DISTROS if distro in (None, d) and (linux / d / "index.tsv").is_file()}
    return sorted(files)


def manifest(root: Path) -> str:
    """Release 附件 SHA256SUMS 的內容。"""
    return "".join(f"{_sha256(root / 'linux' / f)}  linux/{f}\n" for f in published_files(root))


def set_manifest(root: Path, distro: str, version: str) -> str:
    """下載的整組內的 SHA256SUMS，路徑相對於該組的目錄；version 是 VERSION 檔的內容。"""
    files = "".join(f"{_sha256(root / 'linux' / f)}  {f}\n" for f in published_files(root, distro))
    return f"{files}{hashlib.sha256(version.encode()).hexdigest()}  VERSION\n"


def supported_platforms(root: Path) -> list[str]:
    """run.sh 內的支援清單；找不到時為空。"""
    match = _SUPPORTED.search((root / "linux" / "run.sh").read_text(encoding="utf-8"))
    return match[1].split() if match else []


def load_platforms(root: Path) -> dict[str, dict]:
    """tools/platforms.json 的 platforms：識別字對應到實測映像。"""
    return json.loads((root / "tools" / "platforms.json").read_text(encoding="utf-8"))["platforms"]
