"""lib/desktop-installer.sh：安裝的檔案，以及以替身的 zenity 與 sudo 執行勾選安裝器。"""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, ReleaseServer, os_release, posix_only, release_files, script, stub_path

LINUX = REPO / "linux"
VERSION_FILE = "/etc/provision/installer-version"
APPLICATIONS = "usr/local/share/applications"

# 寫入的路徑都加上 $ROOT；載入後才換成假的整組，否則 common.sh 會重新執行入口
INSTALL = """
set -euo pipefail
. "$PROVISION_RUN_DIR/lib/common.sh"
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/desktop-installer.sh"
eval "$(declare -f provision_write_file | sed '1s/provision_write_file/real_write_file/')"
provision_write_file() { real_write_file "$ROOT$1" "$2"; }
PROVISION_RUN_DIR=$1
provision_desktop_installer_install
echo "$PROVISION_CHANGED"
"""

# 每種視窗的參數記在 $OUT 的同名檔案，每行一個
ZENITY = """#!/bin/sh
case " $* " in
*" --checklist "*)
  printf '%s\\n' "$@" >"$OUT/checklist"
  printf '%s\\n' "$CHOICE"
  exit "${CHECKLIST_CODE:-0}"
  ;;
*" --list "*) printf '%s\\n' "$@" >"$OUT/result" ;;
*" --error "*) printf '%s\\n' "$@" >"$OUT/error" ;;
*" --progress "*)
  [ -z "${CLOSE_PROGRESS:-}" ] || exit 1
  cat >>"$OUT/progress"
  ;;
esac
# 關閉視窗時的結束碼不影響結果
exit 1
"""

# 與真正的 sudo 一樣不傳遞 PROVISION_ 變數；只留下假的系統資訊
SUDO = """#!/bin/sh
[ "$1" = -n ] || exit 99
shift
if [ -n "${NO_SUDO:-}" ]; then
  echo "sudo: a password is required" >&2
  exit 1
fi
if [ "$1" = sh ]; then
  echo "$3 $(umask)" >>"$OUT/sudo"
  [ -z "${TERMINATE:-}" ] || kill -TERM "$PPID"
fi
exec env -u PROVISION_RELEASE_URL -u PROVISION_RAW_URL "$@"
"""

SCRIPTS = {
    "alpha": script("provision_skip 有一部分已完成\nprovision_ok 已安裝 alpha", "安裝 <A> & B"),
    "broken": script("echo 錯誤：先前的 >&2\nprovision_ok 做了一半\nprovision_die '壞了 <x> & y'"),
    "silent": script("exit 7"),
    "same": script("provision_skip 第一行\nprovision_skip 已是 1.0"),
    "last": script("provision_ok 已安裝 last"),
    "demo-base": script("provision_ok 示範"),
}
SUMMARIES = {name: re.search("summary (.*)", text)[1] for name, text in SCRIPTS.items()}


def files() -> dict[str, str]:
    index = "path\tsummary\tenvironments\timage_build\n" + "".join(
        f"ubuntu/{name}.sh\t{summary}\tcontainer,system-container,vm\tno\n" for name, summary in SUMMARIES.items()
    )
    return release_files({f"ubuntu/{name}.sh": text for name, text in SCRIPTS.items()} | {"ubuntu/index.tsv": index})


@posix_only
class DesktopInstallerTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.root = self.directory / "root"
        self.home = self.directory / "home"
        self.tmp = self.directory / "tmp"
        self.out = self.directory / "out"
        for path in (self.root, self.home, self.tmp, self.out):
            path.mkdir()
        self.log = self.home / ".cache/provision-installer/last.log"
        self.path, _ = stub_path(self.directory / "stubs")
        for name, text in (("zenity", ZENITY), ("sudo", SUDO)):
            file = self.directory / "stubs/bin" / name
            file.write_text(text, encoding="utf-8")
            file.chmod(0o755)
        self.clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        self.clean["LC_ALL"] = "C.UTF-8"

    def install(self, version: str = "1.0.0", source: str = "指定") -> subprocess.CompletedProcess:
        run_dir = self.directory / "run"
        run_dir.mkdir(exist_ok=True)
        (run_dir / "VERSION").write_text(f"{version}\n{source}\n", encoding="utf-8")
        return subprocess.run(
            ["bash", "-c", INSTALL, "test", str(run_dir)],
            env=self.clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "ROOT": str(self.root)},
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def open(
        self, server: ReleaseServer | None, *args: str, source: str = "指定", choice: str = "", **env: str
    ) -> subprocess.CompletedProcess:
        """安裝後開啟安裝器；沒有伺服器時指向不通的位址。"""
        installed = self.install(source=source)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        text = (self.root / "usr/local/bin/provision-installer").read_text(encoding="utf-8")
        self.assertIn(f"={VERSION_FILE}\n", text)
        program = self.directory / "program"
        program.write_text(text.replace(f"={VERSION_FILE}\n", f"='{self.root}{VERSION_FILE}'\n"), encoding="utf-8")
        for file in self.out.iterdir():
            file.unlink()
        nowhere = {f"PROVISION_{name}_URL": "http://127.0.0.1:9" for name in ("RELEASE", "RAW")}
        result = subprocess.run(
            ["bash", str(program), *args],
            env=self.clean
            | (server.env if server else nowhere)
            | {
                "PATH": self.path,
                "HOME": str(self.home),
                "TMPDIR": str(self.tmp),
                "OUT": str(self.out),
                "CHOICE": choice,
                "PROVISION_OS_RELEASE": str(os_release(self.directory)),
            }
            | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
            umask=0o077,
        )
        self.assertEqual(list(self.tmp.iterdir()), [], "沒有刪除暫存目錄")
        return result

    def window(self, kind: str) -> list[str]:
        file = self.out / kind
        return file.read_text(encoding="utf-8").splitlines() if file.exists() else []

    def rows(self, kind: str) -> list[tuple[str, ...]]:
        """清單視窗的內容，三欄一列；選項都是 --名稱=值。"""
        cells = [line for line in self.window(kind) if not line.startswith("--")]
        return [tuple(cells[start : start + 3]) for start in range(0, len(cells), 3)]

    def executed(self) -> list[str]:
        return [line.split()[0] for line in self.window("sudo")]

    # 安裝的檔案

    def test_installed_files(self) -> None:
        spec = (REPO / "specs/005-ubuntu-desktop/spec.md").read_text(encoding="utf-8")
        section = re.search(r"^\*\*從選單隱藏的捷徑.*?\n\n(.*?)\n\n", spec, re.MULTILINE | re.DOTALL)[1]
        hidden = [name for row in section.splitlines() for name in re.findall(r"`([^`]+)`", row.split("|")[1])]
        self.assertEqual(len(hidden), 4)

        result = self.install()
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        modes = {
            file.relative_to(self.root).as_posix(): file.stat().st_mode & 0o777
            for file in self.root.rglob("*")
            if file.is_file()
        }
        entries = [f"{APPLICATIONS}/{name}.desktop" for name in (*hidden, "provision-installer")]
        self.assertEqual(
            modes, {"usr/local/bin/provision-installer": 0o755, VERSION_FILE[1:]: 0o644} | dict.fromkeys(entries, 0o644)
        )
        for name in hidden:
            lines = (self.root / APPLICATIONS / f"{name}.desktop").read_text(encoding="utf-8").splitlines()
            self.assertEqual(lines[0], "[Desktop Entry]")
            self.assertIn("Hidden=true", lines)
        entry = (self.root / APPLICATIONS / "provision-installer.desktop").read_text(encoding="utf-8").splitlines()
        self.assertIn("Name=Provision 安裝器", entry)
        self.assertIn("Exec=provision-installer", entry)
        self.assertNotIn("Hidden=true", entry)

        program = self.root / "usr/local/bin/provision-installer"
        self.assertTrue(program.read_text(encoding="utf-8").startswith("#!/usr/bin/env bash\n"))
        syntax = subprocess.run(["bash", "-n", str(program)], capture_output=True, text=True)
        self.assertEqual((syntax.returncode, syntax.stderr), (0, ""))

    def test_version_file_and_changes(self) -> None:
        file = self.root / VERSION_FILE[1:]
        for version, source, changed, content in (
            ("1.0.0", "指定", "1\n", "1.0.0\n"),
            ("1.0.0", "指定", "0\n", "1.0.0\n"),
            ("1.0.0", "自動選", "1\n", ""),
            ("2.0.0", "自動選", "0\n", ""),
        ):
            with self.subTest(version=version, source=source, changed=changed):
                result = self.install(version, source)
                self.assertEqual((result.returncode, result.stdout), (0, changed), result.stderr)
                self.assertEqual(file.read_text(encoding="utf-8"), content)
        # 只有中間的檔案不同時也算有改動
        (self.root / APPLICATIONS / "vim.desktop").unlink()
        self.assertEqual(self.install("2.0.0", "自動選").stdout, "1\n")

    def test_unknown_source_stops(self) -> None:
        result = self.install(source="其他")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("錯誤：", result.stderr)
        self.assertEqual(list(self.root.iterdir()), [])

    # 清單與版本

    def test_list_and_version(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            server.publish("2.0.0", files())
            for source, version in (("指定", "1.0.0"), ("自動選", "2.0.0")):
                with self.subTest(source):
                    # 環境內的版本不影響安裝器
                    result = self.open(server, source=source, CHECKLIST_CODE="1", PROVISION_VERSION="1.0.0")
                    self.assertEqual((result.returncode, self.window("error")), (0, []), result.stderr)
                    titles = [line for line in self.window("checklist") if line.startswith("--title=")]
                    self.assertEqual(titles, [f"--title=Provision 安裝器 - provision {version}（{source}）"])
                    rows = self.rows("checklist")
                    self.assertEqual([row[1] for row in rows], [name for name in SCRIPTS if name != "demo-base"])
                    self.assertEqual({row[0] for row in rows}, {"FALSE"})
                    # 標記語言的字元換成全形
                    self.assertEqual(rows[0][2], "安裝 ＜A＞ ＆ B")
                    self.assertEqual(self.executed(), [])

    def test_cancel_and_broken_window(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            for choice, code, expected in (("", "1", 0), ("alpha", "1", 0), ("", "0", 0), ("alpha", "255", 1)):
                with self.subTest(choice=choice, code=code):
                    result = self.open(server, choice=choice, CHECKLIST_CODE=code)
                    self.assertEqual(result.returncode, expected, result.stderr)
                    self.assertEqual(bool(self.window("error")), expected == 1)
                    self.assertEqual((self.executed(), self.window("result")), ([], []))

    # 執行

    def test_failure_does_not_stop_the_rest(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            for close in ("", "1"):
                with self.subTest(close_progress=close):
                    result = self.open(server, choice="alpha|broken|silent|same|last", CLOSE_PROGRESS=close)
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertEqual(
                        self.rows("result"),
                        [
                            ("alpha", "成功", ""),
                            ("broken", "失敗", "壞了 ＜x＞ ＆ y"),
                            ("silent", "失敗", "結束碼 7"),
                            ("same", "略過", "已是 1.0"),
                            ("last", "成功", ""),
                        ],
                    )
                    self.assertIn("provision 1.0.0（指定）", "\n".join(self.window("result")))
                    names = ("alpha", "broken", "silent", "same", "last")
                    # 腳本以 root 建立的檔案不能受使用者的 umask 影響
                    self.assertEqual(self.window("sudo"), [f"ubuntu/{name}.sh 0022" for name in names])
                    if not close:
                        self.assertIn("broken（2/5）", "\n".join(self.window("progress")))
                    log = self.log.read_text(encoding="utf-8")
                    for text in ("成功：已安裝 alpha", "錯誤：壞了 <x> & y", "成功：已安裝 last"):
                        self.assertEqual(log.count(text), 1, "紀錄只保留最近一次")
                    self.assertEqual(self.log.stat().st_mode & 0o777, 0o600)

    def test_success_and_skip_return_zero(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            result = self.open(server, choice="same|last")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.rows("result"), [("same", "略過", "已是 1.0"), ("last", "成功", "")])

    def test_termination_waits_for_the_running_script(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            result = self.open(server, choice="alpha|last", TERMINATE="1")
        self.assertEqual(result.returncode, 143, result.stderr)
        self.assertEqual(self.executed(), ["ubuntu/alpha.sh"])
        self.assertIn("成功：已安裝 alpha", self.log.read_text(encoding="utf-8"))

    # 無法開始

    def assert_refused(self, result: subprocess.CompletedProcess, reason: str) -> None:
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(reason, "\n".join(self.window("error")))
        self.assertIn(reason, result.stderr)
        self.assertEqual((self.window("checklist"), self.executed()), ([], []))

    def test_without_sudo(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            self.assert_refused(self.open(server, choice="alpha", NO_SUDO="1"), "sudo")
            self.assertEqual(server.requests, [])

    def test_offline(self) -> None:
        for source in ("指定", "自動選"):
            with self.subTest(source):
                self.assert_refused(self.open(None, source=source, choice="alpha"), "請確認網路連線")

    def test_wrong_checksum(self) -> None:
        with ReleaseServer() as server:
            server.publish("1.0.0", files())
            server.tamper("1.0.0", "ubuntu/last.sh", "echo changed\n")
            self.assert_refused(self.open(server, choice="alpha"), "無法取得腳本清單")
        self.assertIn("校驗碼不符：ubuntu/last.sh", self.log.read_text(encoding="utf-8"))

    def test_arguments_are_refused(self) -> None:
        result = self.open(None, "argument")
        self.assertEqual(result.returncode, 1)
        self.assertIn("錯誤：不接受參數", result.stderr)
        self.assertEqual(list(self.out.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
