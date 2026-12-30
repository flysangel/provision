"""lib/java.sh：讀取、固定與確認預設的 java。"""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "java"))
# 位置改到暫存目錄；update-alternatives 的狀態是一個檔案，每行「名稱 模式 值」
STUB = """
_provision_java_bin=$ROOT/usr/bin/java
_provision_java_alternative=$ROOT/etc/alternatives/java
_provision_java_jvm=$ROOT/usr/lib/jvm
_provision_java_is_alpine() { [[ $DISTRO == alpine ]]; }
update-alternatives() {
  case $1 in
  --get-selections) cat "$ROOT/selections" ;;
  --set)
    echo "$2" >>"$ROOT/set.log"
    [[ $SET_WORKS == 1 ]] || return 0
    awk -v name="$2" -v value="$3" '$1 == name { $2 = "manual"; $3 = value } { print }' \\
      "$ROOT/selections" >"$ROOT/selections.new"
    mv "$ROOT/selections.new" "$ROOT/selections"
    ;;
  *) return 2 ;;
  esac
}
"""


@posix_only
class JavaLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.jvm = self.root / "usr/lib/jvm"
        self.bin = self.root / "usr/bin/java"
        self.alternative = self.root / "etc/alternatives/java"
        for directory in (self.jvm, self.bin.parent, self.alternative.parent):
            directory.mkdir(parents=True)

    def bash(self, body: str, *args: str, distro: str = "ubuntu", **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        own = {
            "PROVISION_RUN_DIR": str(LINUX.resolve()),
            "LC_ALL": "C.UTF-8",
            "ROOT": str(self.root),
            "DISTRO": distro,
            "SET_WORKS": "1",
        }
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", *args],
            env=clean | own | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def program(self, file: Path, version: str = "1.8.0_492", code: int = 0) -> Path:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(
            '#!/bin/sh\n[ -z "$JAVA_TOOL_OPTIONS" ] || echo "Picked up: $JAVA_TOOL_OPTIONS" >&2\n'
            f"echo 'openjdk version \"{version}\" 2026-10-20' >&2\nexit {code}\n",
            encoding="utf-8",
        )
        file.chmod(0o755)
        return file

    def link(self, link: Path, target: Path | str) -> None:
        link.unlink(missing_ok=True)
        link.symlink_to(target)

    def ubuntu(self) -> tuple[Path, Path]:
        """8 是預設，11 只有 other-tool；回傳兩個 JDK 目錄。"""
        old, new = self.jvm / "java-8-openjdk-amd64", self.jvm / "java-11-openjdk-amd64"
        for file in (old / "jre/bin/java", old / "bin/javac", old / "jre/lib/jexec", new / "bin/jshell"):
            self.program(file)
        # 名稱開頭相同的另一個目錄
        self.program(self.jvm / "java-8-openjdk-amd64-other/bin/tool")
        self.link(self.bin, self.alternative)
        self.link(self.alternative, old / "jre/bin/java")
        self.selections(
            ("editor", "auto", "/bin/sh"),
            ("java", "auto", old / "jre/bin/java"),
            ("javac", "manual", old / "bin/javac"),
            ("jexec", "auto", old / "jre/lib/jexec"),
            ("jshell", "auto", new / "bin/jshell"),
            ("tool", "auto", self.jvm / "java-8-openjdk-amd64-other/bin/tool"),
            ("broken", "auto", self.root / "none/none"),
        )
        return old, new

    def selections(self, *rows: tuple[str, str, Path | str]) -> None:
        text = "".join(f"{name:<30} {mode:<8} {value}\n" for name, mode, value in rows)
        (self.root / "selections").write_text(text, encoding="utf-8")

    def modes(self) -> dict[str, str]:
        lines = (self.root / "selections").read_text(encoding="utf-8").splitlines()
        return {line.split()[0]: line.split()[1] for line in lines}

    def alpine(self) -> Path:
        home = self.jvm / "java-1.8-openjdk"
        self.program(home / "jre/bin/java")
        self.program(home / "bin/java")
        self.program(self.jvm / "java-11-openjdk/bin/java", "11.0.31")
        self.link(self.jvm / "default-jvm", home.name)
        self.link(self.bin, self.jvm / "default-jvm/jre/bin/java")
        return home

    def assert_ok(self, result: subprocess.CompletedProcess, stdout: str = "") -> None:
        self.assertEqual((result.returncode, result.stdout), (0, stdout), result.stderr)

    def assert_stopped(self, result: subprocess.CompletedProcess, *texts: str) -> None:
        self.assertEqual((result.returncode, result.stdout), (1, ""), result.stderr)
        self.assertTrue(result.stderr.startswith("錯誤："), result.stderr)
        for text in texts:
            self.assertIn(text, result.stderr)

    # 讀取

    def test_default(self) -> None:
        old, _ = self.ubuntu()
        # PATH 中的 java 不是系統的預設
        other = self.program(self.root / "other/java").parent
        result = self.bash("provision_java_default", PATH=f"{other}{os.pathsep}{os.environ['PATH']}")
        self.assert_ok(result, f"{old}/jre/bin/java\n")

    def test_no_default(self) -> None:
        body = 'provision_java_default; provision_java_hold; echo "end"'
        for label in ("沒有", "連結失效", "不能執行"):
            if label == "連結失效":
                self.link(self.bin, self.root / "none/java")
            elif label == "不能執行":
                self.bin.unlink()
                self.bin.write_text("", encoding="utf-8")
                self.bin.chmod(0o644)
            for distro in ("ubuntu", "alpine"):
                with self.subTest(label, distro=distro):
                    self.assert_ok(self.bash(body, distro=distro), "end\n")
                    self.assertFalse((self.jvm / "forced-jvm").is_symlink())
                    self.assertFalse((self.root / "set.log").exists())

    # Ubuntu

    def test_ubuntu_hold(self) -> None:
        self.ubuntu()
        self.assert_ok(self.bash("provision_java_hold"))
        expected = dict.fromkeys(("java", "javac", "jexec"), "manual")
        self.assertEqual(self.modes(), dict.fromkeys(("editor", "jshell", "tool", "broken"), "auto") | expected)
        self.assertEqual((self.root / "set.log").read_text(encoding="utf-8").split(), ["java", "jexec"])
        # 已固定時不再寫入
        self.assert_ok(self.bash("provision_java_hold"))
        self.assertEqual((self.root / "set.log").read_text(encoding="utf-8").split(), ["java", "jexec"])

    def test_ubuntu_linked_jdk(self) -> None:
        # 登記的值經過連結時，仍認得同一個 JDK 目錄
        home = self.root / "opt/jdk-17"
        for name in ("java", "javac"):
            self.program(home / "bin" / name)
        linked = self.root / "opt/jdk"
        self.link(linked, home.name)
        self.link(self.bin, self.alternative)
        self.link(self.alternative, linked / "bin/java")
        self.selections(("java", "auto", linked / "bin/java"), ("javac", "auto", linked / "bin/javac"))
        self.assert_ok(self.bash("provision_java_hold"))
        self.assertEqual(self.modes(), {"java": "manual", "javac": "manual"})

    def test_ubuntu_not_pinned(self) -> None:
        self.ubuntu()
        self.assert_stopped(self.bash("provision_java_hold", SET_WORKS="0"), "沒有固定 java")
        self.selections(("editor", "auto", "/bin/sh"))
        self.assert_stopped(self.bash("provision_java_hold"), "沒有 java 的項目")

    def test_ubuntu_placed_by_hand(self) -> None:
        self.ubuntu()
        before = self.modes()
        java = self.program(self.root / "opt/jdk/bin/java")
        self.link(self.bin, java)
        self.assert_stopped(self.bash("provision_java_hold"), "不是由 update-alternatives 管理", str(java))
        self.bin.unlink()
        self.program(self.bin)
        self.assert_ok(self.bash("provision_java_hold"))
        self.assertEqual(self.modes(), before)

    def test_home(self) -> None:
        for path, home in (
            ("/usr/lib/jvm/java-8-openjdk-amd64/jre/bin/java", "/usr/lib/jvm/java-8-openjdk-amd64\n"),
            ("/usr/lib/jvm/java-11-openjdk-amd64/bin/java", "/usr/lib/jvm/java-11-openjdk-amd64\n"),
            ("/usr/bin/java", ""),
            ("/usr/local/bin/java", ""),
            ("/bin/java", ""),
            ("/opt/wrapper", ""),
        ):
            with self.subTest(path):
                self.assert_ok(self.bash('_provision_java_home "$1"', path), home)

    # Alpine

    def test_alpine_hold(self) -> None:
        home = self.alpine()
        forced = self.jvm / "forced-jvm"
        for label in ("沒有", "已固定", "連結失效"):
            if label == "連結失效":
                self.link(forced, "none")
            with self.subTest(label):
                self.assert_ok(self.bash("provision_java_hold", distro="alpine"))
                self.assertEqual(os.readlink(forced), home.name)

    def test_alpine_keeps_existing_link(self) -> None:
        home = self.alpine()
        forced = self.jvm / "forced-jvm"
        self.link(forced, home)
        self.assert_ok(self.bash("provision_java_hold", distro="alpine"))
        self.assertEqual(os.readlink(forced), str(home))
        self.link(forced, "java-11-openjdk")
        self.assert_stopped(self.bash("provision_java_hold", distro="alpine"), str(forced), str(home))
        self.assertEqual(os.readlink(forced), "java-11-openjdk")

    def test_alpine_placed_by_hand(self) -> None:
        self.program(self.bin)
        self.assert_stopped(self.bash("provision_java_hold", distro="alpine"), str(self.bin), "無法固定")
        self.assertFalse((self.jvm / "forced-jvm").is_symlink())

    # 確認

    def confirm(self, before: Path | str = "", **env: str) -> subprocess.CompletedProcess:
        return self.bash('provision_java_confirm "$1"', str(before), **env)

    def test_confirm(self) -> None:
        self.program(self.bin, "11.0.31")
        line = f"預設的 java：{self.bin}（11.0.31）"
        self.assert_ok(self.confirm(), f"{line}\n")
        self.assert_ok(self.confirm(self.bin), f"{line}，沒有更動\n")
        self.assert_ok(self.confirm(JAVA_TOOL_OPTIONS='-Dx=version "9"'), f"{line}\n")

    def test_confirm_stops(self) -> None:
        self.assert_stopped(self.confirm(), "沒有可用的預設 java")
        self.assert_stopped(self.confirm("/old/bin/java"), "沒有可用的預設 java")
        self.program(self.bin)
        self.assert_stopped(self.confirm("/old/bin/java"), "/old/bin/java", str(self.bin))
        self.program(self.bin, code=1)
        self.assert_stopped(self.confirm(self.bin), "無法執行")
        self.program(self.bin, version="")
        self.assert_stopped(self.confirm(self.bin), "讀不出")


if __name__ == "__main__":
    unittest.main()
