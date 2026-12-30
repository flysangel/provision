"""lib/apt-source.sh：套件庫的表、指紋、重複來源、寫入與還原。"""

import base64
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "apt-source"))
# 網路、套件與 gpg 都用替身；LOG 記錄呼叫
STUB = """
_provision_apt_source_etc=$ETC
_provision_is_installed() { [[ $1 != "${MISSING:-}" ]]; }
provision_install() { echo "install $*" >>"$LOG"; }
provision_apt_get() { echo "apt-get ${*:2}" >>"$LOG"; [[ -z ${UPDATE_FAIL:-} ]]; }
sleep() { SECONDS=$((SECONDS + $1)); }
curl() {
  while [[ $1 != -o ]]; do shift; done
  echo "curl $3" >>"$LOG"
  printf '%s' "$DOWNLOAD" >"$2"
}
gpg() { printf '%s' "$LISTING"; }
"""
FINGERPRINTS = {
    "mozilla": "35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3",
    "google-chrome": "EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796",
    "vscode": "BC528686B50D79E339D3721CEB3E94ADBE1229CF",
    "lens": "958F4ED752DE9C0FE68C177A666A7D882011D3CE",
}
ARMOR = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nAAAA\n-----END PGP PUBLIC KEY BLOCK-----\n"


def listing(*fingerprints: str) -> str:
    subkey = f"sub:-:4096:1:X:1:::::::s:\nfpr:::::::::{'A' * 40}:\n"
    return "".join(f"pub:-:4096:1:X:1:::-:::scSC:\nfpr:::::::::{value}:\n{subkey}" for value in fingerprints)


@posix_only
class AptSourceLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.etc = self.directory / "apt"
        self.tmp = self.directory / "tmp"
        self.log = self.directory / "log"
        (self.etc / "sources.list.d").mkdir(parents=True)
        self.tmp.mkdir()
        self.log.touch()

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        base = {
            "PROVISION_RUN_DIR": str(LINUX.resolve()),
            "PROVISION_WAIT_TIMEOUT": "10",
            "LC_ALL": "C.UTF-8",
            "ETC": str(self.etc),
            "LOG": str(self.log),
            "TMPDIR": str(self.tmp),
            "DOWNLOAD": ARMOR,
        }
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", *args],
            env=clean | base | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    def add(self, name: str, **env: str) -> subprocess.CompletedProcess:
        env.setdefault("LISTING", listing(FINGERPRINTS[name]))
        return self.bash('provision_apt_source_add "$1"\necho "$PROVISION_CHANGED"', name, **env)

    def files(self) -> dict[str, str]:
        return {
            file.relative_to(self.etc).as_posix(): file.read_text(encoding="utf-8")
            for file in self.etc.rglob("*")
            if file.is_file()
        }

    def logged(self) -> str:
        return self.log.read_text(encoding="utf-8")

    def test_table_matches_data_model(self) -> None:
        text = (REPO / "specs/005-ubuntu-desktop/data-model.md").read_text(encoding="utf-8")
        expected = re.findall(r"^\| ([a-z-]+) \| `(https://[^`]+)` \| `(https://[^`]+)` \| `([0-9A-F]{40})` \|$", text, re.M)
        self.assertEqual(len(expected), 4)
        result = self.bash('printf "%s\\n" "${_provision_apt_source_table[@]}"')
        self.assertEqual([tuple(line.split("|")) for line in result.stdout.splitlines()], expected)

    def test_check_key(self) -> None:
        body = 'provision_apt_source_check_key "$1" key.asc\necho ok'
        for name, good in FINGERPRINTS.items():
            other = "B" * 40
            with self.subTest(name):
                self.assertEqual(self.bash(body, name, LISTING=listing(good)).stdout, "ok\n")
            for label, value in (
                ("指紋不符", listing(other)),
                ("多一把主金鑰", listing(good, other)),
                ("多的在前面", listing(other, good)),
                ("讀不出", ""),
            ):
                with self.subTest(name, case=label):
                    result = self.bash(body, name, LISTING=value)
                    self.assertEqual((result.returncode, result.stdout), (1, ""))
                    self.assertIn(f"錯誤：{name} 套件來源的簽章金鑰不符：預期 {good}，實際 ", result.stderr)
        self.assertEqual(list(self.tmp.iterdir()), [])

    def test_wrong_key_changes_nothing(self) -> None:
        for name in FINGERPRINTS:
            for value in (listing("B" * 40), listing(FINGERPRINTS[name], "B" * 40)):
                with self.subTest(name, listing=value):
                    result = self.add(name, LISTING=value)
                    self.assertEqual((result.returncode, result.stdout), (1, ""))
                    self.assertEqual(self.files(), {})
                    self.assertNotIn("apt-get", self.logged())
                    self.assertEqual(list(self.tmp.iterdir()), [])

    def test_add_and_rerun(self) -> None:
        result = self.add("vscode")
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)
        key = self.etc / "keyrings/provision-vscode.asc"
        source = f"deb [arch=amd64 signed-by={key}] https://packages.microsoft.com/repos/code stable main\n"
        expected = {"keyrings/provision-vscode.asc": ARMOR, "sources.list.d/provision-vscode.list": source}
        self.assertEqual(self.files(), expected)
        self.assertEqual(key.stat().st_mode & 0o777, 0o644)
        result = self.add("vscode")
        self.assertEqual((result.returncode, result.stdout), (0, "0\n"), result.stderr)
        self.assertEqual(self.files(), expected)
        # 每次都重新下載與更新清單
        self.assertEqual(self.logged().count("curl https://packages.microsoft.com/keys/microsoft.asc\n"), 2)
        self.assertEqual(self.logged().count("apt-get -o APT::Update::Error-Mode=any update\n"), 2)
        self.assertEqual(list(self.tmp.iterdir()), [])

    def test_installed_package_is_a_change(self) -> None:
        self.add("lens")
        self.assertEqual(self.add("lens", MISSING="gnupg").stdout, "1\n")

    def test_binary_key_is_armored(self) -> None:
        result = self.add("mozilla", DOWNLOAD="binary")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = self.files()["keyrings/provision-mozilla.asc"].splitlines()
        self.assertEqual(lines[0], "-----BEGIN PGP PUBLIC KEY BLOCK-----")
        self.assertEqual(lines[-1], "-----END PGP PUBLIC KEY BLOCK-----")
        self.assertEqual(base64.b64decode("".join(lines[2:-1])), b"binary")

    def test_failed_update_restores(self) -> None:
        result = self.add("lens", UPDATE_FAIL="1")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("錯誤：更新套件清單失敗", result.stderr)
        self.assertEqual(self.files(), {})

        (self.etc / "keyrings").mkdir(exist_ok=True)
        (self.etc / "keyrings/provision-lens.asc").write_text("old key\n", encoding="utf-8")
        (self.etc / "sources.list.d/provision-lens.list").write_text("old list\n", encoding="utf-8")
        before = self.files()
        self.assertEqual(self.add("lens", UPDATE_FAIL="1").returncode, 1)
        self.assertEqual(self.files(), before)
        self.assertEqual(list(self.tmp.iterdir()), [])

    def test_duplicate_source_stops(self) -> None:
        chrome = "https://dl.google.com/linux/chrome/deb/"
        stable = "https://dl.google.com/linux/chrome-stable/deb/"
        for name, file, content in (
            ("google-chrome", "sources.list.d/google-chrome.list", f"deb [arch=amd64] {chrome} stable main\n"),
            ("google-chrome", "sources.list.d/google-chrome.list", "deb http://dl.google.com/linux/chrome/deb stable main"),
            ("google-chrome", "sources.list.d/google-chrome.sources", f"Types: deb\nURIs: {stable}\nSuites: stable\n"),
            ("google-chrome", "sources.list", f"  deb [ arch=amd64 signed-by=/x ] {stable.rstrip('/')} stable main\n"),
            ("mozilla", "sources.list.d/other.sources", "Types: deb\nURIs:\n https://packages.mozilla.org/apt/\n"),
            ("vscode", "sources.list.d/vscode.sources", "URIs: http://a/ https://packages.microsoft.com/repos/code\n"),
            ("lens", "sources.list.d/lens.list", "deb-src https://downloads.k8slens.dev/apt/debian stable main\n"),
        ):
            with self.subTest(content=content):
                (self.etc / file).write_text(content, encoding="utf-8")
                before = self.files()
                result = self.add(name)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn(str(self.etc / file), result.stderr)
                self.assertEqual(self.files(), before)
                self.assertEqual(self.logged(), "")
                (self.etc / file).unlink()

    def test_unrelated_sources_are_ignored(self) -> None:
        uri = "https://packages.mozilla.org/apt"
        (self.etc / "sources.list").write_text(f"# deb {uri} mozilla main\ndeb {uri}-other x main\n", encoding="utf-8")
        (self.etc / "sources.list.d/off.sources").write_text(
            f"# URIs: {uri}\nTypes: deb\nURIs: {uri}\nEnabled: no\n\nTypes: deb\nURIs: http://example.com/\n",
            encoding="utf-8",
        )
        (self.etc / "sources.list.d/old.list.save").write_text(f"deb {uri} mozilla main\n", encoding="utf-8")
        result = self.add("mozilla")
        self.assertEqual((result.returncode, result.stdout), (0, "1\n"), result.stderr)

    def test_unknown_name(self) -> None:
        result = self.bash("provision_apt_source_add other")
        self.assertEqual(result.returncode, 1)
        self.assertIn("不認得的套件來源", result.stderr)


if __name__ == "__main__":
    unittest.main()
