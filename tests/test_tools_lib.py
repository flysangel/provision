"""lib/tools.sh：固定版本的表，以及下載、比對與取代。"""

import hashlib
import io
import os
import re
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "tools"))
TOOLS = ["kind", "kubectl", "krew", "kustomize", "kube-linter", "helm", "hadolint", "virtctl", "vcluster"]
# 以替身取代下載；記錄次數，才能確認已是目標版本時沒有下載
STUB = """
_provision_tools=$TABLE
_provision_tool_directory=$BIN
curl() {
  local previous= argument
  echo curl >>"$LOG"
  for argument; do
    [[ $previous != -o ]] || cp "$DOWNLOAD" "$argument"
    previous=$argument
  done
  return "$CURL_CODE"
}
"""


def table() -> list[list[str]]:
    text = (LINUX / "lib/tools.sh").read_text(encoding="utf-8")
    # 驗證腳本與前置腳本也以這個寫法讀取
    return [line.split("|") for line in re.findall(r"^[a-z-]+\|[^|\n]*\|[^|\n]*\|[^|\n]*$", text, re.MULTILINE)]


class ToolsTableTest(unittest.TestCase):
    def test_one_line_per_tool(self) -> None:
        self.assertEqual([row[0] for row in table()], TOOLS)

    def test_fields(self) -> None:
        for name, version, digest, url in table():
            with self.subTest(name):
                self.assertRegex(version, r"^[0-9]+\.[0-9]+\.[0-9]+$")
                self.assertRegex(digest, r"^[0-9a-f]{64}$")
                self.assertTrue(url.startswith("https://"))
                self.assertIn(f"v{version}", url)

    def test_kubectl_matches_node_default(self) -> None:
        text = (LINUX / "lib/kubernetes.sh").read_text(encoding="utf-8")
        default = re.search(r"^PROVISION_KUBERNETES_DEFAULT=(.+)$", text, re.MULTILINE)[1]
        version = next(row[1] for row in table() if row[0] == "kubectl")
        self.assertEqual(version.rpartition(".")[0], default)

    def test_distro_scripts_do_not_define_versions(self) -> None:
        fixed = [value for _, version, digest, url in table() for value in (version, digest, url)]
        for distro in ("alpine", "ubuntu"):
            for file in sorted((LINUX / distro).glob("*.sh")):
                text = file.read_text(encoding="utf-8")
                with self.subTest(file=f"{distro}/{file.name}"):
                    self.assertEqual([v for v in fixed if re.search(rf"(?<![0-9.]){re.escape(v)}(?![0-9])", text)], [])


@posix_only
class ToolsInstallTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.bin = self.directory / "bin"
        self.bin.mkdir()
        self.log = self.directory / "curl.log"

    @staticmethod
    def program(version: str) -> bytes:
        return f"#!/bin/sh\necho 'tool v{version}+build go1.26.7'\n".encode()

    @staticmethod
    def archive(member: str, content: bytes) -> bytes:
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
            for name, data in (("README.md", b"other\n"), (member, content)):
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        return buffer.getvalue()

    def existing(self, content: bytes, tool: str = "kind") -> Path:
        file = self.bin / tool
        file.write_bytes(content)
        file.chmod(0o755)
        return file

    def install(
        self, download: bytes, tool: str = "kind", digest: str | None = None, code: int = 0, **env: str
    ) -> subprocess.CompletedProcess:
        (self.directory / "download").write_bytes(download)
        self.log.write_text("")
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        variables = {
            "PROVISION_RUN_DIR": str(LINUX.resolve()),
            "LC_ALL": "C.UTF-8",
            "TABLE": f"\n{tool}|2.0.0|{digest or hashlib.sha256(download).hexdigest()}|https://example.invalid/{tool}\n",
            "BIN": str(self.bin),
            "LOG": str(self.log),
            "DOWNLOAD": str(self.directory / "download"),
            "CURL_CODE": str(code),
        }
        return subprocess.run(
            ["bash", "-c", f'set -euo pipefail\n{LOAD}{STUB}provision_tool_install "$1"\necho "$PROVISION_CHANGED"']
            + ["test", tool],
            env=clean | variables | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )

    def assert_only(self, tool: str, content: bytes) -> None:
        """安裝目錄只有這個檔案：沒有備份，也沒有暫存檔。"""
        self.assertEqual([file.name for file in self.bin.iterdir()], [tool])
        self.assertEqual((self.bin / tool).read_bytes(), content)

    def test_new(self) -> None:
        program = self.program("2.0.0")
        result = self.install(program)
        self.assertEqual(result.stdout, "成功：已安裝 kind 2.0.0\n1\n", result.stderr)
        self.assert_only("kind", program)
        self.assertEqual((self.bin / "kind").stat().st_mode & 0o777, 0o755)

    def test_archives(self) -> None:
        program = self.program("2.0.0")
        for tool, member in (("helm", "linux-amd64/helm"), ("kustomize", "kustomize"), ("kube-linter", "kube-linter")):
            with self.subTest(tool):
                result = self.install(self.archive(member, program), tool)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assert_only(tool, program)
                (self.bin / tool).unlink()

    def test_same_version_is_skipped_without_download(self) -> None:
        old = self.program("2.0.0") + b"# old\n"
        self.existing(old)
        result = self.install(self.program("2.0.0"))
        self.assertEqual(result.stdout, "略過：kind 已是 2.0.0\n0\n", result.stderr)
        self.assertEqual(self.log.read_text(), "")
        self.assert_only("kind", old)

    def test_other_versions_are_replaced(self) -> None:
        program = self.program("2.0.0")
        for old, shown in (
            (self.program("1.9.0"), "1.9.0"),
            (self.program("2.1.0"), "2.1.0"),
            (self.program("2.0.0-rc.1"), "2.0.0-rc.1"),
            (b"#!/bin/sh\necho unknown\n", "無法判斷"),
            (b"#!/bin/sh\necho v2.0.0\nexit 1\n", "無法判斷"),
        ):
            with self.subTest(shown):
                self.existing(old)
                result = self.install(program)
                self.assertEqual(result.stdout, f"成功：kind 已由 {shown} 換成 2.0.0\n1\n", result.stderr)
                self.assert_only("kind", program)

    def test_refused_downloads_keep_the_original(self) -> None:
        good, old = self.program("2.0.0"), self.program("1.9.0")
        for label, options, message in (
            ("校驗碼不符", {"download": good, "digest": "0" * 64}, "校驗碼不符"),
            ("下載失敗", {"download": good, "code": 22}, "下載 kind 2.0.0 失敗"),
            ("內容是別的版本", {"download": self.program("3.0.0")}, "版本是 3.0.0"),
        ):
            with self.subTest(label):
                file = self.existing(old)
                before = file.stat()
                result = self.install(**options)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn(message, result.stderr)
                self.assert_only("kind", old)
                after = file.stat()
                self.assertEqual((after.st_ino, after.st_mtime_ns), (before.st_ino, before.st_mtime_ns))

    def test_refused_download_without_original_installs_nothing(self) -> None:
        result = self.install(self.program("2.0.0"), digest="0" * 64)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(list(self.bin.iterdir()), [])

    def test_caller_cannot_choose_the_version(self) -> None:
        names = ("PROVISION_KIND_VERSION", "KIND_VERSION", "tool_version", "PROVISION_TOOL_VERSION")
        result = self.install(self.program("2.0.0"), **dict.fromkeys(names, "9.9.9"))
        self.assertEqual(result.stdout, "成功：已安裝 kind 2.0.0\n1\n", result.stderr)


if __name__ == "__main__":
    unittest.main()
