"""lib/desktop.sh：帶入值、密碼的傳遞、套件清單、金鑰的清除、使用者與提醒。"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "account", "desktop"))
# 會讀取或改動系統的命令都用替身；LOG 記錄改動
STUB = """
provision_refuse_in_cloud_init() { :; }
getent() {
  case "$*" in
  "passwd daemon") echo "daemon:x:1:1::/:/usr/sbin/nologin" ;;
  "passwd nobody") echo "nobody:x:65534:65534::/:/usr/sbin/nologin" ;;
  "passwd old") echo "old:x:1500:1500::/home/old:/bin/bash" ;;
  "passwd bigred") echo "bigred:x:1001:1001::/home/bigred:/bin/bash" ;;
  "passwd "*) grep -q "^useradd .* $2$" "$LOG" && echo "$2:x:1002:1002::/home/$2:/bin/bash" ;;
  *) return 2 ;;
  esac
}
"""


@posix_only
class DesktopLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.log = self.directory / "log"
        self.log.touch()

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.lower().startswith("provision_")}
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", *args],
            env=clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "LC_ALL": "C.UTF-8", "LOG": str(self.log)} | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def logged(self) -> str:
        return self.log.read_text(encoding="utf-8")

    # 帶入值

    def test_refused_values(self) -> None:
        user, password, bigred = "PROVISION_RDP_USER", "PROVISION_RDP_PASSWORD", "PROVISION_BIGRED_PASSWORD"
        names = ("root", "daemon", "nobody", "Alice", "1abc", "-x", "a b", "a:b", "a\nb", "a" * 33)
        cases = [{user: name} for name in names] + [
            {password: ""},
            {password: "secret\nvalue"},
            {password: "", user: "alice"},
            {bigred: ""},
            {password: "secret-one", bigred: "secret-two"},
            {"PROVISION_TIMEZONE": "../UTC"},
            {"PROVISION_NTP_SERVER": "a b"},
            {"PROVISION_APT_MIRROR": "ftp://x/"},
            {"PROVISION_WAIT_TIMEOUT": "0"},
        ]
        for env in cases:
            with self.subTest(env=env):
                result = self.bash("provision_desktop_check; echo reached", **env)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn("錯誤：", result.stderr)
                self.assertIn(next(iter(env)), result.stderr)
                self.assertNotIn("secret", result.stderr)

    def test_accepted_values(self) -> None:
        body = """
        provision_desktop_check
        echo "$provision_rdp_user|$provision_rdp_password_given|$provision_rdp_password"
        echo "$provision_password_given|$provision_password"
        """
        user, password, bigred = "PROVISION_RDP_USER", "PROVISION_RDP_PASSWORD", "PROVISION_BIGRED_PASSWORD"
        for env, expected in (
            ({}, "bigred|false|\nfalse|\n"),
            ({user: ""}, "bigred|false|\nfalse|\n"),
            ({user: "a" * 32}, f"{'a' * 32}|false|\nfalse|\n"),
            ({user: "old"}, "old|false|\nfalse|\n"),
            ({password: "one"}, "bigred|true|one\ntrue|one\n"),
            ({bigred: "one"}, "bigred|false|\ntrue|one\n"),
            ({password: "one", bigred: "one"}, "bigred|true|one\ntrue|one\n"),
            ({user: "alice", password: "one"}, "alice|true|one\nfalse|\n"),
            ({user: "alice", password: "one", bigred: "two"}, "alice|true|one\ntrue|two\n"),
        ):
            with self.subTest(env=env):
                result = self.bash(body, **env)
                self.assertEqual((result.returncode, result.stdout), (0, expected), result.stderr)

    # 一鍵基準與網路

    BASELINE = """
    provision_run() { echo "$*"; env >"$LOG.baseline"; return "${BASELINE_CODE:-0}"; }
    curl() { echo curl >>"$LOG"; env >"$LOG.curl"; [[ $(wc -l <"$LOG") -gt ${FAILURES:-0} ]]; }
    sleep() { SECONDS=$((SECONDS + $1)); }
    provision_desktop_check
    env >"$LOG.check"
    provision_desktop_baseline provision_run ubuntu/baseline.sh
    echo reached
    """

    def test_passwords_only_reach_the_baseline(self) -> None:
        result = self.bash(
            self.BASELINE,
            PROVISION_RDP_USER="alice",
            PROVISION_RDP_PASSWORD="secret-rdp",
            PROVISION_BIGRED_PASSWORD="secret-bigred",
            # 呼叫端環境內同名的變數不能讓密碼被匯出
            provision_rdp_password="x",
            provision_password="x",
        )
        self.assertEqual((result.returncode, result.stdout), (0, "ubuntu/baseline.sh\nreached\n"), result.stderr)
        for name in ("check", "curl"):
            self.assertNotIn("secret", Path(f"{self.log}.{name}").read_text(encoding="utf-8"), name)
        baseline = Path(f"{self.log}.baseline").read_text(encoding="utf-8")
        self.assertIn("PROVISION_BIGRED_PASSWORD=secret-bigred\n", baseline)
        self.assertNotIn("secret-rdp", baseline)

    def test_rdp_password_is_used_for_bigred(self) -> None:
        self.assertEqual(self.bash(self.BASELINE, PROVISION_RDP_PASSWORD="one").returncode, 0)
        baseline = Path(f"{self.log}.baseline").read_text(encoding="utf-8")
        self.assertIn("PROVISION_BIGRED_PASSWORD=one\n", baseline)
        self.assertNotIn("PROVISION_RDP_PASSWORD", baseline)

    def test_failed_baseline_stops(self) -> None:
        result = self.bash(self.BASELINE, BASELINE_CODE="3")
        self.assertEqual((result.returncode, result.stdout), (3, "ubuntu/baseline.sh\n"))
        self.assertEqual(self.logged(), "")

    def test_wait_for_network(self) -> None:
        result = self.bash(self.BASELINE, FAILURES="3")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.logged(), "curl\n" * 4)
        self.assertEqual(result.stdout.count("等待網路恢復"), 1)

    def test_network_timeout(self) -> None:
        result = self.bash(self.BASELINE, FAILURES="99", PROVISION_WAIT_TIMEOUT="20")
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("reached", result.stdout)
        self.assertIn("超過 20 秒", result.stderr)

    # 套件與金鑰

    def test_packages_match_data_model(self) -> None:
        text = (REPO / "specs/005-ubuntu-desktop/data-model.md").read_text(encoding="utf-8")
        section = re.search(r"^## 桌面套件\n(.*?)^## ", text, re.MULTILINE | re.DOTALL)[1]
        rows = dict(re.findall(r"^\| (共同|輸入法|LXQt|XFCE) \| (.*) \|$", section, re.MULTILINE))
        self.assertEqual(len(rows), 4)
        # 「24.04 與 26.04 另加」之後的套件只有這兩個版本安裝；Firefox 由 xfce.sh 安裝
        methods, newer = rows["輸入法"].split("另加")
        xfce, firefox = rows["XFCE"].split("Mozilla")
        self.assertIn("`firefox`", firefox)

        def names(value: str) -> list[str]:
            return re.findall(r"`([^`]+)`", value)

        for desktop, own in (("lxqt", rows["LXQt"]), ("xfce", xfce)):
            for version in ("22.04", "24.04", "26.04"):
                with self.subTest(desktop=desktop, version=version):
                    expected = names(rows["共同"]) + names(methods) + names(own)
                    expected += [] if version == "22.04" else names(newer)
                    result = self.bash('_provision_desktop_package_list "$@"', desktop, version)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(sorted(result.stdout.split()), sorted(expected))

    def test_unknown_desktop(self) -> None:
        self.assertEqual(self.bash("_provision_desktop_package_list gnome 24.04").returncode, 1)

    PACKAGES = """
    mkdir -p "$LOG.d"
    _provision_desktop_key_files=("$LOG.d/tls.key" "$LOG.d/tls.pem" "$LOG.d/rsakeys.ini")
    [[ -z $EXISTING ]] || echo old >"$LOG.d/$EXISTING"
    provision_environment() { echo "$ENVIRONMENT"; }
    _provision_is_installed() { return "$MISSING"; }
    provision_install() {
      echo new | tee "$LOG.d/tls.key" "$LOG.d/tls.pem" >/dev/null
      [[ -s $LOG.d/rsakeys.ini ]] || echo new >"$LOG.d/rsakeys.ini"
      ln -s tls.pem "$LOG.d/abcd.0"
      case $RESULT in
      fail) return 1 ;;
      signal) kill -TERM "$BASHPID" ;;
      esac
    }
    _provision_desktop_package_list() { echo demo; }
    eval "$(declare -f provision_desktop_packages | sed 's|/etc/os-release|"$LOG.release"|')"
    echo 'VERSION_ID="24.04"' >"$LOG.release"
    provision_desktop_packages lxqt
    echo "reached $PROVISION_CHANGED"
    """

    def packages(
        self, environment: str, result: str = "", existing: str = "", missing: str = "1"
    ) -> tuple[int, str, list[str]]:
        keys = Path(f"{self.log}.d")
        shutil.rmtree(keys, ignore_errors=True)
        done = self.bash(self.PACKAGES, ENVIRONMENT=environment, RESULT=result, EXISTING=existing, MISSING=missing)
        return done.returncode, done.stdout, sorted(os.listdir(keys))

    def test_new_keys_are_removed_without_service_manager(self) -> None:
        for how, code, output in (("", 0, "reached 1\n"), ("fail", 1, ""), ("signal", 143, "")):
            with self.subTest(how):
                self.assertEqual(self.packages("none", how), (code, output, []))

    def test_existing_keys_are_kept(self) -> None:
        self.assertEqual(self.packages("none", existing="rsakeys.ini"), (0, "reached 1\n", ["rsakeys.ini"]))
        self.assertEqual(Path(f"{self.log}.d/rsakeys.ini").read_text(), "old\n")

    def test_keys_are_kept_with_service_manager(self) -> None:
        expected = ["abcd.0", "rsakeys.ini", "tls.key", "tls.pem"]
        self.assertEqual(self.packages("vm", missing="0"), (0, "reached 0\n", expected))

    # 使用者

    USER = """
    provision_write_file() { cat >/dev/null; echo "write $1" >>"$LOG"; PROVISION_CHANGED=0; }
    provision_sudoers() { echo "sudoers $1 $(cat)" >>"$LOG"; PROVISION_CHANGED=0; }
    useradd() { echo "useradd $*" >>"$LOG"; }
    userdel() { echo "userdel $*" >>"$LOG"; }
    usermod() { echo "usermod $*" >>"$LOG"; }
    id() { if grep -q ^usermod "$LOG" || [[ -n ${SUDO:-} ]]; then echo users sudo; else echo users; fi; }
    chpasswd() { echo "chpasswd $(cat)" >>"$LOG"; [[ -z ${CHPASSWD_FAIL:-} ]]; }
    _provision_desktop_password_matches() { grep -qF "chpasswd $provision_rdp_user:$(cat)" "$LOG"; }
    provision_desktop_check
    provision_desktop_user
    echo "$PROVISION_CHANGED"
    """

    def user(self, **env: str) -> tuple[int, str, list[str]]:
        self.log.write_text("", encoding="utf-8")
        result = self.bash(self.USER, **env)
        lines = [line for line in self.logged().splitlines() if not line.startswith(("write", "sudoers"))]
        return result.returncode, result.stdout, lines

    def test_user(self) -> None:
        new = "useradd -m -s /bin/bash alice"
        for env, changed, expected in (
            ({}, "1", [new, "chpasswd alice:bigred", "usermod -aG sudo alice"]),
            ({"PROVISION_RDP_PASSWORD": "a:b"}, "1", [new, "chpasswd alice:a:b", "usermod -aG sudo alice"]),
            ({"PROVISION_RDP_USER": "old", "SUDO": "1"}, "0", []),
            ({"PROVISION_RDP_USER": "old"}, "1", ["usermod -aG sudo old"]),
            ({"PROVISION_RDP_USER": "old", "SUDO": "1", "PROVISION_RDP_PASSWORD": "x"}, "1", ["chpasswd old:x"]),
            ({"PROVISION_RDP_USER": "bigred", "SUDO": "1", "PROVISION_RDP_PASSWORD": "x"}, "0", []),
        ):
            with self.subTest(env=env):
                self.assertEqual(self.user(**({"PROVISION_RDP_USER": "alice"} | env)), (0, f"{changed}\n", expected))

    def test_new_user_is_removed_when_the_password_fails(self) -> None:
        code, output, lines = self.user(PROVISION_RDP_USER="alice", CHPASSWD_FAIL="1")
        self.assertEqual((code, output, lines[-1]), (1, "", "userdel --remove alice"))
        code, output, lines = self.user(PROVISION_RDP_USER="old", PROVISION_RDP_PASSWORD="x", CHPASSWD_FAIL="1")
        self.assertEqual((code, output, lines), (1, "", ["chpasswd old:x"]))

    def test_sudoers_rule_refuses_arguments(self) -> None:
        self.user(PROVISION_RDP_USER="old", SUDO="1")
        rule = 'old ALL=(root) NOPASSWD: /usr/local/sbin/provision-rdp-password-check ""'
        self.assertIn(f"sudoers 90-provision-rdp-password-check {rule}\n", self.logged())

    # 提醒

    def test_password_program(self) -> None:
        if not shutil.which("perl"):
            self.skipTest("沒有 perl")
        body = """
        provision_rdp_user=old
        [[ $1 != hash ]] || HASH=$(perl -e 'print crypt($ARGV[0], q($6$abcdefgh$))' "$2")
        getent() { [[ "$*" == "shadow old" ]] && echo "old:$HASH:1::::::"; }
        export HASH
        export -f getent
        status=0
        _provision_desktop_password_compare </dev/null || status=$?
        matches=0
        _provision_desktop_password_matches <<<other || matches=$?
        echo "$status $matches"
        """
        for args, env, expected in (
            (("hash", "bigred"), {}, "0 10\n"),
            (("hash", "other"), {}, "10 0\n"),
            (("raw",), {"HASH": "!"}, "10 10\n"),
            (("raw",), {"HASH": ""}, "1 1\n"),
        ):
            with self.subTest(args=args, env=env):
                result = self.bash(body, *args, **env)
                self.assertEqual(result.stdout, expected, result.stderr)

    def test_reminder(self) -> None:
        body = """
        provision_password_is_default() { [[ $BIGRED == default ]]; }
        _provision_desktop_password_compare() { return "$STATUS"; }
        provision_desktop_check
        trap provision_desktop_reminder EXIT
        exit 7
        """
        for user, bigred, status, expected in (
            ("bigred", "default", "0", ["bigred"]),
            ("bigred", "changed", "0", []),
            ("old", "default", "0", ["bigred", "old"]),
            ("old", "changed", "0", ["old"]),
            ("old", "changed", "1", ["old"]),
            ("old", "changed", "10", []),
            ("alice", "changed", "0", []),
        ):
            with self.subTest(user=user, bigred=bigred, status=status):
                result = self.bash(body, PROVISION_RDP_USER=user, BIGRED=bigred, STATUS=status)
                self.assertEqual(result.returncode, 7, result.stderr)
                self.assertEqual(re.findall(r"^提醒：(\S+) ", result.stdout, re.MULTILINE), expected)

    # 寫入的檔案

    def written(self) -> Path:
        """把系統設定與提醒的檔案寫到暫存目錄，檔名是原本的檔名。"""
        files = self.directory / "files"
        files.mkdir()
        body = """
        output=$1
        provision_write_file() { cat >"$output/${1##*/}"; PROVISION_CHANGED=1; }
        provision_sudoers() { cat >/dev/null; PROVISION_CHANGED=0; }
        provision_rdp_user=old
        provision_desktop_system
        [[ $PROVISION_CHANGED == 1 ]]
        _provision_desktop_install_reminder
        """
        result = self.bash(body, str(files))
        self.assertEqual(result.returncode, 0, result.stderr)
        return files

    def test_written_programs(self) -> None:
        files = self.written()
        programs = {"provision-password-dialog", "provision-desktop-keys", "provision-rdp-password-check"}
        sourced = {"21provision-desktop", "provision-rdp-password.sh"}
        entries = {"provision-fcitx5.desktop", "provision-password.desktop"}
        self.assertEqual({file.name for file in files.iterdir()}, programs | sourced | entries)
        for name in programs | sourced:
            with self.subTest(name):
                shell = "bash" if name in programs else "sh"
                result = subprocess.run([shell, "-n", str(files / name)], capture_output=True, text=True)
                self.assertEqual((result.returncode, result.stderr), (0, ""))
        for name in programs:
            self.assertTrue((files / name).read_text(encoding="utf-8").startswith("#!/usr/bin/env bash\n"))
        # 提醒以這一行判斷登入的人
        self.assertIn("\nuser=old\n", (files / "provision-rdp-password-check").read_text(encoding="utf-8"))

    def test_session_environment(self) -> None:
        file = self.written() / "21provision-desktop"
        for session, expected in (("1", "zh_TW.UTF-8 fcitx"), ("", "C ")):
            with self.subTest(session=session):
                result = subprocess.run(
                    ["sh", "-c", '. "$1"; echo "$LANG ${GTK_IM_MODULE:-}"', "test", str(file)],
                    env={"PATH": os.environ["PATH"], "LANG": "C", "XRDP_SESSION": session},
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.stdout, f"{expected}\n", result.stderr)

    def test_keys_program(self) -> None:
        etc, binaries = self.directory / "etc", self.directory / "bin"
        key, certificate = etc / "ssl/private/ssl-cert-snakeoil.key", etc / "ssl/certs/ssl-cert-snakeoil.pem"
        rsa = etc / "xrdp/rsakeys.ini"
        binaries.mkdir()
        for name, body in {
            "id": "echo 0",
            "chown": ":",
            "make-ssl-cert": f'echo new >"{key}"; echo new >"{certificate}"',
            "xrdp-keygen": '[ -z "$KEYGEN_FAIL" ] || exit 1; echo new >"$2"',
        }.items():
            (binaries / name).write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
            (binaries / name).chmod(0o755)
        text = (self.written() / "provision-desktop-keys").read_text(encoding="utf-8")
        text = re.sub(r"^PATH=.*\n", "", text, flags=re.MULTILINE).replace("=/etc/", f"={etc}/")
        program = self.directory / "program"
        program.write_text(text, encoding="utf-8")

        def run(existing: dict[Path, str], *args: str, fail: str = "") -> tuple[int, list[str]]:
            shutil.rmtree(etc, ignore_errors=True)
            for file in (key, certificate, rsa):
                file.parent.mkdir(parents=True, exist_ok=True)
            for file, content in existing.items():
                file.write_text(content, encoding="utf-8")
            path = f"{binaries}{os.pathsep}{os.environ['PATH']}"
            env = {"PATH": path, "LC_ALL": "C.UTF-8", "KEYGEN_FAIL": fail}
            result = subprocess.run(["bash", str(program), *args], env=env, capture_output=True, timeout=30)
            # 失敗時也不留下暫存目錄
            self.assertEqual([file.name for file in rsa.parent.iterdir() if file != rsa], [])
            return result.returncode, [f.read_text().strip() if f.exists() else "" for f in (key, certificate, rsa)]

        self.assertEqual(run({}), (0, ["new", "new", "new"]))
        self.assertEqual(rsa.stat().st_mode & 0o777, 0o600)
        self.assertEqual(run({key: "old", certificate: "old", rsa: "old"}), (0, ["old", "old", "old"]))
        self.assertEqual(run({key: "old", certificate: "old"}), (0, ["old", "old", "new"]))
        self.assertEqual(run({key: "old"}), (1, ["old", "", ""]))
        self.assertEqual(run({}, fail="1"), (1, ["new", "new", ""]))
        self.assertEqual(run({}, "argument"), (1, ["", "", ""]))

    # 選擇桌面與服務

    def test_start_without_service_manager(self) -> None:
        body = """
        provision_environment() { echo none; }
        _provision_desktop_select() { echo "select $1"; }
        id() { echo "xrdp ssl-cert"; }
        provision_desktop_start startlxqt
        echo "$PROVISION_CHANGED"
        """
        result = self.bash(body)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertEqual((lines[0], lines[-1]), ("select startlxqt", "0"))
        self.assertEqual([line[:3] for line in lines[1:-1]], ["略過："] * 3)
        self.assertIn("/usr/local/sbin/provision-desktop-keys", lines[1])

    def test_xrdp_can_read_the_tls_key(self) -> None:
        body = """
        id() { cat "$LOG.groups"; }
        usermod() { echo "usermod $*" >>"$LOG"; echo "xrdp ssl-cert" >"$LOG.groups"; }
        echo xrdp >"$LOG.groups"
        for number in 1 2; do
          _provision_desktop_changed=0
          _provision_desktop_allow_tls
          echo "$_provision_desktop_changed"
        done
        """
        result = self.bash(body)
        self.assertEqual((result.returncode, result.stdout), (0, "1\n0\n"), result.stderr)
        self.assertEqual(self.logged(), "usermod -aG ssl-cert xrdp\n")

    def test_running_xrdp_gets_the_new_group(self) -> None:
        status = self.directory / "status"
        for uid, groups, expected in (("105", "107", 0), ("105", "107 42", 1), ("105", "", 0), ("0", "", 1)):
            with self.subTest(uid=uid, groups=groups):
                status.write_text(f"Name:\txrdp\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\nGroups:\t{groups} \n", encoding="utf-8")
                result = self.bash('_provision_desktop_lacks_group "$1" 42', str(status))
                self.assertEqual(result.returncode, expected, result.stderr)

    def test_select(self) -> None:
        # 以一定存在的 /usr/bin/env 當作工作階段程式
        body = """
        update-alternatives() {
          case $1 in
          --query) cat "$LOG.state" ;;
          --set) echo "$*" >>"$LOG"; printf 'Status: manual\\nValue: %s\\n' "$3" >"$LOG.state" ;;
          esac
        }
        _provision_is_installed() { [[ $1 == lxqt-session && -n $OTHER ]]; }
        printf '%s' "$STATE" >"$LOG.state"
        _provision_desktop_select env
        echo "$_provision_desktop_changed"
        """
        note = "說明：主機已有 LXQt，遠端登入改用這次安裝的桌面\n"
        for state, other, expected in (
            ("Status: manual\nValue: /usr/bin/env\n", "1", "0\n"),
            ("Status: auto\nValue: /usr/bin/env\n", "", "1\n"),
            ("Status: auto\nValue: /usr/bin/env\n", "1", f"{note}1\n"),
            ("Status: manual\nValue: /usr/bin/startlxqt\n", "1", f"{note}1\n"),
        ):
            with self.subTest(state=state, other=other):
                result = self.bash(body, STATE=state, OTHER=other)
                self.assertEqual((result.returncode, result.stdout), (0, expected), result.stderr)


if __name__ == "__main__":
    unittest.main()
