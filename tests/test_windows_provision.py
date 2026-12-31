"""整批入口 windows/provision.ps1：順序、旗標、-Only、結果清單、結束碼與下載整包。

項目是只寫紀錄檔的替身，不改動系統。舊複本的共用案例由 tests/test_windows_set_refresh.py 執行。
"""

import hashlib
import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support, windows_support
from tools import windows_cases, windows_scripts

VERSION = "1.0.0"
PACKAGE = "provision-windows"
ITEMS = ("one", "two", "three")


def provision_text(variables: dict[str, str]) -> str:
    text = (support.REPO / windows_scripts.script_path("provision")).read_bytes().decode()
    return windows_support.embed_common(text, variables)


def item_text(name: str, variables: dict[str, str], end: str = "Complete-ProvisionItem '成功' '已執行'") -> str:
    """把名稱、動作與版本寫入 TEST_LOG，再執行 end。"""
    return windows_support.script(
        "Invoke-ProvisionMain {\n"
        f"    $run = Initialize-ProvisionRun -Name '{name}' -Version $script:Version -Arguments @($script:Action)\n"
        f'    [IO.File]::AppendAllText($env:TEST_LOG, "{name} $($script:Action) $($run.Version)`n")\n'
        f"    {end}\n"
        "}\n",
        variables=variables,
    )


def menu_text(platforms: dict[str, list[str]]) -> str:
    entries = [{"name": name, "summary": "示範", "platforms": supported} for name, supported in platforms.items()]
    return json.dumps(entries, ensure_ascii=False)


def manifest(files: dict[str, bytes]) -> str:
    return "".join(f"{hashlib.sha256(content).hexdigest()}  {name}\n" for name, content in files.items())


@windows_support.powershell_only
class ProvisionTest(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.log = self.directory / "log.txt"
        self.work = self.directory / "work"
        self.work.mkdir()
        self.server = self.enterContext(windows_support.WindowsReleaseServer())
        key = self.enterContext(windows_support.temporary_key(windows_support.SUPPORTED_SYSTEM))
        self.variables = {
            windows_support.SYSTEM_KEY: key,
            windows_support.STATE_KEY: rf"{key}\state",
            windows_support.STATE_DIRECTORY: str(self.directory / "provision" / "state"),
        }
        self.files = {
            "provision.ps1": provision_text(self.variables),
            "menu.json": menu_text({name: [windows_support.PLATFORM] for name in ITEMS}),
            "flags.json": json.dumps({name: True for name in ITEMS}),
        } | {f"{name}.ps1": item_text(name, self.variables) for name in ITEMS}

    def _item(self, name: str, end: str) -> None:
        self.files[f"{name}.ps1"] = item_text(name, self.variables, end)

    def _run(self, *args: str, file: Path | None = None, offline: bool = False, env: dict[str, str] | None = None):
        """預設只取得 provision.ps1 一個檔案，由目前的 self.files 發佈 VERSION。"""
        self.log.unlink(missing_ok=True)
        if file is None:
            self.server.publish(VERSION, self.files)
            file = self.directory / "provision.ps1"
            file.write_bytes(self.files["provision.ps1"].encode())
        return windows_support.run_script(
            file,
            list(args),
            server=None if offline else self.server,
            env={"TEST_LOG": str(self.log)} | (env or {}),
            cwd=self.work,
        )

    def _check(
        self, process: subprocess.CompletedProcess, code: int, ran: list[str], summary: list[str] | None = None
    ) -> None:
        """核對結束碼、實際執行的項目與結尾的清單；ran 的元素是「名稱 動作」。"""
        detail = f"結束碼：{process.returncode}\nstdout:\n{process.stdout}\nstderr:\n{process.stderr}"
        self.assertEqual(process.returncode, code, detail)
        log = self.log.read_text(encoding="utf-8").splitlines() if self.log.exists() else []
        self.assertEqual(log, [f"{line} {VERSION}" for line in ran], detail)
        names = "|".join((*ITEMS, "other"))
        self.assertEqual(re.findall(rf"^(?:{names})：.*$", process.stdout, re.MULTILINE), summary or [], detail)

    # ---- 整批執行 ----

    def test_order(self) -> None:
        """套用依選單順序，還原相反；整批只印一次版本。"""
        process = self._run("apply")
        self._check(process, 0, ["one apply", "two apply", "three apply"], ["one：成功", "two：成功", "three：成功"])
        self.assertEqual(process.stdout.count("版本："), 1, process.stdout)
        self.assertIn(f"provision 版本：{VERSION}（自動選）", process.stdout)
        process = self._run("restore")
        self._check(
            process, 0, ["three restore", "two restore", "one restore"], ["three：成功", "two：成功", "one：成功"]
        )

    def test_flag_off(self) -> None:
        self.files["flags.json"] = json.dumps({"one": True, "two": False, "three": True})
        off = "two：略過（旗標關閉）"
        self._check(self._run("apply"), 0, ["one apply", "three apply"], ["one：成功", off, "three：成功"])
        self._check(self._run("restore"), 0, ["three restore", "one restore"], ["three：成功", off, "one：成功"])

    def test_failure_does_not_stop_others(self) -> None:
        """每一種失敗都列出原因，其他項目仍執行，整體是 1。"""
        failures = {
            "Stop-Provision 1 '示範的原因'": "示範的原因",
            "Stop-Provision 4 '示範的原因'": "示範的原因",
            "exit 0": "沒有回報結果，結束碼為 0",
            "exit 9": "沒有回報結果，結束碼為 9",
            "Complete-ProvisionItem '成功' '已執行'; Stop-Provision 6": "結束碼為 6",
        }
        for end, reason in failures.items():
            with self.subTest(end):
                self._item("two", end)
                self._check(
                    self._run("apply"),
                    1,
                    ["one apply", "two apply", "three apply"],
                    ["one：成功", f"two：失敗（{reason}）", "three：成功"],
                )

    def test_skipped_item(self) -> None:
        self._item("one", "Complete-ProvisionItem '略過' '已經是預期狀態'")
        self._check(
            self._run("apply", "-Only", "one"), 0, ["one apply"], ["one：略過（已經是預期狀態）"]
        )

    def test_only(self) -> None:
        """不看旗標，順序仍依選單；可以是一個字串或陣列。"""
        self.files["flags.json"] = "不是 JSON"
        expected = (0, ["one apply", "three apply"], ["one：成功", "three：成功"])
        self._check(self._run("apply", "-Only", "three, one,three"), *expected)
        wrapper = self.directory / "wrapper.ps1"
        wrapper.write_bytes(
            f"{windows_support.BOM}& (Join-Path $PSScriptRoot 'provision.ps1') apply -Only three, one\n"
            "exit $LASTEXITCODE\n".encode()
        )
        self._check(self._run(file=wrapper), *expected)

    def test_usage_errors(self) -> None:
        """參數錯誤在連線之前就以 2 停止。"""
        for args in (
            [],
            ["bogus"],
            ["apply", "-Only", ""],
            ["apply", "-Only", " , "],
            ["apply", "-Force"],
            ["download", "-Only", "one"],
        ):
            with self.subTest(args):
                process = self._run(*args)
                self._check(process, 2, [])
                self.assertTrue(process.stderr.startswith("錯誤："), process.stderr)
        self.assertEqual(self.server.requests, [])

    def test_unknown_item(self) -> None:
        process = self._run("apply", "-Only", "one,bogus")
        self._check(process, 2, [])
        self.assertIn("不認得的項目：bogus", process.stderr)

    def test_invalid_flags(self) -> None:
        good = {name: True for name in ITEMS}
        rows = {
            "one 不是 true 或 false": good | {"one": "true"},
            "多出 four": good | {"four": False},
            "缺少 three": {"one": True, "two": True},
            "必須是物件": [True],
        }
        for reason, flags in rows.items():
            with self.subTest(reason):
                self.files["flags.json"] = json.dumps(flags)
                process = self._run("apply")
                self._check(process, 1, [])
                self.assertIn(reason, process.stderr)

    def test_other_platform(self) -> None:
        """不適用這個系統的項目略過，指定 -Only 時也相同。"""
        self.files["menu.json"] = menu_text({"other": ["windows-10-22h2"], "one": [windows_support.PLATFORM]})
        self.files["flags.json"] = json.dumps({"other": True, "one": True})
        self.files["other.ps1"] = item_text("other", self.variables)
        skipped = f"other：略過（不適用於 {windows_support.PLATFORM}）"
        self._check(self._run("apply"), 0, ["one apply"], [skipped, "one：成功"])
        self._check(self._run("apply", "-Only", "other"), 0, [], [skipped])

    def test_download_before_first_item(self) -> None:
        """任何一項無法取得或校驗碼不符時，一項都不執行。"""
        for change in ("remove", "tamper"):
            with self.subTest(change):
                self.server.publish(VERSION, self.files)
                file = self.directory / "provision.ps1"
                file.write_bytes(self.files["provision.ps1"].encode())
                if change == "remove":
                    self.server.remove(VERSION, "three.ps1")
                else:
                    self.server.tamper(VERSION, "three.ps1", "'x'\n")
                self._check(self._run("apply", file=file), 4, [])

    def test_older_version(self) -> None:
        """指定舊版時，由舊版的 provision.ps1 執行舊版的項目，參數不變；提醒只印一次。"""
        self._notice_item("one")
        old = self.files | {"provision.ps1": self.files["provision.ps1"] + "# 舊版\n"}
        self.server.publish(VERSION, old)
        self.server.publish("2.0.0", self.files)
        file = self.directory / "provision.ps1"
        file.write_bytes(self.files["provision.ps1"].encode())
        process = self._run("restore", "-Only", "one,two", "-Version", VERSION, file=file)
        self._check(process, 0, ["two restore", "one restore"], ["two：成功", "one：成功"])
        self.assertEqual(process.stdout.count("版本："), 1, process.stdout)
        self.assertIn(f"provision 版本：{VERSION}（指定）", process.stdout)
        self.assertEqual(process.stdout.count("提醒：one"), 1, process.stdout)

    def test_own_result_file(self) -> None:
        """整批自己也能回報結果，不受項目的結果影響。"""
        result = self.directory / "result.json"
        env = {"PROVISION_RESULT_FILE": str(result)}
        self.assertEqual(self._run("apply", env=env).returncode, 0)
        self.assertEqual(json.loads(result.read_text(encoding="utf-8"))["result"], "成功")
        self._item("one", "Stop-Provision 1 '示範的原因'")
        self.assertEqual(self._run("apply", env=env).returncode, 1)
        self.assertEqual(
            json.loads(result.read_text(encoding="utf-8")), {"result": "失敗", "reason": "1 個項目失敗"}
        )

    # ---- 結尾的提醒 ----

    def _notice_item(self, name: str, end: str = "Complete-ProvisionItem '成功' '已執行'") -> None:
        """寫入一則提醒到 PROVISION_NOTICE_FILE，再執行 end。"""
        self._item(name, f'[IO.File]::AppendAllText($env:PROVISION_NOTICE_FILE, "提醒：{name}`n"); {end}')

    def _run_merged(self, *args: str) -> subprocess.CompletedProcess:
        """stderr 併入 stdout，才能核對兩者的先後。"""
        run = subprocess.run

        def merged(command: list[str], **options):
            del options["capture_output"]
            return run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **options)

        with mock.patch.object(subprocess, "run", merged):
            return self._run(*args)

    def test_notices_are_last(self) -> None:
        """依執行順序印在結果清單之後；失敗的項目寫的提醒也要印出。"""
        for name in ITEMS:
            self._notice_item(name)
        summary = ["one：成功", "two：成功", "three：成功"]
        process = self._run("apply")
        self._check(process, 0, ["one apply", "two apply", "three apply"], summary)
        self.assertEqual(
            process.stdout.splitlines()[-4:], ["成功：整批套用完成", "提醒：one", "提醒：two", "提醒：three"]
        )
        process = self._run("restore")
        self.assertEqual(process.stdout.splitlines()[-3:], ["提醒：three", "提醒：two", "提醒：one"], process.stdout)

    def test_notices_after_error(self) -> None:
        for name in ITEMS:
            self._notice_item(name)
        self._notice_item("two", "Stop-Provision 1 '示範的原因'")
        process = self._run_merged("apply")
        self.assertEqual(process.returncode, 1, process.stdout)
        self.assertEqual(
            process.stdout.splitlines()[-4:],
            ["錯誤：1 個項目失敗", "提醒：one", "提醒：two", "提醒：three"],
            process.stdout,
        )

    def test_no_notices(self) -> None:
        """沒有提醒檔，或內容是空的，都不多輸出。"""
        for end in ("", '[IO.File]::AppendAllText($env:PROVISION_NOTICE_FILE, "`n"); '):
            with self.subTest(end):
                self._item("two", f"{end}Complete-ProvisionItem '成功' '已執行'")
                process = self._run("apply")
                self.assertEqual(process.returncode, 0, process.stderr)
                self.assertEqual(
                    process.stdout.splitlines()[-4:],
                    ["one：成功", "two：成功", "three：成功", "成功：整批套用完成"],
                    process.stdout,
                )

    def test_callers_notice_file_is_not_used(self) -> None:
        self._notice_item("one")
        caller = self.directory / "caller.txt"
        process = self._run("apply", "-Only", "one", env={"PROVISION_NOTICE_FILE": str(caller)})
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(process.stdout.splitlines()[-1], "提醒：one", process.stdout)
        self.assertFalse(caller.exists())

    def test_unreadable_notice_only_warns(self) -> None:
        self._item(
            "one",
            "[IO.File]::WriteAllBytes($env:PROVISION_NOTICE_FILE, [byte[]](0x80, 0x80)); "
            "Complete-ProvisionItem '成功' '已執行'",
        )
        process = self._run("apply", "-Only", "one")
        self._check(process, 0, ["one apply"], ["one：成功"])
        self.assertIn("警告：無法讀取提醒：", process.stdout)

    # ---- 下載整包 ----

    def _tree(self) -> dict[str, bytes]:
        """目前目錄的全部檔案；也能發現留下的暫存資料夾。"""
        return {f.relative_to(self.work).as_posix(): f.read_bytes() for f in self.work.rglob("*") if f.is_file()}

    def test_download(self) -> None:
        """整包的內容、清單的格式，以及不連線就能執行。"""
        process = self._run("download")
        self._check(process, 0, [])
        self.assertIn(f"成功：已下載 {len(self.files)} 個檔案到 {PACKAGE}", process.stdout)
        content = {name: self.files[name].encode() for name in sorted(self.files)}
        content["VERSION"] = f"{VERSION}\n自動選\n".encode()
        content["SHA256SUMS"] = manifest(content).encode()
        self.assertEqual(self._tree(), {f"{PACKAGE}/{name}": data for name, data in content.items()})
        self.assertEqual([path.name for path in self.work.iterdir()], [PACKAGE])

        file = self.work / PACKAGE / "provision.ps1"
        process = self._run("apply", "-Only", "two", file=file, offline=True)
        self._check(process, 0, ["two apply"], ["two：成功"])
        self.assertEqual(process.stdout.count("版本："), 1, process.stdout)

        # 修改旗標後仍可執行，但再次下載會停止並列出它
        flags = self.work / PACKAGE / "flags.json"
        flags.write_text(json.dumps({"one": False, "two": True, "three": False}), encoding="utf-8")
        off = "略過（旗標關閉）"
        self._check(
            self._run("apply", file=file, offline=True), 0, ["two apply"], [f"one：{off}", "two：成功", f"three：{off}"]
        )
        before = self._tree()
        process = self._run("download")
        self._check(process, 5, [])
        self.assertEqual(
            process.stderr.splitlines(),
            [f"錯誤：{PACKAGE} 有修改過或多出的檔案，加上 -Force 才會覆蓋：", "  修改：flags.json"],
        )
        self.assertEqual(self._tree(), before)
        self._check(self._run("download", "-Force"), 0, [])
        self.assertEqual(self._tree(), {f"{PACKAGE}/{name}": data for name, data in content.items()})

    def test_target_is_a_file(self) -> None:
        target = self.work / PACKAGE
        target.write_bytes(b"mine")
        self._check(self._run("download"), 5, [])
        self.assertEqual(self._tree(), {PACKAGE: b"mine"})
        self._check(self._run("download", "-Force"), 0, [])
        self.assertTrue(target.is_dir())

    def test_links_are_not_followed(self) -> None:
        """整包內的連結是多出的檔案；覆蓋時不刪除它指向的內容。整包本身是連結時停止。"""
        import _winapi

        outside = self.directory / "outside"
        outside.mkdir()
        (outside / "mine.txt").write_bytes(b"mine")
        self._check(self._run("download"), 0, [])
        _winapi.CreateJunction(str(outside), str(self.work / PACKAGE / "link"))
        process = self._run("download")
        self._check(process, 5, [])
        self.assertEqual(process.stderr.splitlines()[1:], ["  多出：link"])
        self._check(self._run("download", "-Force"), 0, [])
        self.assertEqual((outside / "mine.txt").read_bytes(), b"mine")
        self.assertFalse((self.work / PACKAGE / "link").exists())

        other = self.directory / "other"
        (self.work / PACKAGE).rename(other)
        _winapi.CreateJunction(str(other), str(self.work / PACKAGE))
        self._check(self._run("download"), 5, [])

    def test_changed_while_downloading(self) -> None:
        """下載期間舊複本被修改時停止，不覆蓋。"""
        self._check(self._run("download"), 0, [])
        notes = self.work / PACKAGE / "notes.txt"

        def change(path: str) -> None:
            if path.startswith("/raw/"):
                notes.write_bytes(b"mine")

        self.server.on_request = change
        process = self._run("download")
        self._check(process, 5, [])
        self.assertEqual(process.stderr.splitlines()[1:], ["  多出：notes.txt"])
        self.assertEqual(notes.read_bytes(), b"mine")
        self.assertEqual([path.name for path in self.work.iterdir()], [PACKAGE])


class ProvisionFilesTest(unittest.TestCase):
    """不需要 Windows 的結構檢查。"""

    def test_header(self) -> None:
        scripts, problems = windows_scripts.scan(support.REPO)
        self.assertEqual([str(p) for p in problems if "windows/provision." in str(p)], [])
        self.assertIn("provision", scripts)
        self.assertFalse(scripts["provision"].reboot)

    def test_encoding(self) -> None:
        """只有一個 BOM，換行是 LF。"""
        files = [
            support.REPO / windows_scripts.script_path("provision"),
            support.REPO / windows_scripts.verify_path("provision"),
            *sorted((support.REPO / windows_cases.CASES).glob("provision.*.ps1")),
        ]
        for file in files:
            with self.subTest(file.name):
                content = file.read_bytes()
                self.assertTrue(content.startswith(b"\xef\xbb\xbf"))
                self.assertEqual(content.count(b"\xef\xbb\xbf"), 1)
                self.assertNotIn(b"\r", content)
                self.assertTrue(content.endswith(b"\n"))

    def test_cases(self) -> None:
        cases = windows_cases.load(support.REPO, "provision")
        self.assertEqual({case.name for case in cases}, {"versions", "download", "flags", "all", "refused"})
        for case in cases:
            self.assertEqual((case.flow, case.platforms), ("script", None), case.name)

    def test_common_can_be_embedded(self) -> None:
        """替換後仍只有一個 BOM，且不會使用真正的狀態位置。"""
        text = provision_text(
            {
                windows_support.STATE_DIRECTORY: r"C:\Temp\provision\state",
                windows_support.STATE_KEY: r"HKCU\Software\state",
                windows_support.SYSTEM_KEY: r"HKCU\Software\system",
            }
        )
        self.assertTrue(text.startswith(f"{windows_support.BOM}# provision:summary "))
        self.assertNotIn(r"= 'HKLM\SOFTWARE\provision'", text)
        self.assertIn("Invoke-ProvisionMain {\n        $mode = ", text)


if __name__ == "__main__":
    unittest.main()
