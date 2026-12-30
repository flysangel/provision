"""lib/dev-tools.sh：固定版本的表，以及下載、比對、取代與還原。"""

import hashlib
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "dev-tools"))
TOOLS = ["go-task", "gemini-cli", "go"]
LINK = "../lib/gemini-cli/gemini.js"
# 下載、npm 與失敗的時機都用替身；LOG 記錄下載與 npm 的改動
STUB = """
_provision_dev_tools=$TABLE
_provision_dev_tool_prefix=$PREFIX
curl() {
  local previous= argument
  echo curl >>"$LOG"
  for argument; do
    [[ $previous != -o ]] || cp "$DOWNLOAD" "$argument"
    previous=$argument
  done
  return "$CURL_CODE"
}
npm() {
  case $* in
  "root -g") echo "$NPM_ROOT" ;;
  "uninstall -g --prefix "*" @google/gemini-cli")
    echo uninstall >>"$LOG"
    echo "removed 1 package"
    [[ -z $NPM_FAIL ]] || return 1
    rm -rf "$4/lib/node_modules/@google/gemini-cli"
    [[ $(readlink "$4/bin/gemini") != *node_modules* ]] || rm "$4/bin/gemini"
    ;;
  *) return 1 ;;
  esac
}
command() {
  [[ -z $NO_NPM || $* != "-v npm" ]] || return 1
  builtin command "$@"
}
# 放入新的內容時失敗或收到訊號
mv() {
  if [[ -n $MV_FAIL && ${*: -2:1} == */new ]]; then
    [[ $MV_FAIL != signal ]] || kill -TERM "$BASHPID"
    return 1
  fi
  builtin command mv "$@"
}
ln() {
  [[ -z $LN_FAIL ]] || return 1
  builtin command ln "$@"
}
builtin command -v unzip >/dev/null || unzip() { "$PYTHON" -I -m zipfile -e "$2" "$4"; }
"""
# 像 node_26、nodejs~26、MAJOR=26 的寫法；26.04 是 Ubuntu 的版本
MAJOR_USE = r"""(?i)(?:node(?:js)?|setup|major)\w*["'}}]*(?:[~_v]|\s*[<>=~]=?\s*)["']?v?{}(?!\.04|\d)"""


def table() -> list[list[str]]:
    text = (LINUX / "lib/dev-tools.sh").read_text(encoding="utf-8")
    # 驗證腳本與前置腳本也以這個寫法讀取
    return [line.split("|") for line in re.findall(r"^[a-z-]+\|[^|\n]*\|[^|\n]*\|[^|\n]*$", text, re.MULTILINE)]


def distro_scripts() -> list[Path]:
    return [file for distro in ("alpine", "ubuntu") for file in sorted((LINUX / distro).glob("*.sh"))]


class DevToolsTableTest(unittest.TestCase):
    def test_one_line_per_tool(self) -> None:
        self.assertEqual([row[0] for row in table()], TOOLS)

    def test_fields(self) -> None:
        for name, version, digest, url in table():
            with self.subTest(name):
                self.assertRegex(version, r"^[0-9]+\.[0-9]+\.[0-9]+$")
                self.assertRegex(digest, r"^[0-9a-f]{64}$")
                self.assertTrue(url.startswith("https://"))
                self.assertIn(f"go{version}" if name == "go" else f"v{version}", url)

    def test_distro_scripts_do_not_define_versions(self) -> None:
        fixed = [value for _, version, digest, url in table() for value in (version, digest, url)]
        for file in distro_scripts():
            text = file.read_text(encoding="utf-8")
            with self.subTest(file=f"{file.parent.name}/{file.name}"):
                self.assertEqual([v for v in fixed if re.search(rf"(?<![0-9.]){re.escape(v)}(?![0-9])", text)], [])

    def test_major_pattern(self) -> None:
        pattern = MAJOR_USE.format("26")
        for text in ("node_26.x", "nodejs~26", "nodejs=26.1", "setup_26.x", "NODEJS_MAJOR=26", '[[ "$major" == 26 ]]'):
            with self.subTest(text):
                self.assertRegex(text, pattern)
        for text in ("26.04", "nodejs 26.04", "major=26.04", "node_260", "PROVISION_NODEJS_MAJOR", "sleep 26"):
            with self.subTest(text):
                self.assertNotRegex(text, pattern)

    def test_distro_scripts_do_not_define_node_major(self) -> None:
        text = (LINUX / "lib/nodejs.sh").read_text(encoding="utf-8")
        major = re.search(r"^PROVISION_NODEJS_MAJOR=([0-9]+)$", text, re.MULTILINE)[1]
        for file in distro_scripts():
            with self.subTest(file=f"{file.parent.name}/{file.name}"):
                self.assertNotRegex(file.read_text(encoding="utf-8"), MAJOR_USE.format(major))


@posix_only
class DevToolsInstallTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.prefix = self.directory / "local"
        self.home = self.directory / "home"
        self.tmp = self.directory / "tmp"
        for directory in (self.prefix, self.home, self.tmp):
            directory.mkdir()
        self.log = self.directory / "log"
        self.npm_root = self.prefix / "lib/node_modules"
        self.gemini = self.prefix / "bin/gemini"

    @staticmethod
    def program(version: str) -> bytes:
        # 像 gemini 一樣，查版本時寫入家目錄
        return f"#!/bin/sh\nmkdir -p \"$HOME/.tool\"\necho 'tool version go{version} linux/amd64'\n".encode()

    def download(self, tool: str, version: str = "2.0.0") -> bytes:
        """與上游相同排列的壓縮檔。"""
        program, buffer = self.program(version), io.BytesIO()
        if tool == "gemini-cli":
            with zipfile.ZipFile(buffer, "w") as archive:
                archive.writestr("gemini.js", program)
                archive.writestr("chunk/new.js", b"new\n")
            return buffer.getvalue()
        members = {
            "go-task": {"README.md": b"other\n", "task": program},
            "go": {"go/VERSION": b"new\n", "go/bin/go": program},
        }[tool]
        with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
            for name, data in members.items():
                info = tarfile.TarInfo(name)
                info.size, info.mode = len(data), 0o755
                archive.addfile(info, io.BytesIO(data))
        return buffer.getvalue()

    def write(self, file: Path, content: bytes) -> None:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)
        file.chmod(0o755)

    def existing(self, tool: str, content: bytes) -> None:
        """既有的安裝；目錄內另有一個新版沒有的檔案。"""
        if tool == "go-task":
            self.write(self.prefix / "bin/task", content)
        elif tool == "go":
            self.write(self.prefix / "go/bin/go", content)
            self.write(self.prefix / "go/old", b"old\n")
        else:
            self.write(self.prefix / "lib/gemini-cli/gemini.js", content)
            self.write(self.prefix / "lib/gemini-cli/old", b"old\n")
            self.gemini.parent.mkdir(exist_ok=True)
            self.gemini.symlink_to(LINK)

    def npm_package(self, version: str) -> None:
        package = self.npm_root / "@google/gemini-cli"
        self.write(package / "gemini.js", self.program(version))
        self.write(package / "package.json", f'{{\n  "name": "x",\n  "version": "{version}"\n}}\n'.encode())
        self.gemini.parent.mkdir(exist_ok=True)
        if not self.gemini.is_symlink():
            self.gemini.symlink_to("../lib/node_modules/@google/gemini-cli/gemini.js")

    def tree(self) -> dict[str, object]:
        """安裝目錄下的全部檔案與連結，含暫存檔與備份；空目錄不列入。"""
        found: dict[str, object] = {}
        for path in sorted(self.prefix.rglob("*")):
            name = path.relative_to(self.prefix).as_posix()
            if path.is_symlink():
                found[name] = os.readlink(path)
            elif path.is_file():
                found[name] = path.read_bytes()
            elif path.name.startswith(".provision"):
                found[name] = "暫存目錄"
        return found

    def installed(self, tool: str) -> dict[str, object]:
        program = self.program("2.0.0")
        return {
            "go-task": {"bin/task": program},
            "go": {"go/VERSION": b"new\n", "go/bin/go": program},
            "gemini-cli": {
                "bin/gemini": LINK,
                "lib/gemini-cli/chunk/new.js": b"new\n",
                "lib/gemini-cli/gemini.js": program,
            },
        }[tool]

    def run_lib(
        self, body: str, tool: str, download: bytes = b"", digest: str | None = None, **env: str
    ) -> subprocess.CompletedProcess:
        (self.directory / "download").write_bytes(download)
        self.log.write_text("")
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        variables = {
            "PROVISION_RUN_DIR": str(LINUX.resolve()),
            "LC_ALL": "C.UTF-8",
            "HOME": str(self.home),
            "TMPDIR": str(self.tmp),
            "PYTHON": sys.executable,
            "TABLE": f"\n{tool}|2.0.0|{digest or hashlib.sha256(download).hexdigest()}|https://example.invalid/{tool}\n",
            "PREFIX": str(self.prefix),
            "LOG": str(self.log),
            "DOWNLOAD": str(self.directory / "download"),
            "CURL_CODE": "0",
            "NPM_ROOT": str(self.npm_root),
            "NPM_FAIL": "",
            "NO_NPM": "",
            "MV_FAIL": "",
            "LN_FAIL": "",
        }
        result = subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", tool],
            env=clean | variables | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )
        # 不論成敗都不留下暫存檔，也不寫入呼叫者的家目錄
        self.assertEqual([*self.tmp.iterdir(), *self.home.iterdir()], [])
        return result

    def install(self, tool: str, download: bytes | None = None, **options: str) -> subprocess.CompletedProcess:
        body = 'provision_dev_tool_install "$1"\necho "$PROVISION_CHANGED"'
        return self.run_lib(body, tool, self.download(tool) if download is None else download, **options)

    def reset(self) -> None:
        subprocess.run(["rm", "-rf", str(self.prefix)], check=True)
        self.prefix.mkdir()

    def test_new(self) -> None:
        for tool in TOOLS:
            with self.subTest(tool):
                self.reset()
                result = self.install(tool)
                self.assertEqual(result.stdout, f"成功：已安裝 {tool} 2.0.0\n1\n", result.stderr)
                self.assertEqual(self.tree(), self.installed(tool))

    def test_other_users_can_execute(self) -> None:
        self.install("gemini-cli")
        for path in (self.prefix / "lib/gemini-cli", self.prefix / "lib/gemini-cli/gemini.js"):
            self.assertEqual(path.stat().st_mode & 0o777, 0o755)

    def test_same_version_is_skipped_without_download(self) -> None:
        for tool in TOOLS:
            with self.subTest(tool):
                self.reset()
                self.existing(tool, self.program("2.0.0"))
                before = self.tree()
                result = self.install(tool)
                self.assertEqual(result.stdout, f"略過：{tool} 已是 2.0.0\n0\n", result.stderr)
                self.assertEqual(self.log.read_text(), "")
                self.assertEqual(self.tree(), before)

    def test_other_versions_are_replaced(self) -> None:
        for tool in TOOLS:
            for old, shown in (
                (self.program("1.9.0"), "1.9.0"),
                (self.program("2.1.0"), "2.1.0"),
                (b"#!/bin/sh\necho unknown\n", "無法判斷"),
                (b"#!/bin/sh\necho 2.0.0\nexit 1\n", "無法判斷"),
            ):
                with self.subTest(tool=tool, old=shown):
                    self.reset()
                    self.existing(tool, old)
                    result = self.install(tool)
                    self.assertEqual(result.stdout, f"成功：{tool} 已由 {shown} 換成 2.0.0\n1\n", result.stderr)
                    self.assertEqual(self.tree(), self.installed(tool))

    def test_refused_downloads_keep_the_original(self) -> None:
        for tool in TOOLS:
            for label, options, message in (
                ("校驗碼不符", {"digest": "0" * 64}, f"錯誤：{tool} 2.0.0 的校驗碼不符：預期 {'0' * 64}，實際 "),
                ("下載失敗", {"CURL_CODE": "22"}, f"下載 {tool} 2.0.0 失敗"),
                ("別的版本", {"download": self.download(tool, "3.0.0")}, "版本是 3.0.0"),
                ("不是壓縮檔", {"download": b"text\n"}, f"無法解開 {tool}"),
            ):
                for old in (True, False):
                    with self.subTest(label, tool=tool, old=old):
                        self.reset()
                        if old:
                            self.existing(tool, self.program("1.9.0"))
                        before = self.tree()
                        result = self.install(tool, **options)
                        self.assertEqual((result.returncode, result.stdout), (1, ""))
                        self.assertIn(message, result.stderr)
                        self.assertEqual(self.tree(), before)

    def test_failed_placement_restores_the_original(self) -> None:
        cases = [(tool, {"MV_FAIL": how}) for tool in TOOLS for how in ("error", "signal")]
        cases.append(("gemini-cli", {"LN_FAIL": "1"}))
        for tool, options in cases:
            for old in (True, False):
                with self.subTest(tool=tool, options=options, old=old):
                    self.reset()
                    if old:
                        self.existing(tool, self.program("1.9.0"))
                    before = self.tree()
                    result = self.install(tool, **options)
                    self.assertEqual((result.returncode, result.stdout), (1, ""))
                    self.assertEqual(self.tree(), before)

    def test_interrupted_move_uses_the_complete_copy(self) -> None:
        """mv 改為複製再刪除時中斷：還沒刪除就保留原本的，已開始刪除就用備份。"""
        target, backup = self.prefix / "go", self.prefix / "backup"
        complete = {"bin/go": b"program", "old": b"old"}
        for label, left, copied in (("複製中", complete, {"old": b"o"}), ("刪除中", {"old": b"old"}, complete)):
            with self.subTest(label):
                self.reset()
                for root, files in ((target, left), (backup, copied)):
                    for name, content in files.items():
                        self.write(root / name, content)
                # 完整的目錄有 4 個項目：本身、bin、bin/go、old
                body = '_provision_dev_tool_restore "$PREFIX/go" "$PREFIX/backup" 4 ""'
                result = self.run_lib(body, "go")
                self.assertEqual(result.returncode, 0, result.stderr)
                found = {f.relative_to(target).as_posix(): f.read_bytes() for f in target.rglob("*") if f.is_file()}
                self.assertEqual(found, complete)

    def test_npm_package_is_replaced(self) -> None:
        for version in ("1.9.0", "2.0.0"):
            with self.subTest(version):
                self.reset()
                self.npm_package(version)
                result = self.install("gemini-cli")
                self.assertEqual(
                    result.stdout, f"成功：gemini-cli 已由 {version} 換成 2.0.0\n1\n", result.stderr
                )
                self.assertEqual(self.log.read_text(), "curl\nuninstall\n")
                self.assertEqual(self.tree(), self.installed("gemini-cli"))

    def test_npm_packages_of_both_prefixes_are_replaced(self) -> None:
        # 換過 npm 的來源後，目前的 npm 使用別的目錄，兩份都要移除
        other = self.directory / "other"
        self.npm_package("1.9.0")
        self.write(other / "lib/node_modules/@google/gemini-cli/package.json", b'{"version": "1.8.0"}\n')
        (other / "bin").mkdir()
        (other / "bin/gemini").symlink_to("../lib/node_modules/@google/gemini-cli/gemini.js")
        result = self.install("gemini-cli", NPM_ROOT=str(other / "lib/node_modules"))
        self.assertEqual(result.stdout, "成功：gemini-cli 已由 1.8.0 換成 2.0.0\n1\n", result.stderr)
        self.assertEqual(self.log.read_text(), "curl\nuninstall\nuninstall\n")
        self.assertEqual(self.tree(), self.installed("gemini-cli"))
        self.assertEqual([path for path in other.rglob("*") if not path.is_dir()], [])

    def test_npm_package_is_kept_when_download_is_refused(self) -> None:
        self.npm_package("1.9.0")
        before = self.tree()
        result = self.install("gemini-cli", digest="0" * 64)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.log.read_text(), "curl\n")
        self.assertEqual(self.tree(), before)

    def test_npm_uninstall_failure_changes_nothing(self) -> None:
        self.npm_package("1.9.0")
        before = self.tree()
        result = self.install("gemini-cli", NPM_FAIL="1")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("以 npm 移除舊的 gemini-cli 失敗", result.stderr)
        self.assertEqual(self.tree(), before)

    def test_failure_after_npm_uninstall_is_reported(self) -> None:
        self.npm_package("1.9.0")
        result = self.install("gemini-cli", MV_FAIL="error")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("以 npm 全域安裝的 gemini-cli 已移除，但沒有放入新的", result.stderr)
        self.assertEqual(self.tree(), {})

    def test_extra_npm_package_is_removed(self) -> None:
        self.existing("gemini-cli", self.program("2.0.0"))
        before = self.tree()
        self.npm_package("1.9.0")
        result = self.install("gemini-cli")
        self.assertRegex(result.stdout, r"^成功：已移除以 npm 全域安裝的 gemini-cli，.*\n1\n$", result.stderr)
        self.assertEqual(self.log.read_text(), "uninstall\n")
        self.assertEqual(self.tree(), before)

    def test_link_is_repaired_without_download(self) -> None:
        for label, link in (("沒有", None), ("錯誤", "/nonexistent"), ("檔案", self.program("1.0.0"))):
            with self.subTest(label):
                self.reset()
                self.existing("gemini-cli", self.program("2.0.0"))
                before = self.tree()
                self.gemini.unlink()
                if isinstance(link, str):
                    self.gemini.symlink_to(link)
                elif link:
                    self.write(self.gemini, link)
                result = self.install("gemini-cli")
                expected = f"成功：gemini-cli 已是 2.0.0，已修復連結 {self.gemini}\n1\n"
                self.assertEqual(result.stdout, expected, result.stderr)
                self.assertEqual(self.log.read_text(), "")
                self.assertEqual(self.tree(), before)

    def test_without_npm(self) -> None:
        result = self.install("gemini-cli", NO_NPM="1")
        self.assertEqual(result.stdout, "成功：已安裝 gemini-cli 2.0.0\n1\n", result.stderr)

    def test_version(self) -> None:
        for tool in TOOLS:
            with self.subTest(tool):
                self.reset()
                body = 'provision_dev_tool_version "$1"'
                self.assertEqual(self.run_lib(body, tool).stdout, "")
                self.existing(tool, self.program("1.9.0"))
                self.assertEqual(self.run_lib(body, tool).stdout, "1.9.0\n")
                self.existing_broken(tool)
                self.assertEqual(self.run_lib(body, tool).stdout, "無法判斷\n")

    def existing_broken(self, tool: str) -> None:
        self.reset()
        self.existing(tool, b"#!/bin/sh\nexit 1\n")

    def test_caller_cannot_choose_the_version(self) -> None:
        names = ("PROVISION_GO_VERSION", "GO_VERSION", "tool_version", "mode", "package", "placing")
        result = self.install("go", **dict.fromkeys(names, "9.9.9"))
        self.assertEqual(result.stdout, "成功：已安裝 go 2.0.0\n1\n", result.stderr)


@posix_only
class GoProfileTest(unittest.TestCase):
    """go.sh 寫入 /etc/profile.d 的內容：直接取出 heredoc，以 dash 與 Bash 重複載入。"""

    # 載入前後各列出一次變數與函式，中間以分隔行區隔
    SCRIPT = 'set -eu\nset\necho ----\n. "$1"\n. "$1"\necho ----\nset\necho ----\nprintf \'%s\\n\' "$PATH"\n'
    GO = "/usr/local/go/bin"

    def setUp(self) -> None:
        text = (LINUX / "ubuntu/go.sh").read_text(encoding="utf-8")
        body = re.search(r"<<'EOF'\n(.*?)^EOF$", text, re.MULTILINE | re.DOTALL)[1]
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.profile = Path(temporary.name) / "provision-go.sh"
        self.profile.write_text(body, encoding="utf-8")

    @staticmethod
    def names(listing: str) -> set[str]:
        # PIPESTATUS 與 _ 由 shell 自己更動
        return set(re.findall(r"^([A-Za-z_]\w*)(?==| \(\))", listing, re.MULTILINE)) - {"_", "PIPESTATUS"}

    def load(self, shell: str, path: str, home: str | None) -> str:
        env = {"PATH": path} if home is None else {"PATH": path, "HOME": home}
        result = subprocess.run(
            [shell, "-c", self.SCRIPT, "test", str(self.profile)],
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        before, _, after, found = re.split(r"^----\n", result.stdout, flags=re.MULTILINE)
        self.assertEqual(self.names(after) - self.names(before), set())
        return found.removesuffix("\n")

    def test_path(self) -> None:
        go, home = self.GO, "/home/a user"
        user = f"{home}/go/bin"
        cases = (
            ("/usr/bin:/bin", home, f"{go}:/usr/bin:/bin:{user}"),
            ("", home, f"{go}:{user}"),
            (f"/usr/bin:{go}", home, f"/usr/bin:{go}:{user}"),
            (f"{go}:/usr/bin", home, f"{go}:/usr/bin:{user}"),
            (f"{user}:/usr/bin", home, f"{go}:{user}:/usr/bin"),
            (f"{go}:/usr/bin:{user}", home, f"{go}:/usr/bin:{user}"),
            (f"{go}-old:/usr/local/go", home, f"{go}:{go}-old:/usr/local/go:{user}"),
            ("/usr/bin", None, f"{go}:/usr/bin"),
            ("/usr/bin", "", f"{go}:/usr/bin"),
        )
        for name in ("dash", "bash"):
            with self.subTest(name):
                shell = shutil.which(name)
                if shell is None:
                    self.skipTest(f"沒有 {name}")
                for path, user_home, expected in cases:
                    with self.subTest(shell=name, path=path, home=user_home):
                        self.assertEqual(self.load(shell, path, user_home), expected)


if __name__ == "__main__":
    unittest.main()
