"""tools/release.py 的測試：使用暫時的 git repo 與 gh 替身。"""

import argparse
import contextlib
import hashlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import index, records, release, scripts, windows_scripts

A, B, C, OTHER = "ubuntu/a.sh", "ubuntu/b.sh", "ubuntu/c.sh", "alpine/other.sh"
UBUNTU = ("ubuntu-22.04", "ubuntu-24.04", "ubuntu-26.04")
MENU, OPENSSH, PROVISION, TLS = (f"windows/{name}.ps1" for name in ("menu", "openssh", "provision", "tls"))
WINDOWS = ("windows-server-2022", "windows-server-2025", "windows-10-22h2", "windows-11-24h2")

GH = """#!/bin/sh
dir={directory}
[ ! -e "$dir/offline" ] || {{ echo "could not connect" >&2; exit 1; }}
case "$1 $2" in
"api repos/flysangel/provision/releases?per_page=100") cat "$dir/releases.json" ;;
"api repos/flysangel/provision/releases/latest") cat "$dir/latest.json" ;;
"api repos/flysangel/provision/commits/"*"/check-runs?per_page=100&filter=latest&page="*)
  echo "$2" >>"$dir/checks.log"
  cat "$dir/checks-${{2##*=}}.json"
  ;;
"release create")
  printf '%s\\n' "$@" >"$dir/create.args"
  for arg; do
    case $arg in
    /*) cp "$arg" "$dir/published-$(basename "$arg")" ;;
    esac
  done
  ;;
*) echo "unexpected: $*" >&2; exit 9 ;;
esac
"""


def check_run(name, status="completed", conclusion="success", app="github-actions"):
    return {"name": name, "status": status, "conclusion": conclusion, "app": app and {"slug": app}}


@support.posix_only
@unittest.skipUnless(shutil.which("git"), "需要 git")
class ReleaseTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        base = Path(directory.name).resolve()
        self.root, self.origin, self.gh = base / "repo", base / "origin.git", base / "gh"
        self.gh.mkdir()
        bin_dir = base / "bin"
        bin_dir.mkdir()
        (bin_dir / "gh").write_text(GH.format(directory=self.gh), encoding="utf-8")
        (bin_dir / "gh").chmod(0o755)
        env = {
            "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_CONFIG_NOSYSTEM": "1",
            **{f"GIT_{role}_{key}": "test" for role in ("AUTHOR", "COMMITTER") for key in ("NAME", "EMAIL")},
        }
        for patcher in (mock.patch.dict(os.environ, env), mock.patch.object(release.check, "run", return_value=[])):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.check = release.check.run

        shutil.copytree(support.REPO / "linux" / "lib", self.root / "linux" / "lib")
        shutil.copy(support.REPO / "linux" / "run.sh", self.root / "linux" / "run.sh")
        (self.root / "tools").mkdir()
        shutil.copy(support.REPO / "tools" / "platforms.json", self.root / "tools")
        # c 串接 b，b 串接 a
        self.script(A, "echo a")
        self.script(B, "provision_run ubuntu/a.sh")
        self.script(C, "provision_run ubuntu/b.sh")
        self.script(OTHER, "echo other")
        self.releases()
        self.jobs([check_run("check"), check_run("windows")])
        subprocess.run(["git", "init", "-q", "--bare", self.origin], check=True)
        self.git("init", "-q", "-b", "main")
        self.git("remote", "add", "origin", str(self.origin))
        self.commit()

    def git(self, *args):
        result = subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True, text=True)
        return result.stdout.strip()

    def script(self, path, body):
        file = self.root / "linux" / path
        file.parent.mkdir(exist_ok=True)
        text = support.script(body).replace("container system-container vm", "container")
        file.write_text(text, encoding="utf-8")
        (self.root / "linux" / scripts.verify_path(path)).write_text("echo 'state: a=b'\n", encoding="utf-8")

    def case(self, path, text, suffix=".json"):
        """寫入案例定義或前置腳本；這裡只比對內容，不執行案例。"""
        file = self.root / "cases" / "linux" / (path.removesuffix(".sh") + suffix)
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def windows(self, *names, body="'本文'"):
        """寫入符合規則的 Windows 腳本與驗證腳本，以及實測的系統清單。"""
        shutil.copy(support.REPO / windows_scripts.PLATFORMS, self.root / windows_scripts.PLATFORMS)
        (self.root / "windows").mkdir(exist_ok=True)
        for name in names:
            param = "param([string]$Version = '')" if name in windows_scripts.ENTRIES else windows_scripts.ITEM_PARAM
            lines = ["# provision:summary 示範", "# provision:reboot no", param, *windows_scripts.STRICT]
            lines += [windows_scripts.COMMON_BEGIN, windows_scripts.COMMON_END, body]
            self.write(windows_scripts.script_path(name), "\n".join(lines) + "\n")
            verify = ["param([string]$Expect)", *windows_scripts.STRICT, "'state: a=b'"]
            self.write(windows_scripts.verify_path(name), "\n".join(verify) + "\n")

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8-sig" if path.endswith(".ps1") else "utf-8")

    def jobs(self, *pages):
        """HEAD 的 check runs，每個參數是一頁。"""
        for number, runs in enumerate(pages, 1):
            data = {"total_count": sum(map(len, pages)), "check_runs": runs}
            (self.gh / f"checks-{number}.json").write_text(json.dumps(data), encoding="utf-8")

    def commit(self, push=True):
        with contextlib.redirect_stdout(io.StringIO()):
            index.main(argparse.Namespace(), self.root)
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", "test")
        if push:
            self.git("push", "-q", "origin", "main")

    def releases(self, latest=None):
        """GitHub 上的發佈版；None 表示沒有發佈過。"""
        listed = [{"draft": False, "prerelease": False}] if latest else []
        (self.gh / "releases.json").write_text(json.dumps(listed), encoding="utf-8")
        (self.gh / "latest.json").write_text(json.dumps({"tag_name": f"v{latest}"}), encoding="utf-8")

    def publish(self, version):
        """把目前的 commit 當成已發佈的版本；tag 只存在於 origin。"""
        self.git("push", "-q", "origin", f"HEAD:refs/tags/v{version}")
        self.releases(version)

    def record(self, *paths, result=records.PASS, reason="", platforms=None):
        current = scripts.load(self.root)
        for path in paths:
            distro = path.split("/")[0]
            for platform in platforms or [p for p in scripts.supported_platforms(self.root) if p.startswith(distro)]:
                fingerprint = scripts.fingerprint(self.root, current, path)
                record = records.Record(
                    f"linux/{path}", "container", platform, result, reason, fingerprint, "sha256:0", records.now()
                )
                records.write(self.root, record)

    def record_windows(self, *names, result=records.PASS, reason="", platforms=WINDOWS):
        for name in names:
            fingerprint = windows_scripts.fingerprint(self.root, name)
            for platform in platforms:
                path = windows_scripts.script_path(name)
                record = records.Record(path, "vm", platform, result, reason, fingerprint, "0" * 64, records.now())
                records.write(self.root, record)

    def capture(self, function, args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = function(args, self.root)
        return code, out.getvalue().splitlines(), err.getvalue()

    def release(self, version, *breaking, dry_run=False):
        args = argparse.Namespace(version=version, breaking=list(breaking), dry_run=dry_run)
        result = self.capture(release.main, args)
        if result[0] != 0 or dry_run:
            self.assertFalse((self.gh / "create.args").exists(), "不應該發佈")
        return result

    def affected(self):
        code, out, err = self.capture(release.affected_main, argparse.Namespace())
        self.assertEqual((code, err), (0, ""))
        return out

    def ready(self, previous=None):
        """紀錄齊全；指定 previous 時，之後只有 a 改動。"""
        if previous:
            self.publish(previous)
            self.script(A, "echo changed")
        self.record(A, B, C, OTHER)
        self.commit()

    # 受影響的腳本

    def test_first_release_affects_everything(self):
        out = self.affected()
        self.assertEqual(out[0], "上一版：沒有")
        self.assertEqual(out[1:5], [f"有改動：{path}（新增）" for path in (OTHER, A, B, C)])
        self.assertEqual(out[5:], [f"受影響：{path}" for path in (OTHER, A, B, C)])

    def test_direct_and_indirect_callers_are_affected(self):
        """US3-1"""
        self.publish("1.2.0")
        self.assertEqual(self.affected(), ["上一版：1.2.0", "沒有受影響的腳本"])
        self.script(A, "echo changed")
        self.assertEqual(
            self.affected(), ["上一版：1.2.0", f"有改動：{A}（修改）"] + [f"受影響：{path}" for path in (A, B, C)]
        )

    def test_added_and_removed_scripts(self):
        self.publish("1.2.0")
        (self.root / "linux" / OTHER).unlink()
        self.script("ubuntu/d.sh", "echo d")
        self.assertEqual(
            self.affected()[1:],
            [f"有改動：{OTHER}（移除）", "有改動：ubuntu/d.sh（新增）", "受影響：ubuntu/d.sh"],
        )

    def test_shared_files(self):
        """入口影響全部腳本；下載整組的程式不影響任何腳本。"""
        self.publish("1.2.0")
        (self.root / "linux/lib/download.sh").write_text("# changed\n", encoding="utf-8")
        self.assertEqual(self.affected()[1:], ["沒有受影響的腳本"])
        with (self.root / "linux/run.sh").open("a", encoding="utf-8") as file:
            file.write("# changed\n")
        self.assertEqual(self.affected()[1:], [f"受影響：{path}" for path in (OTHER, A, B, C)])

    def test_previous_release_without_cases(self):
        """上一版沒有 cases/ 時視為沒有案例；案例只影響自己的腳本，不影響串接它的腳本。"""
        self.publish("1.2.0")
        self.case(A, "{}\n")
        self.assertEqual(self.affected(), ["上一版：1.2.0", f"受影響：{A}"])

    def test_previous_release_with_cases(self):
        self.case(A, "{}\n")
        self.case(A, "echo setup\n", ".setup.sh")
        self.case(OTHER, "{}\n")
        self.commit()
        self.publish("1.2.0")
        self.assertEqual(self.affected()[1:], ["沒有受影響的腳本"])
        self.case(A, "echo changed\n", ".setup.sh")
        self.assertEqual(self.affected()[1:], [f"受影響：{A}"])
        (self.root / "cases/linux/alpine/other.json").unlink()
        self.assertEqual(self.affected()[1:], [f"受影響：{OTHER}", f"受影響：{A}"])

    def test_previous_release_that_breaks_current_rules(self):
        """上一版不符合現在的規則時仍可比對。"""
        (self.root / "linux" / scripts.verify_path(A)).unlink()
        (self.root / "linux" / OTHER).write_text("echo\n", encoding="utf-8")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "old")
        self.publish("1.2.0")
        self.script(A, "echo a")
        self.script(OTHER, "echo other")
        self.assertEqual(
            self.affected()[1:], [f"有改動：{OTHER}（修改）", f"受影響：{OTHER}", f"受影響：{A}"]
        )

    def test_previous_release_without_windows(self):
        """上一版沒有 windows/ 時全部視為新增，Linux 的結果不變。"""
        self.publish("1.2.0")
        self.windows("tls", "provision")
        self.assertEqual(
            self.affected(),
            ["上一版：1.2.0"]
            + [f"有改動：{path}（新增）" for path in (PROVISION, TLS)]
            + [f"受影響：{path}" for path in (PROVISION, TLS)],
        )
        self.script(OTHER, "echo changed")
        self.assertEqual(
            self.affected()[1:],
            [f"有改動：{OTHER}（修改）"]
            + [f"有改動：{path}（新增）" for path in (PROVISION, TLS)]
            + [f"受影響：{path}" for path in (OTHER, PROVISION, TLS)],
        )

    def test_first_release_affects_windows(self):
        self.windows("tls")
        out = self.affected()
        self.assertEqual(out[1:6], [f"有改動：{path}（新增）" for path in (OTHER, A, B, C, TLS)])
        self.assertEqual(out[6:], [f"受影響：{path}" for path in (OTHER, A, B, C, TLS)])

    def test_changed_windows_scripts(self):
        """整批入口與選單的指紋包含全部項目；案例只影響自己的腳本。"""
        self.windows("menu", "openssh", "provision", "tls")
        self.write("cases/windows/tls.json", "{}\n")
        self.commit()
        self.publish("1.2.0")
        self.assertEqual(self.affected()[1:], ["沒有受影響的腳本"])

        self.write("cases/windows/tls.json", '{"changed": true}\n')
        self.assertEqual(self.affected()[1:], [f"受影響：{TLS}"])
        self.write("cases/windows/tls.json", "{}\n")

        self.windows("tls", body="'改過'")
        self.assertEqual(
            self.affected()[1:], [f"有改動：{TLS}（修改）"] + [f"受影響：{path}" for path in (MENU, PROVISION, TLS)]
        )
        self.windows("tls")

        for path in (OPENSSH, "windows/openssh.verify.ps1"):
            (self.root / path).unlink()
        self.assertEqual(
            self.affected()[1:], [f"有改動：{OPENSSH}（移除）", f"受影響：{MENU}", f"受影響：{PROVISION}"]
        )

    def test_previous_windows_that_breaks_current_rules(self):
        """上一版的檔頭不合格、沒有驗證腳本時仍可比對。"""
        self.windows("openssh")
        self.write(TLS, "'舊的格式'\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "old")
        self.publish("1.2.0")
        self.windows("tls")
        self.assertEqual(self.affected()[1:], [f"有改動：{TLS}（修改）", f"受影響：{TLS}"])

    def test_unknown_previous_release(self):
        """無法得知上一版時失敗，不當成第一次發佈。"""
        self.ready()
        for name, change in {
            "無法連線": lambda: (self.gh / "offline").touch(),
            "不是 JSON": lambda: (self.gh / "releases.json").write_text("<html>", encoding="utf-8"),
            "tag 格式": lambda: self.releases("next"),
            "origin 沒有 tag": lambda: self.releases("1.0.0"),
        }.items():
            with self.subTest(name):
                self.releases()
                (self.gh / "offline").unlink(missing_ok=True)
                change()
                code, _, err = self.release("2.0.0")
                self.assertEqual(code, 1)
                self.assertTrue(err.startswith("錯誤："), err)
                self.assertEqual(self.capture(release.affected_main, argparse.Namespace())[0], 1)

    def test_drafts_are_not_releases(self):
        listed = [{"draft": True, "prerelease": False}, {"draft": False, "prerelease": True}]
        (self.gh / "releases.json").write_text(json.dumps(listed), encoding="utf-8")
        self.assertIsNone(release.previous_version(self.root))

    # 核對

    def test_version_rules(self):
        """US3-7、US3-8、FR-023"""
        for previous, version, breaking, accepted in (
            ("1.2.0", "1.3.0", ["改名"], False),
            ("1.2.0", "2.0.0", ["改名"], True),
            ("1.2.0", "1.3.0", [], True),
            ("1.2.0", "1.10.0", [], True),
            ("1.2.0", "1.2.0", [], False),
            ("1.2.0", "1.1.9", [], False),
            ("1.10.0", "1.9.0", [], False),
            ("0.2.0", "0.3.0", ["改名"], True),
            ("0.2.0", "1.0.0", [], True),
            (None, "0.1.0", ["改名"], True),
            (None, "0.1.0", [" "], False),
        ):
            with self.subTest(previous=previous, version=version, breaking=breaking):
                self.assertEqual(release._version_problems(self.root, version, previous, breaking) == [], accepted)

    def test_rejected_versions(self):
        self.ready("1.2.0")
        for version, breaking, text in (
            ("1.3.0", ["改名"], "主版號"),
            ("1.2.0", [], "必須大於上一版 1.2.0"),
            ("1.1.0", [], "必須大於上一版 1.2.0"),
            ("v1.3.0", [], "X.Y.Z"),
            ("1.3", [], "X.Y.Z"),
            ("1.03.0", [], "X.Y.Z"),
            ("1.3.0-rc1", [], "X.Y.Z"),
        ):
            with self.subTest(version):
                code, out, _ = self.release(version, *breaking)
                self.assertEqual(code, 1)
                self.assertIn(text, "\n".join(out))

    def test_existing_tag(self):
        self.ready("1.2.0")
        self.git("push", "-q", "origin", "HEAD:refs/tags/v1.3.0")
        self.assertEqual(self.release("1.3.0")[:2], (1, ["tag v1.3.0 已經存在"]))

    def test_working_tree(self):
        self.ready()
        self.commit(push=False)
        (self.root / "notes.txt").touch()
        self.assertEqual(
            self.release("0.1.0")[:2], (1, ["工作目錄有未提交的改動", "HEAD 不等於 origin/main"])
        )

    def test_offline_check_fails(self):
        """US3-6"""
        self.ready()
        self.check.return_value = [
            scripts.Problem("linux/ubuntu/a.sh", "format", "格式不符"),
            scripts.Problem("linux/ubuntu/b.sh", "lint", "SC2086"),
        ]
        self.assertEqual(
            self.release("0.1.0")[:2],
            (1, ["linux/ubuntu/a.sh: format: 格式不符", "linux/ubuntu/b.sh: lint: SC2086"]),
        )
        self.check.assert_called_once_with(self.root)
        self.assertFalse((self.gh / "checks.log").exists(), "離線檢查失敗時不應該查詢 GitHub Actions")

    def test_github_actions_jobs(self):
        """FR-020：check 與 windows 都要成功；沒有 Windows 腳本也適用，且在核對紀錄之前。"""
        good, prefix = check_run("check"), "GitHub Actions 工作沒有成功："
        for name, runs, expected in (
            ("都沒有", [], ["check（沒有執行）", "windows（沒有執行）"]),
            ("缺少一個", [good], ["windows（沒有執行）"]),
            ("執行中", [good, check_run("windows", "in_progress", None)], ["windows（in_progress）"]),
            ("失敗", [check_run("check", conclusion="failure"), check_run("windows")], ["check（completed、failure）"]),
            ("略過", [good, check_run("windows", conclusion="skipped")], ["windows（completed、skipped）"]),
            ("其他 app", [good, check_run("windows", app="other")], ["windows（沒有執行）"]),
            ("沒有 app", [good, check_run("windows", app=None)], ["windows（沒有執行）"]),
            (
                "同名有一筆失敗",
                [good, check_run("windows"), check_run("windows", conclusion="cancelled")],
                ["windows（completed、cancelled）"],
            ),
        ):
            for dry_run in (False, True):
                with self.subTest(name, dry_run=dry_run):
                    self.jobs(runs)
                    # 沒有任何紀錄，但只列出工作的問題
                    result = self.release("0.1.0", dry_run=dry_run)
                    self.assertEqual(result[:2], (1, [prefix + text for text in expected]))

    def test_other_check_runs_are_ignored(self):
        self.ready()
        others = [check_run("windows", conclusion="failure", app="other"), check_run("lint", conclusion="failure")]
        self.jobs([check_run("check"), check_run("windows"), *others])
        self.assertEqual(self.release("0.1.0", dry_run=True)[0], 0)

    def test_check_runs_pages(self):
        """超過一頁時全部取得，且查詢的是 HEAD。"""
        self.ready()
        first = [check_run("windows")] + [check_run("other")] * 99
        self.jobs(first, [check_run("check")])
        self.assertEqual(self.release("0.1.0", dry_run=True)[0], 0)
        url = f"repos/flysangel/provision/commits/{self.git('rev-parse', 'HEAD')}/check-runs"
        self.assertEqual(
            (self.gh / "checks.log").read_text(encoding="utf-8").splitlines(),
            [f"{url}?per_page=100&filter=latest&page={page}" for page in (1, 2)],
        )
        self.jobs(first, [check_run("check"), check_run("windows", conclusion="failure")])
        self.assertEqual(
            self.release("0.1.0")[:2], (1, ["GitHub Actions 工作沒有成功：windows（completed、failure）"])
        )

    def test_unexpected_check_runs(self):
        """回應格式不符時拒絕，不當成成功。"""
        self.ready()
        for text in (
            "<html>",
            "[]",
            "{}",
            '{"check_runs": []}',
            '{"total_count": 0}',
            '{"total_count": 1, "check_runs": null}',
            '{"total_count": 1, "check_runs": []}',
            '{"total_count": 1, "check_runs": ["check"]}',
            '{"total_count": 1, "check_runs": [{"name": "check"}]}',
            '{"total_count": 1, "check_runs": [{"name": "check", "app": {"slug": "github-actions"}}]}',
        ):
            with self.subTest(text):
                (self.gh / "checks-1.json").write_text(text, encoding="utf-8")
                code, out, err = self.release("0.1.0")
                self.assertEqual((code, out), (1, []))
                self.assertIn("錯誤：無法得知 GitHub Actions 的結果", err)

    def test_missing_windows_records(self):
        """US4-3：受影響的 Windows 腳本在每個系統都要有有效的通過紀錄。"""
        self.windows("openssh", "provision", "tls")
        self.record_windows("openssh", "provision")
        self.record_windows("tls", platforms=WINDOWS[:1])
        self.record_windows("tls", result=records.FAIL, reason=records.TIMEOUT, platforms=WINDOWS[1:2])
        self.ready()
        missing = [
            f"缺少紀錄：{TLS} vm {WINDOWS[1]}（結果為失敗）",
            f"缺少紀錄：{TLS} vm {WINDOWS[2]}（沒有紀錄）",
            f"缺少紀錄：{TLS} vm {WINDOWS[3]}（沒有紀錄）",
        ]
        self.assertEqual(self.release("0.1.0")[:2], (1, missing))
        # Linux 的問題列在前面，格式不變
        self.record(OTHER, result=records.FAIL, reason=records.TIMEOUT)
        self.commit()
        self.assertEqual(
            self.release("0.1.0")[:2], (1, [f"缺少紀錄：{OTHER} container alpine-3.25（結果為失敗）", *missing])
        )

    def test_windows_changed_after_test(self):
        """實測後修改項目，整批入口的紀錄也失效；沒有受影響的腳本不需要紀錄。"""
        self.windows("openssh", "provision", "tls")
        self.commit()
        self.publish("1.2.0")
        self.record_windows("provision", "tls")
        self.windows("tls", body="'改過'")
        self.commit()
        self.assertEqual(
            self.release("1.3.0")[:2],
            (1, [f"缺少紀錄：{path} vm {platform}（內容已改變）" for path in (PROVISION, TLS) for platform in WINDOWS]),
        )
        self.record_windows("provision", "tls")
        self.commit()
        self.assertEqual(self.release("1.3.0", dry_run=True)[0], 0)

    def test_missing_records(self):
        """US3-2：列出缺少的腳本、環境與系統版本。"""
        self.record(OTHER, A, B)
        self.record(C, platforms=UBUNTU[:1])
        self.commit()
        self.assertEqual(
            self.release("0.1.0")[:2],
            (1, [f"缺少紀錄：{C} container {platform}（沒有紀錄）" for platform in UBUNTU[1:]]),
        )

    def test_changed_after_test(self):
        """US3-3：實測後又修改，串接它的腳本也失效。"""
        self.ready("1.2.0")
        self.script(B, "provision_run ubuntu/a.sh\necho changed")
        self.commit()
        self.assertEqual(
            self.release("1.3.0")[:2],
            (1, [f"缺少紀錄：{path} container {platform}（內容已改變）" for path in (B, C) for platform in UBUNTU]),
        )

    def test_case_changed_after_test(self):
        """US5-3、US5-4：實測後修改案例定義，只有該腳本的紀錄失效。"""
        self.case(A, "{}\n")
        self.case(OTHER, "{}\n")
        self.ready()
        self.case(A, '{"changed": true}\n')
        self.commit()
        # 第一次發佈會核對全部腳本，沒有列出的就是紀錄仍有效
        self.assertEqual(
            self.release("0.1.0")[:2],
            (1, [f"缺少紀錄：{A} container {platform}（內容已改變）" for platform in UBUNTU]),
        )

    def test_skipped_and_failed_records(self):
        """US3-4"""
        self.ready()
        self.record(A, result=records.SKIP, reason=records.NOT_DECLARED, platforms=UBUNTU[:1])
        self.record(B, result=records.FAIL, reason=records.TIMEOUT, platforms=UBUNTU[1:2])
        self.commit()
        self.assertEqual(
            self.release("0.1.0")[:2],
            (
                1,
                [
                    f"缺少紀錄：{A} container ubuntu-22.04（結果為略過）",
                    f"缺少紀錄：{B} container ubuntu-24.04（結果為失敗）",
                ],
            ),
        )

    def test_unaffected_scripts_need_no_record(self):
        self.publish("1.2.0")
        self.script(OTHER, "echo changed")
        self.record(OTHER)
        self.commit()
        self.assertEqual(self.release("1.2.1", dry_run=True)[0], 0)

    # 發佈

    def test_publish(self):
        """US3-5：說明列出改動、不相容之處與支援的系統版本，附件是入口與校驗碼。"""
        self.ready("1.2.0")
        (self.root / ".git" / "info" / "exclude").write_text("ignored.sh\n", encoding="utf-8")
        self.script("ubuntu/ignored.sh", "echo ignored")
        (self.root / "linux/ubuntu/ignored.verify.sh").unlink()
        # 沒有納入版本控制的檔案不會出現在附件
        tracked = {path: script for path, script in scripts.load(self.root).items() if "ignored" not in path}
        with mock.patch.object(scripts, "load", return_value=tracked):
            code, out, err = self.release("2.0.0", "a 改名", "移除\n舊參數")
        self.assertEqual((code, err, out[-1]), (0, "", "已發佈 v2.0.0"))

        args = (self.gh / "create.args").read_text(encoding="utf-8").splitlines()
        self.assertEqual(args[:3], ["release", "create", "v2.0.0"])
        self.assertEqual(args[args.index("--repo") + 1], "flysangel/provision")
        self.assertEqual(args[args.index("--target") + 1], self.git("rev-parse", "HEAD"))
        self.assertIn("--latest", args)

        entry = (self.gh / "published-run.sh").read_bytes()
        self.assertEqual(entry, (self.root / "linux/run.sh").read_bytes())
        sums = (self.gh / "published-SHA256SUMS").read_text(encoding="utf-8")
        self.assertIn(f"{hashlib.sha256(entry).hexdigest()}  linux/run.sh\n", sums)
        self.assertIn("  linux/ubuntu/index.tsv\n", sums)
        self.assertNotIn("ignored", sums)
        self.assertNotIn(".verify.sh", sums)

        self.assertEqual(
            (self.gh / "published-notes.md").read_text(encoding="utf-8"),
            f"## 有改動的腳本\n\n- `{A}`（修改）\n\n"
            f"## 因串接、共用檔案或案例定義而受影響的腳本\n\n- `{B}`\n- `{C}`\n\n"
            "## 不相容之處\n\n- a 改名\n- 移除 舊參數\n\n"
            "## 支援的系統版本（x86-64）\n\n- Alpine 3.25\n- Ubuntu 22.04、24.04、26.04\n",
        )

    def test_publish_windows(self):
        """US4-6：附件、校驗碼與說明包含 Windows。"""
        self.windows("provision", "tls")
        for path in (windows_scripts.FLAGS, windows_scripts.MENU):
            self.write(path, "{}\n")
        self.write(windows_scripts.COMMON, "# 共用\n")
        self.record_windows("provision", "tls")
        self.ready("1.2.0")
        code, _, err = self.release("1.3.0")
        self.assertEqual((code, err), (0, ""))

        args = (self.gh / "create.args").read_text(encoding="utf-8").splitlines()
        assets = [Path(arg).name for arg in args[args.index("--latest") + 1 :]]
        self.assertEqual(assets, ["run.sh", "SHA256SUMS", "provision.ps1", "tls.ps1"])
        self.assertEqual((self.gh / "published-tls.ps1").read_bytes(), (self.root / TLS).read_bytes())

        sums = (self.gh / "published-SHA256SUMS").read_text(encoding="utf-8")
        linux = scripts.manifest(self.root)
        self.assertTrue(sums.startswith(linux))
        self.assertEqual(
            [line.split("  ")[1] for line in sums.removeprefix(linux).splitlines()],
            [windows_scripts.FLAGS, windows_scripts.MENU, PROVISION, TLS],
        )
        self.assertIn(f"{hashlib.sha256((self.root / TLS).read_bytes()).hexdigest()}  {TLS}\n", sums)

        text = (self.gh / "published-notes.md").read_text(encoding="utf-8")
        self.assertIn(f"- `{A}`（修改）\n- `{PROVISION}`（新增）\n- `{TLS}`（新增）\n", text)
        self.assertTrue(
            text.endswith(
                "## 支援的系統版本（x86-64）\n\n- Alpine 3.25\n- Ubuntu 22.04、24.04、26.04\n"
                "- Windows Server 2022：實測版次為 Standard（桌面體驗）\n"
                "- Windows Server 2025：實測版次為 Standard（桌面體驗）\n"
                "- Windows 10 22H2：實測版次為 Enterprise\n"
                "- Windows 11 24H2：實測版次為 Enterprise\n\n"
                "每個 Windows 版本只以列出的版次（評估版映像）實測，其他支援的版次沒有逐一實測。\n"
            ),
            text,
        )

    def test_publish_with_changed_case(self):
        """只有案例定義改變的腳本列為受影響；案例不列入校驗碼。"""
        self.case(A, "{}\n")
        self.commit()
        self.publish("1.2.0")
        self.case(A, '{"changed": true}\n')
        self.record(A)
        self.commit()
        code, _, err = self.release("1.2.1")
        self.assertEqual((code, err), (0, ""))
        text = (self.gh / "published-notes.md").read_text(encoding="utf-8")
        self.assertIn("## 有改動的腳本\n\n沒有。\n", text)
        self.assertIn(f"## 因串接、共用檔案或案例定義而受影響的腳本\n\n- `{A}`\n\n", text)
        self.assertNotIn("cases/", (self.gh / "published-SHA256SUMS").read_text(encoding="utf-8"))

    def test_dry_run(self):
        self.ready()
        code, out, _ = self.release("0.1.0", dry_run=True)
        self.assertEqual(code, 0)
        self.assertEqual(out[0], "核對通過：0.1.0（上一版：沒有）")
        self.assertIn("- Alpine 3.25", out)
        self.assertIn("沒有。", out)
        self.assertEqual(out[-1], "只核對，沒有發佈")


if __name__ == "__main__":
    unittest.main()
