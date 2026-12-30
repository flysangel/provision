"""lib/nodejs.sh：主版、要做的動作、金鑰的指紋與 npm 全域設定。"""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "nodejs"))
KEY = "6F71F525282841EEDAF851B42F59B5F99B1BE0B4"
OTHER_KEY = "B" * 40

# 與 npm 相同的優先順序：環境變數、使用者設定、全域設定、預設值
NPM = r"""#!/bin/sh
root=${0%/*}
printf '%s\n' "$*" >>"$root/calls"
printf '%s\n' "$HOME" >>"$root/homes"
[ "$1 $3" = "config --location=global" ] || exit 9
case "$2 $4" in
"get globalconfig") echo "$root/npmrc" ;;
get*)
  for key in fund audit; do
    value=true
    for file in "$root/npmrc" "$HOME/.npmrc"; do
      [ ! -f "$file" ] || while IFS= read -r line; do
        case $line in "$key="*) value=${line#*=} ;; esac
      done <"$file"
    done
    eval "value=\${npm_config_$key:-$value}"
    echo "$key=$value"
  done
  ;;
set*)
  echo "npm 的訊息"
  [ ! -e "$root/fail" ] || { echo "不能寫入" >&2; exit 1; }
  [ -e "$root/ignore" ] || printf 'fund=false\naudit=false\n' >>"$root/npmrc"
  chmod 666 "$root/npmrc"
  ;;
esac
"""


@posix_only
class NodejsLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {
            name: value
            for name, value in os.environ.items()
            if not name.startswith("PROVISION_") and not name.lower().startswith("npm_config_")
        }
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{body}", "test", *args],
            env=clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "LC_ALL": "C.UTF-8"} | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def executable(self, path: str, text: str) -> Path:
        file = self.directory / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")
        file.chmod(0o755)
        return file

    def test_major(self) -> None:
        text = (LINUX / "lib/nodejs.sh").read_text(encoding="utf-8")
        self.assertEqual(re.findall(r"^PROVISION_NODEJS_MAJOR=(.*)$", text, re.MULTILINE), ["26"])

    # 要做的動作

    def action(self, *path: str) -> subprocess.CompletedProcess:
        """在 directory 內的假系統執行；PATH 只含指定的目錄，不會找到主機的 node。"""
        (self.directory / "usr/bin").mkdir(parents=True, exist_ok=True)
        body = '_provision_nodejs_bin=$ROOT/usr/bin\nPATH=$FAKE\naction=$(provision_nodejs_action)\necho "$action"'
        directories = path or ("usr/local/bin", "usr/bin")
        fake = os.pathsep.join(str(self.directory / name) for name in directories)
        return self.bash(body, ROOT=str(self.directory), FAKE=fake)

    def node(self, output: str, path: str = "usr/bin/node") -> Path:
        return self.executable(path, f"#!/bin/sh\n{output}\n")

    def assert_action(self, expected: str, *path: str) -> None:
        result = self.action(*path)
        self.assertEqual((result.returncode, result.stdout), (0, f"{expected}\n"), result.stderr)

    def assert_stopped(self, location: str, *path: str) -> None:
        result = self.action(*path)
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertTrue(result.stderr.startswith("錯誤："), result.stderr)
        self.assertIn(str(self.directory / location), result.stderr)

    def test_action_without_node(self) -> None:
        self.assert_action("install")
        # 只有 npm 時仍要安裝 node
        self.executable("usr/bin/npm", "#!/bin/sh\n")
        self.assert_action("install")

    def test_action_with_node(self) -> None:
        for label, output, without_npm, with_npm in (
            ("目標主版", "echo v26.15.1", "npm", "skip"),
            ("別的小版本", "echo v26.0.0", "npm", "skip"),
            ("較舊", "echo v12.22.9", "replace 12.22.9", "replace 12.22.9"),
            ("較新", "echo v27.1.0", "replace 27.1.0", "replace 27.1.0"),
            ("前綴相同的主版", "echo v260.1.0", "replace 260.1.0", "replace 260.1.0"),
            ("不能執行", "exit 1", "replace 無法判斷", "replace 無法判斷"),
            ("印出後失敗", "echo v26.15.1; exit 1", "replace 無法判斷", "replace 無法判斷"),
            ("不是版本", "echo hello", "replace 無法判斷", "replace 無法判斷"),
        ):
            with self.subTest(label):
                self.node(output)
                npm = self.directory / "usr/bin/npm"
                npm.unlink(missing_ok=True)
                self.assert_action(without_npm)
                self.executable("usr/bin/npm", "#!/bin/sh\n")
                self.assert_action(with_npm)

    def test_npm_elsewhere_counts(self) -> None:
        self.node("echo v26.15.1")
        self.executable("usr/local/bin/npm", "#!/bin/sh\n")
        self.assert_action("skip")

    def test_node_elsewhere_stops(self) -> None:
        self.node("echo v26.15.1", "usr/local/bin/node")
        self.assert_stopped("usr/local/bin/node")
        self.node("echo v26.15.1")
        self.assert_stopped("usr/local/bin/node")
        # 排在後面時不影響
        self.assert_action("npm", "usr/bin", "usr/local/bin")

    def test_link_elsewhere_stops(self) -> None:
        target = self.node("echo v26.15.1")
        (self.directory / "usr/local/bin").mkdir(parents=True)
        (self.directory / "usr/local/bin/node").symlink_to(target)
        self.assert_stopped("usr/local/bin/node")

    def test_merged_directories(self) -> None:
        self.node("echo v26.15.1")
        (self.directory / "bin").symlink_to("usr/bin")
        (self.directory / "usr/sbin").symlink_to("bin")
        self.assert_action("npm", "bin", "usr/bin")
        self.assert_action("npm", "usr/sbin", "usr/bin")

    # 簽章金鑰

    def check_key(self, listing: str, code: int = 0) -> subprocess.CompletedProcess:
        stub = 'gpg() { printf %s "$LISTING"; return "$CODE"; }\n'
        return self.bash(stub + "provision_nodejs_check_key key.asc; echo ok", LISTING=listing, CODE=str(code))

    @staticmethod
    def key(fingerprint: str) -> str:
        subkey = f"sub:-:2048:1:X:1:::::::e:\nfpr:::::::::{'A' * 40}:\n"
        return f"pub:-:2048:1:X:1:2::-:::scSC:\nfpr:::::::::{fingerprint}:\nuid:-::::1::X::name:\n{subkey}"

    def test_accepted_key(self) -> None:
        result = self.check_key(self.key(KEY))
        self.assertEqual(result.stdout, "ok\n", result.stderr)

    def test_refused_keys(self) -> None:
        for label, listing, code, actual in (
            ("指紋不符", self.key(OTHER_KEY), 0, OTHER_KEY),
            ("多一把主金鑰", self.key(KEY) + self.key(OTHER_KEY), 0, f"{KEY} {OTHER_KEY}"),
            ("多的在前面", self.key(OTHER_KEY) + self.key(KEY), 0, f"{OTHER_KEY} {KEY}"),
            ("同一把出現兩次", self.key(KEY) * 2, 0, f"{KEY} {KEY}"),
            ("只有子金鑰相符", self.key(OTHER_KEY).replace("A" * 40, KEY), 0, OTHER_KEY),
            ("空的", "", 0, "讀不出指紋"),
            ("gpg 失敗", self.key(KEY), 2, "讀不出指紋"),
        ):
            with self.subTest(label):
                result = self.check_key(listing, code)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertEqual(
                    result.stderr, f"錯誤：NodeSource 套件來源的簽章金鑰不符：預期 {KEY}，實際 {actual}\n"
                )

    # npm 全域設定

    def npm_config(self, config: str = "", mode: int = 0o644, **env: str) -> subprocess.CompletedProcess:
        self.executable("fake/npm", NPM)
        file = self.directory / "fake/npmrc"
        file.write_text(config, encoding="utf-8")
        file.chmod(mode)
        for name in ("home", "tmp"):
            (self.directory / name).mkdir(exist_ok=True)
        path = f"{self.directory / 'fake'}{os.pathsep}{os.environ.get('PATH', os.defpath)}"
        env = {"HOME": str(self.directory / "home"), "TMPDIR": str(self.directory / "tmp"), "PATH": path} | env
        result = self.bash('provision_nodejs_npm_config\necho "$PROVISION_CHANGED"', **env)
        # 不使用 root 的家目錄，也不留下暫存目錄
        self.assertNotIn(env["HOME"], self.lines("homes"))
        self.assertEqual(list((self.directory / "tmp").iterdir()), [])
        return result

    def lines(self, name: str) -> list[str]:
        return (self.directory / "fake" / name).read_text(encoding="utf-8").splitlines()

    def writes(self) -> list[str]:
        return [line for line in self.lines("calls") if line.startswith("config set ")]

    def assert_changed(self, result: subprocess.CompletedProcess, changed: int) -> None:
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, f"{changed}\n", ""))
        self.assertEqual(self.writes(), ["config set --location=global fund=false audit=false"] * changed)
        self.assertEqual((self.directory / "fake/npmrc").stat().st_mode & 0o777, 0o644)

    def test_npm_config_written(self) -> None:
        for config in ("", "fund=false\n", "audit=false\n", "fund=true\naudit=false\n"):
            with self.subTest(config):
                (self.directory / "fake/calls").unlink(missing_ok=True)
                self.assert_changed(self.npm_config(f"prefix=/opt\n{config}"), 1)
                self.assertIn("prefix=/opt", self.lines("npmrc"))

    def test_npm_config_unchanged(self) -> None:
        self.assert_changed(self.npm_config("fund=false\naudit=false\n"), 0)

    def test_npm_config_is_not_writable_by_others(self) -> None:
        # npm 把全域設定檔設為 0666；內容正確而權限不對時也要修正
        result = self.npm_config("fund=false\naudit=false\n", mode=0o666)
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        self.assertEqual(self.writes(), [])
        self.assertEqual((self.directory / "fake/npmrc").stat().st_mode & 0o777, 0o644)

    def test_npm_config_ignores_user_and_environment(self) -> None:
        (self.directory / "home").mkdir()
        user = self.directory / "home/.npmrc"
        # 其他來源已關閉，不能當成全域已設定
        user.write_text("fund=false\n", encoding="utf-8")
        self.assert_changed(self.npm_config(npm_config_audit="false"), 1)
        # 其他來源開啟，不能使全域的檢查失敗
        (self.directory / "fake/calls").unlink()
        user.write_text("fund=true\n", encoding="utf-8")
        self.assert_changed(self.npm_config("fund=false\naudit=false\n", npm_config_audit="true"), 0)

    def test_npm_config_failures(self) -> None:
        (self.directory / "fake").mkdir()
        for name, message in (("fail", "不能寫入"), ("ignore", "實際 fund=true audit=true")):
            with self.subTest(name):
                marker = self.directory / "fake" / name
                marker.touch()
                result = self.npm_config()
                marker.unlink()
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertTrue(result.stderr.startswith("錯誤："), result.stderr)
                self.assertIn(message, result.stderr)


if __name__ == "__main__":
    unittest.main()
