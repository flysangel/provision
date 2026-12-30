"""lib/desktop-apps.sh：固定版本的表、下載比對、取代與還原、選單項目。"""

import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "desktop-apps"))
APPS = ["intellij-idea", "lxgw-wenkai-tc"]
# 下載以 file:// 進行；套件安裝、字型快取與失敗的時機用替身
STUB = """
_provision_desktop_apps=${TABLE:-$_provision_desktop_apps}
_provision_desktop_app_opt=$PREFIX/opt
_provision_desktop_app_fonts=$PREFIX/fonts
_provision_desktop_app_applications=$PREFIX/applications
provision_install() { echo "install $*" >>"$LOG"; }
fc-cache() { echo "fc-cache $*" >>"$LOG"; }
# 放入新的內容時失敗或收到訊號
mv() {
  if [[ -n $MV_FAIL && ${*: -2:1} == */new ]]; then
    [[ $MV_FAIL != signal ]] || kill -TERM "$BASHPID"
    return 1
  fi
  command mv "$@"
}
# 解壓中途收到訊號
tar() {
  command tar "$@" || return
  [[ -z $TAR_SIGNAL ]] || kill -TERM "$BASHPID"
}
"""


def table() -> list[list[str]]:
    text = (LINUX / "lib/desktop-apps.sh").read_text(encoding="utf-8")
    # 驗證腳本與前置腳本也以文字讀取
    return [line.split("|") for line in re.findall(r"^[a-z-]+\|[^|\n]*\|[^|\n]*\|[^|\n]*$", text, re.MULTILINE)]


class DesktopAppsTableTest(unittest.TestCase):
    def test_one_line_per_app(self) -> None:
        self.assertEqual([row[0] for row in table()], APPS)

    def test_fields(self) -> None:
        for name, version, digest, url in table():
            with self.subTest(name):
                self.assertRegex(version, r"^[0-9]+(\.[0-9]+)+$")
                self.assertRegex(digest, r"^[0-9a-f]{64}$")
                self.assertTrue(url.startswith("https://"))
                self.assertIn(version, url)

    def test_matches_data_model(self) -> None:
        text = (REPO / "specs/005-ubuntu-desktop/data-model.md").read_text(encoding="utf-8")
        section = re.search(r"^## 固定版本的軟體\n(.*?)^## ", text, re.MULTILINE | re.DOTALL)[1]
        rows = re.findall(r"^\| ([a-z-]+) \| (\S+) \| `(\S+)` \| `([0-9a-f]+)` \|", section, re.MULTILINE)
        self.assertEqual(table(), [[name, version, digest, url] for name, version, url, digest in rows])


@posix_only
@unittest.skipUnless(shutil.which("curl"), "沒有 curl")
class DesktopAppsTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.prefix = self.directory / "root"
        self.prefix.mkdir()
        self.log = self.directory / "log"
        self.download = self.directory / "download.tar.gz"

    def target(self, app: str) -> Path:
        return self.prefix / ("fonts" if app == "lxgw-wenkai-tc" else "opt") / app

    @staticmethod
    def files(app: str, version: str = "2.0.0") -> dict[str, bytes]:
        """安裝目錄的內容（不含字型的 VERSION）。"""
        if app == "lxgw-wenkai-tc":
            return {"LXGWWenKaiTC-Regular.ttf": version.encode(), "OFL.txt": b"license\n"}
        info = {"name": "IDEA", "launch": [{"version": "9.9.9"}], "version": version, "buildNumber": "1"}
        return {"product-info.json": json.dumps(info, indent=2).encode(), "bin/idea": b"#!/bin/sh\n"}

    def archive(self, files: dict[str, bytes]) -> bytes:
        """與上游相同：全部在一個最上層目錄內；權限故意不讓其他使用者讀取。"""
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
            for name, data in files.items():
                info = tarfile.TarInfo(f"top-1/{name}")
                info.size, info.mode = len(data), 0o700 if name.startswith("bin/") else 0o600
                archive.addfile(info, io.BytesIO(data))
        return buffer.getvalue()

    def existing(self, app: str, version: str = "1.9.0") -> None:
        """既有的安裝；另有一個新版沒有的檔案。"""
        files = self.files(app, version) | {"old": b"old\n"}
        if app == "lxgw-wenkai-tc":
            files["VERSION"] = f"{version}\n".encode()
        for name, data in files.items():
            path = self.target(app) / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)

    def tree(self) -> dict[str, object]:
        """全部檔案，含暫存目錄與備份。"""
        found: dict[str, object] = {}
        for path in sorted(self.prefix.rglob("*")):
            name = path.relative_to(self.prefix).as_posix()
            if path.is_file():
                found[name] = path.read_bytes()
            elif path.name.startswith(".provision"):
                found[name] = "暫存目錄"
        return found

    def installed(self, app: str) -> dict[str, object]:
        files = self.files(app)
        if app == "lxgw-wenkai-tc":
            files["VERSION"] = b"2.0.0\n"
        base = self.target(app).relative_to(self.prefix).as_posix()
        return {f"{base}/{name}": data for name, data in files.items()}

    def run_lib(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        self.log.write_text("", encoding="utf-8")
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        variables = {
            "PROVISION_RUN_DIR": str(LINUX.resolve()),
            "LC_ALL": "C.UTF-8",
            "PREFIX": str(self.prefix),
            "LOG": str(self.log),
            "TABLE": "",
            "MV_FAIL": "",
            "TAR_SIGNAL": "",
        }
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{STUB}{body}", "test", *args],
            env=clean | variables | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )

    def install(
        self, app: str, content: bytes | None = None, digest: str | None = None, url: str = "", **env: str
    ) -> subprocess.CompletedProcess:
        content = self.archive(self.files(app)) if content is None else content
        self.download.write_bytes(content)
        line = f"{app}|2.0.0|{digest or hashlib.sha256(content).hexdigest()}|{url or self.download.as_uri()}"
        body = 'provision_desktop_app_install "$1"\necho "$PROVISION_CHANGED"'
        return self.run_lib(body, app, TABLE=f"\n{line}\n", **env)

    def reset(self) -> None:
        shutil.rmtree(self.prefix)
        self.prefix.mkdir()

    def test_new(self) -> None:
        for app in APPS:
            with self.subTest(app):
                self.reset()
                result = self.install(app)
                self.assertEqual(result.stdout, f"成功：已安裝 {app} 2.0.0\n1\n", result.stderr)
                self.assertEqual(self.tree(), self.installed(app))
                self.assertEqual(self.target(app).stat().st_mode & 0o777, 0o755)
                cache = f"fc-cache -f {self.target(app)}\n"
                check = self.assertIn if app == "lxgw-wenkai-tc" else self.assertNotIn
                check(cache, self.log.read_text(encoding="utf-8"))

    def test_other_users_can_read_and_execute(self) -> None:
        self.install("intellij-idea")
        target = self.target("intellij-idea")
        self.assertEqual((target / "bin").stat().st_mode & 0o777, 0o755)
        self.assertEqual((target / "bin/idea").stat().st_mode & 0o777, 0o755)
        self.assertEqual((target / "product-info.json").stat().st_mode & 0o777, 0o644)

    def test_same_version_is_skipped_without_download(self) -> None:
        for app in APPS:
            with self.subTest(app):
                self.reset()
                self.existing(app, "2.0.0")
                before = self.tree()
                result = self.install(app)
                self.assertEqual(result.stdout, f"略過：{app} 已是 2.0.0\n0\n", result.stderr)
                self.assertEqual(self.log.read_text(encoding="utf-8"), "")
                self.assertEqual(self.tree(), before)

    def test_other_version_is_replaced_without_backup(self) -> None:
        for app in APPS:
            with self.subTest(app):
                self.reset()
                self.existing(app)
                result = self.install(app)
                self.assertEqual(result.stdout, f"成功：{app} 已由 1.9.0 換成 2.0.0\n1\n", result.stderr)
                self.assertEqual(self.tree(), self.installed(app))

    def test_failures_keep_the_original(self) -> None:
        for app in APPS:
            wrong = self.files(app, "3.0.0") if app == "intellij-idea" else {"OFL.txt": b"no font\n"}
            missing = (self.directory / "missing").as_uri()
            for label, options, message in (
                ("校驗碼不符", {"digest": "0" * 64}, f"校驗碼不符：預期 {'0' * 64}，實際 "),
                ("下載失敗", {"url": missing}, "下載失敗"),
                ("內容不對", {"content": self.archive(wrong)}, f"下載的 {app} "),
                ("不是壓縮檔", {"content": b"text\n"}, f"無法解開 {app}"),
                ("放入失敗", {"MV_FAIL": "error"}, "無法放入"),
                ("放入時中斷", {"MV_FAIL": "signal"}, ""),
                ("解壓時中斷", {"TAR_SIGNAL": "1"}, ""),
            ):
                for old in (True, False):
                    with self.subTest(label, app=app, old=old):
                        self.reset()
                        if old:
                            self.existing(app)
                        before = self.tree()
                        result = self.install(app, **options)
                        self.assertEqual((result.returncode, result.stdout), (1, ""), result.stderr)
                        self.assertIn(message, result.stderr)
                        self.assertEqual(self.tree(), before)

    def test_unknown_app(self) -> None:
        for body in ("provision_desktop_app_install postman", "provision_desktop_app_version gimp"):
            with self.subTest(body):
                result = self.run_lib(body)
                self.assertEqual(result.returncode, 1)
                self.assertIn("不認得的軟體", result.stderr)

    def test_version(self) -> None:
        nested = '{"engines": {"version": "1.0.0"}, "list": [{"version": "1.1.0"}], "note": "\\"version\\": {",\n'
        for app, file, text, expected in (
            ("intellij-idea", "product-info.json", nested + ' "version": "2026.3.2"}', "2026.3.2"),
            ("intellij-idea", "product-info.json", '{"version":"2026.3.2","x":{"version":"1.0"}}', "2026.3.2"),
            ("intellij-idea", "product-info.json", '{"a": {"version": "1.0.0"}}', "無法判斷"),
            ("postman", "app/resources/app/package.json", '{\n "name": "Postman",\n "version": "12.42.3"\n}', "12.42.3"),
            ("postman", "other", "", "無法判斷"),
            ("lxgw-wenkai-tc", "VERSION", "1.530\n", "1.530"),
            ("lxgw-wenkai-tc", "VERSION", "", "無法判斷"),
        ):
            with self.subTest(app=app, text=text):
                self.reset()
                body = 'provision_desktop_app_version "$1"'
                self.assertEqual(self.run_lib(body, app).stdout, "")
                path = self.target(app) / file
                path.parent.mkdir(parents=True)
                path.write_text(text, encoding="utf-8")
                result = self.run_lib(body, app)
                self.assertEqual((result.returncode, result.stdout), (0, f"{expected}\n"), result.stderr)

    def test_download_without_checksum(self) -> None:
        self.download.write_bytes(b"content")
        file = self.prefix / "file"
        result = self.run_lib('provision_desktop_app_download "$1" "$2"', self.download.as_uri(), str(file))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(file.read_bytes(), b"content")

    def test_download_removes_a_mismatched_file(self) -> None:
        self.download.write_bytes(b"content")
        body = 'provision_desktop_app_download "$1" "$2" "$3"'
        result = self.run_lib(body, self.download.as_uri(), str(self.prefix / "file"), "0" * 64)
        self.assertEqual(result.returncode, 1)
        actual = hashlib.sha256(b"content").hexdigest()
        self.assertRegex(result.stderr, f"^錯誤：.*預期 {'0' * 64}，實際 {actual}\n$")
        self.assertEqual(self.tree(), {})

    def test_replace(self) -> None:
        body = 'provision_desktop_app_replace "$PREFIX/new" "$PREFIX/app"\necho "$PROVISION_CHANGED"'
        for label, old, env, expected, left in (
            ("取代", True, {}, (0, "1\n"), {"app/file": b"new"}),
            ("新增", False, {}, (0, "1\n"), {"app/file": b"new"}),
            ("失敗", True, {"MV_FAIL": "error"}, (1, ""), {"app/file": b"old", "new/file": b"new"}),
            ("中斷", True, {"MV_FAIL": "signal"}, (1, ""), {"app/file": b"old", "new/file": b"new"}),
        ):
            with self.subTest(label):
                self.reset()
                for name, content in (("new", b"new"), ("app", b"old")):
                    if name == "new" or old:
                        (self.prefix / name).mkdir()
                        (self.prefix / name / "file").write_bytes(content)
                result = self.run_lib(body, **env)
                self.assertEqual((result.returncode, result.stdout), expected, result.stderr)
                self.assertEqual(self.tree(), left)

    def test_menu(self) -> None:
        body = 'provision_desktop_app_menu "$1" <<<"[Desktop Entry]"\necho "$PROVISION_CHANGED"'
        file = self.prefix / "applications/demo.desktop"
        for changed in ("1", "0"):
            result = self.run_lib(body, "demo.desktop")
            self.assertEqual((result.returncode, result.stdout), (0, f"{changed}\n"), result.stderr)
            self.assertEqual(file.read_text(encoding="utf-8"), "[Desktop Entry]\n")
            self.assertEqual(file.stat().st_mode & 0o777, 0o644)
        self.assertEqual(self.run_lib(body, "../demo.desktop").returncode, 1)


if __name__ == "__main__":
    unittest.main()
