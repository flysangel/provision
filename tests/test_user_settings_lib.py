"""lib/user-settings.sh：對象使用者、放入、略過、重設、未完成標記與執行中的軟體。"""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "user-settings"))
# 家目錄與 /proc 改在 ROOT 之下；runuser 只記錄身分，以目前的使用者執行
STUB = """
for name in homes processes; do
  eval "$(declare -f "_provision_user_$name" | sed "1s/_provision_user_$name/real_$name/")"
done
_provision_user_homes() { real_homes "$ROOT"; }
_provision_user_processes() { real_processes "$ROOT"; }
getent() { [[ "$*" == passwd ]] && cat "$ROOT/passwd"; }
runuser() {
  [[ $1 == -u && $3 == -- ]] || return 99
  echo "$2" >>"$ROOT/runuser"
  shift 3
  "$@"
}
write() { provision_user_write "$1" "$2/.config/app/settings" <<<default; }
"""
PASSWD = """\
root:x:0:0::/root:/bin/bash
system:x:999:999::/home/system:/bin/bash
alice:x:1000:1000::/home/alice:/bin/bash
elsewhere:x:1001:1001::/srv/elsewhere:/bin/bash
missing:x:1002:1002::/home/missing:/bin/bash
bob:x:59999:59999:Bob,,,:/home/bob:/usr/sbin/nologin
nobody:x:65534:65534::/home/nobody:/usr/sbin/nologin
"""
MARKER = ".config/provision/app-incomplete"
SETTINGS = ".config/app/settings"


@posix_only
class UserSettingsLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        (self.root / "passwd").write_text(PASSWD, encoding="utf-8")
        for name in ("root", "home/system", "home/alice", "srv/elsewhere", "home/bob", "home/nobody"):
            (self.root / name).mkdir(parents=True)
        self.alice, self.bob = self.root / "home/alice", self.root / "home/bob"

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", *args],
            env=clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "LC_ALL": "C.UTF-8", "ROOT": str(self.root)} | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def settings(self, marker: str = "", **env: str) -> subprocess.CompletedProcess:
        """放入 App 這一組；最後一行輸出是 PROVISION_CHANGED。"""
        body = 'provision_user_settings App write "$1" .config/app .app\necho "$PROVISION_CHANGED"\n'
        return self.bash(body, marker, **env)

    @staticmethod
    def put(home: Path, name: str, content: str = "mine\n") -> Path:
        file = home / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content, encoding="utf-8")
        return file

    def users_run_as(self) -> set[str]:
        log = self.root / "runuser"
        return set(log.read_text(encoding="utf-8").split()) if log.exists() else set()

    def assert_default(self, home: Path) -> None:
        self.assertEqual((home / SETTINGS).read_text(encoding="utf-8"), "default\n")

    # 帶入值與對象

    def test_reset_value(self) -> None:
        body = "provision_user_settings_check; echo reached"
        self.assertEqual(self.bash(body).stdout, "reached\n")
        for value, code in (("", 0), ("yes", 0), ("no", 1), ("YES", 1), ("1", 1), ("yes ", 1)):
            with self.subTest(value=value):
                result = self.bash(body, PROVISION_RESET_SETTINGS=value)
                self.assertEqual((result.returncode, result.stdout), (code, "" if code else "reached\n"))
                self.assertEqual("PROVISION_RESET_SETTINGS" in result.stderr, bool(code))

    def test_target_users(self) -> None:
        result = self.bash("_provision_user_homes")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [f"alice:1000:{self.alice}", f"bob:59999:{self.bob}"])

    def test_no_target_users(self) -> None:
        (self.root / "passwd").write_text("root:x:0:0::/root:/bin/bash\n", encoding="utf-8")
        result = self.settings(PROVISION_RESET_SETTINGS="yes")
        self.assertEqual((result.returncode, result.stdout), (0, "0\n"), result.stderr)

    def test_unreadable_user_list_stops(self) -> None:
        (self.root / "passwd").unlink()
        result = self.settings()
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("錯誤：", result.stderr)

    # 放入與略過

    def test_new_users_get_the_settings_once(self) -> None:
        result = self.settings()
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        self.assertEqual(self.users_run_as(), {"alice", "bob"})
        for home in (self.alice, self.bob):
            self.assert_default(home)
        for home in ("root", "home/system", "srv/elsewhere", "home/nobody"):
            self.assertEqual(list((self.root / home).iterdir()), [])

        again = self.settings()
        self.assertEqual((again.returncode, again.stdout.splitlines()[-1]), (0, "0"), again.stderr)
        self.assertEqual(again.stdout.count("略過："), 2)

    def test_existing_settings_are_kept(self) -> None:
        # 第二個判斷路徑存在也算已有設定
        for name in (SETTINGS, ".app/data"):
            with self.subTest(name):
                file = self.put(self.alice, name)
                result = self.settings(MARKER)
                self.assertEqual(result.returncode, 0, result.stderr)
                skipped = [line for line in result.stdout.splitlines() if line.startswith("略過：")]
                self.assertEqual([("App" in line, "alice" in line) for line in skipped][:1], [(True, True)])
                self.assertEqual(file.read_text(encoding="utf-8"), "mine\n")
                self.assertNotIn("alice", self.users_run_as())
                self.assertEqual([path for path in self.alice.rglob("*") if path.is_file()], [file])
                self.assert_default(self.bob)
                file.unlink()
                file.parent.rmdir()

    def test_dangling_link_is_an_existing_setting(self) -> None:
        (self.alice / ".app").symlink_to(self.root / "nowhere")
        result = self.settings()
        self.assertEqual(result.stdout.count("略過："), 1, result.stderr)
        self.assertFalse((self.alice / SETTINGS).exists())

    # 重設

    def test_reset(self) -> None:
        for name in (SETTINGS, ".config/app/bookmarks", ".app/data"):
            self.put(self.alice, name)
        other = self.put(self.alice, ".config/other")
        result = self.settings(PROVISION_RESET_SETTINGS="yes")
        self.assertEqual(result.returncode, 0, result.stderr)
        # bob 沒有會被刪除的內容，所以沒有警告
        warning, changed = result.stdout.splitlines()
        self.assertTrue(warning.startswith("警告："))
        for text in ("alice", "App", f"{self.alice}/.config/app", f"{self.alice}/.app"):
            self.assertIn(text, warning)
        self.assertEqual(changed, "1")
        left = {path for path in self.alice.rglob("*") if path.is_file()}
        self.assertEqual(left, {self.alice / SETTINGS, other})
        self.assert_default(self.alice)
        self.assert_default(self.bob)

    def test_warning_precedes_the_removal(self) -> None:
        file = self.put(self.alice, SETTINGS)
        body = """
        _provision_user_remove() { [[ -e $2/settings ]] && echo "remove $1"; exit 7; }
        provision_user_settings App write '' .config/app
        """
        result = self.bash(body, PROVISION_RESET_SETTINGS="yes")
        self.assertEqual(result.returncode, 7, result.stderr)
        self.assertEqual([line[:3] for line in result.stdout.splitlines()], ["警告：", "rem"])
        self.assertTrue(file.exists())

    def test_reset_does_not_follow_links(self) -> None:
        outside = self.put(self.root / "outside", "data")
        (self.alice / ".app").symlink_to(outside.parent)
        result = self.settings(PROVISION_RESET_SETTINGS="yes")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.alice / ".app").is_symlink())
        self.assertTrue(outside.exists())

    def test_unsafe_paths_are_refused(self) -> None:
        file = self.put(self.alice, SETTINGS)
        for paths in ((), ("",), ("/etc",), (".",), ("..",), (".config/../..",), (".config/app", "")):
            with self.subTest(paths=paths):
                body = "provision_user_settings App write '' \"$@\""
                result = self.bash(body, *paths, PROVISION_RESET_SETTINGS="yes")
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn("錯誤：", result.stderr)
                self.assertTrue(file.exists())

    # 未完成標記

    def test_marker_exists_only_while_writing(self) -> None:
        body = """
        write() { [[ -e $2/$MARKER ]] && echo "marked $1"; }
        provision_user_settings App write "$MARKER" .config/app
        """
        result = self.bash(body, MARKER=MARKER)
        self.assertEqual((result.returncode, result.stdout), (0, "marked alice\nmarked bob\n"), result.stderr)
        for home in (self.alice, self.bob):
            self.assertFalse((home / MARKER).exists())

    def test_incomplete_settings_continue(self) -> None:
        partial = self.put(self.alice, ".app/partial")
        self.put(self.alice, MARKER)
        result = self.settings(MARKER)
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        self.assert_default(self.alice)
        self.assertTrue(partial.exists())
        self.assertFalse((self.alice / MARKER).exists())

    def test_failed_writer_keeps_the_marker(self) -> None:
        call = 'provision_user_settings App write "$1" .config/app'
        # 在 || 左邊時 set -e 失效，仍要停止
        for name, body in (("plain", call), ("condition", f"{call} || true")):
            with self.subTest(name):
                failing = f'write() {{ mkdir -p "$2/.config/app"; return 3; }}\n{body}\necho reached\n'
                result = self.bash(failing, MARKER)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("reached", result.stdout)
                self.assertTrue((self.alice / MARKER).exists())
                self.assertFalse((self.bob / MARKER).exists())
        # 重跑時繼續完成
        result = self.settings(MARKER)
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        self.assert_default(self.alice)

    def test_changed_is_not_taken_from_the_writer(self) -> None:
        body = """
        write() { PROVISION_CHANGED=0; }
        provision_user_settings App write '' .config/app
        echo "$PROVISION_CHANGED"
        """
        self.assertEqual(self.bash(body).stdout, "1\n")

    # 執行中的軟體

    def process(self, pid: int, name: str, uid: int, state: str = "S (sleeping)") -> None:
        content = f"Name:\t{name}\nUmask:\t0022\nState:\t{state}\nPid:\t{pid}\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\n"
        self.put(self.root / "proc" / str(pid), "status", content)

    def test_running_software_stops_the_reset(self) -> None:
        body = 'provision_user_settings_check_running "$@"; echo reached'
        self.process(1, "init", 0)
        self.process(20, "chrome", 1001)  # 不是對象
        self.process(21, "chrome", 1000, "Z (zombie)")
        self.process(22, "chrome-helper", 1000)
        (self.root / "proc/23").mkdir()  # 讀取前已結束
        result = self.bash(body, "chrome", "code", PROVISION_RESET_SETTINGS="yes")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "reached\n", ""))

        self.process(30, "chrome", 59999)
        self.process(31, "a-very-long-pro", 1000)
        result = self.bash(body, "chrome", "a-very-long-program", PROVISION_RESET_SETTINGS="yes")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        for text in ("錯誤：", "bob 的 chrome", "alice 的 a-very-long-program"):
            self.assertIn(text, result.stderr)
        self.assertNotIn("alice 的 chrome", result.stderr)

        # 沒有指定重設時不更動既有設定，所以不必停止
        result = self.bash(body, "chrome")
        self.assertEqual((result.returncode, result.stdout), (0, "reached\n"), result.stderr)

    # 寫入檔案

    WRITE = 'provision_user_write alice "$1" <<<"$2"\necho "$PROVISION_CHANGED"\n'

    def test_write(self) -> None:
        file = self.alice / "a b/c/file"
        for content, changed in (("one", "1"), ("one", "0"), ("two", "1")):
            with self.subTest(content=content, changed=changed):
                result = self.bash(self.WRITE, str(file), content)
                self.assertEqual((result.returncode, result.stdout), (0, f"{changed}\n"), result.stderr)
                self.assertEqual(file.read_text(encoding="utf-8"), f"{content}\n")
                self.assertEqual(list(file.parent.iterdir()), [file])
        self.assertEqual(self.users_run_as(), {"alice"})

    def test_write_replaces_a_link(self) -> None:
        target = self.put(self.root / "outside", "target")
        link = self.alice / "link"
        link.symlink_to(target)
        result = self.bash(self.WRITE, str(link), "mine")
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        self.assertFalse(link.is_symlink())
        self.assertEqual(target.read_text(encoding="utf-8"), "mine\n")

    def test_write_failure_stops(self) -> None:
        self.put(self.alice, "file")
        (self.alice / "directory").mkdir()
        for path in (f"{self.alice}/file/below", f"{self.alice}/directory", "relative"):
            with self.subTest(path):
                body = 'provision_user_write alice "$1" <<<x || true\necho reached\n'
                result = self.bash(body, path)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn("錯誤：", result.stderr)
        self.assertEqual(list((self.alice / "directory").iterdir()), [])
        self.assertEqual({path.name for path in self.alice.iterdir()}, {"file", "directory"})


if __name__ == "__main__":
    unittest.main()
