"""lib/system.sh：執行環境、帶入的值、套件、寫檔與服務。"""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = '. "$PROVISION_RUN_DIR/lib/common.sh"\n. "$PROVISION_RUN_DIR/lib/system.sh"\n'


@posix_only
class SystemLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.log = self.directory / "commands.log"
        self.log.touch()

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{body}", "test", *args],
            env=clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "LC_ALL": "C.UTF-8", "LOG": str(self.log)} | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def tree(self, *, init: str = "", environ: str = "HOME=/", flags: str = "fpu", marker: str = "") -> str:
        root = Path(tempfile.mkdtemp(dir=self.directory))
        (root / "proc/1").mkdir(parents=True)
        (root / "proc/1/environ").write_bytes(environ.replace(" ", "\0").encode())
        (root / "proc/cpuinfo").write_text(f"processor : 0\nflags : {flags}\n", encoding="utf-8")
        for path in filter(None, (init, marker)):
            (root / path).parent.mkdir(parents=True, exist_ok=True)
            (root / path).mkdir() if path.endswith("system") else (root / path).touch()
        return str(root)

    def test_environment(self) -> None:
        systemd, openrc, vm = "run/systemd/system", "run/openrc/softlevel", "fpu hypervisor sse"
        for expected, options in (
            ("none", {"environ": "container=podman", "flags": vm}),
            ("none", {"flags": vm}),
            ("system-container", {"init": systemd, "environ": "TERM=linux container=lxc", "flags": vm}),
            ("system-container", {"init": openrc, "environ": "container=lxc"}),
            ("system-container", {"init": systemd, "marker": "run/.containerenv"}),
            ("system-container", {"init": systemd, "marker": ".dockerenv"}),
            ("vm", {"init": systemd, "flags": vm}),
            ("vm", {"init": openrc, "flags": vm, "environ": "notcontainer=1"}),
            ("physical", {"init": systemd}),
            ("physical", {"init": openrc, "flags": "nohypervisor"}),
        ):
            with self.subTest(expected=expected, **options):
                result = self.bash('provision_environment "$1"', self.tree(**options))
                self.assertEqual(result.stdout, f"{expected}\n", result.stderr)

    def test_unreadable_environ_is_not_a_container(self) -> None:
        root = self.tree(init="run/systemd/system", flags="hypervisor")
        (Path(root) / "proc/1/environ").unlink()
        self.assertEqual(self.bash('provision_environment "$1"', root).stdout, "vm\n")

    def test_arguments_are_refused_without_printing_them(self) -> None:
        self.assertEqual(self.bash("provision_no_args").returncode, 0)
        result = self.bash('provision_no_args "$@"; echo reached', "secret-value")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertNotIn("secret-value", result.stderr)

    def value(self, name: str, **env: str) -> subprocess.CompletedProcess:
        return self.bash('value=$(provision_value "$1"); printf "%s" "$value"', name, **env)

    def test_default_values(self) -> None:
        for name, expected in {
            "PROVISION_TIMEZONE": "Asia/Taipei",
            "PROVISION_NTP_SERVER": "tock.stdtime.gov.tw",
            "PROVISION_APT_MIRROR": "http://tw.archive.ubuntu.com/ubuntu/",
            "PROVISION_DNS": "168.95.1.1 8.8.8.8",
            "PROVISION_WAIT_TIMEOUT": "600",
        }.items():
            for env in ({}, {name: ""}):
                with self.subTest(name=name, env=env):
                    self.assertEqual(self.value(name, **env).stdout, expected)

    def test_accepted_values(self) -> None:
        for name, given, expected in (
            ("PROVISION_TIMEZONE", "UTC", "UTC"),
            ("PROVISION_TIMEZONE", "America/Argentina/Buenos_Aires", "America/Argentina/Buenos_Aires"),
            ("PROVISION_NTP_SERVER", "time.example.com", "time.example.com"),
            ("PROVISION_NTP_SERVER", "2001:db8::1", "2001:db8::1"),
            ("PROVISION_APT_MIRROR", "https://mirror.example.com:8080/ubuntu", "https://mirror.example.com:8080/ubuntu"),
            ("PROVISION_DNS", " 1.1.1.1   2001:db8::1 ", "1.1.1.1 2001:db8::1"),
            ("PROVISION_DNS", "dhcp", "dhcp"),
            ("PROVISION_WAIT_TIMEOUT", "5", "5"),
        ):
            with self.subTest(name=name, given=given):
                result = self.value(name, **{name: given})
                self.assertEqual((result.returncode, result.stdout), (0, expected), result.stderr)

    def test_refused_values(self) -> None:
        for name, values in {
            "PROVISION_TIMEZONE": ["/etc/passwd", "../../etc/passwd", "Asia/../UTC", "Asia", "zone.tab", "No/Where", "A B"],
            "PROVISION_NTP_SERVER": ["a b", "-x", "host\nserver evil", "a;b"],
            "PROVISION_APT_MIRROR": ["ftp://x/", "mirror.example.com", "http://a b/", "http://x/\ndeb", "http://"],
            "PROVISION_DNS": ["1.1.1", "256.1.1.1", "dhcp 1.1.1.1", "dns.example.com", "1.1.1.1\n2.2.2.2", " "],
            "PROVISION_WAIT_TIMEOUT": ["0", "-1", "1.5", "abc", "08"],
            "PROVISION_OTHER": ["x"],
        }.items():
            for given in values:
                with self.subTest(name=name, given=given):
                    result = self.value(name, **{name: given})
                    self.assertEqual((result.returncode, result.stdout), (1, ""))
                    self.assertIn(name, result.stderr)

    def test_write_file(self) -> None:
        body = """
        write() { provision_write_file "$1/sub/file" "$2" <<<"$3"; echo "$PROVISION_CHANGED $(stat -c %a "$1/sub/file")"; }
        write "$1" 0644 one; write "$1" 0644 one; write "$1" 0600 one; write "$1" 0600 two
        ln -sf /dev/null "$1/sub/file"; write "$1" 0600 two
        ls -A "$1/sub"; cat "$1/sub/file"
        """
        result = self.bash(body, str(self.directory))
        self.assertEqual(result.stdout, "1 644\n0 644\n1 600\n1 600\n1 600\nfile\ntwo\n", result.stderr)

    # 以函式取代會改動系統的命令；_provision_is_installed 依 installed 檔判斷
    STUBS = """
    provision_environment() { echo "$ENVIRONMENT"; }
    _provision_is_installed() { grep -qx "$1" "$LOG.installed"; }
    _provision_host_keys() { ls "$LOG.keys"; }
    rm() { command rm -f "$LOG.keys/$2"; }
    sleep() { :; }
    provision_apt_get() {
      echo "$*" >>"$LOG"
      case " $* " in
      *" update "*) [[ ! -e "$LOG.fail-update" ]] || { command rm "$LOG.fail-update"; return 1; } ;;
      *) touch "$LOG.keys/new"; [[ ! -e "$LOG.fail-install" ]] || return 1; echo b >>"$LOG.installed" ;;
      esac
    }
    """

    def install(self, *packages: str, environment: str = "none", **env: str) -> subprocess.CompletedProcess:
        (self.directory / "commands.log.keys").mkdir(exist_ok=True)
        (self.directory / "commands.log.keys/old").touch()
        (self.directory / "commands.log.installed").write_text("a\n", encoding="utf-8")
        body = f'{self.STUBS}\nprovision_install "$@"\necho reached'
        return self.bash(body, *packages, ENVIRONMENT=environment, **env)

    def keys(self) -> list[str]:
        return sorted(os.listdir(self.directory / "commands.log.keys"))

    def test_install_only_missing_and_remove_new_host_keys(self) -> None:
        (self.directory / "commands.log.fail-update").touch()
        result = self.install("a", "b")
        self.assertEqual((result.returncode, result.stdout), (0, "reached\n"), result.stderr)
        lines = self.log.read_text(encoding="utf-8").splitlines()
        self.assertEqual([line.split()[-1] for line in lines], ["update", "update", "b"])
        self.assertNotIn(" a ", f" {lines[-1]} ")
        self.assertEqual(self.keys(), ["old"])

    def test_install_nothing(self) -> None:
        self.assertEqual(self.install("a").stdout, "reached\n")
        self.assertEqual(self.log.read_text(encoding="utf-8"), "")

    def test_install_keeps_host_keys_with_service_manager(self) -> None:
        self.assertEqual(self.install("b", environment="vm").returncode, 0)
        self.assertEqual(self.keys(), ["new", "old"])

    def test_failed_install_stops_and_removes_new_host_keys(self) -> None:
        (self.directory / "commands.log.fail-install").touch()
        result = self.install("b")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("安裝套件失敗：b", result.stderr)
        self.assertEqual(self.keys(), ["old"])

    def test_service_is_skipped_without_service_manager(self) -> None:
        result = self.bash('provision_environment() { echo none; }\nprovision_service demo')
        self.assertEqual((result.returncode, result.stdout), (0, "略過：沒有服務管理程式，不啟動 demo\n"))

    def test_refuse_in_cloud_init(self) -> None:
        for group, code in {
            "/system.slice/cloud-final.service": 1,
            "/system.slice/cloud-init-main.service": 1,
            "/system.slice/provision-baseline.service": 0,
            "/user.slice/user-1000.slice/session-1.scope": 0,
        }.items():
            with self.subTest(group):
                root = Path(tempfile.mkdtemp(dir=self.directory))
                (root / "proc/self").mkdir(parents=True)
                (root / "proc/self/cgroup").write_text(f"0::{group}\n", encoding="utf-8")
                result = self.bash('provision_refuse_in_cloud_init "$1"', str(root))
                self.assertEqual(result.returncode, code)
                self.assertEqual("systemd-run" in result.stderr, code == 1)
