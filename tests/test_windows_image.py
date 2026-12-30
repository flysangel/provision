"""tools/windows_image.py 的測試：QEMU、安裝與 VM 都是替身，沒有安裝過 Windows。"""

import argparse
import contextlib
import hashlib
import io
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tools import windows_image, windows_scripts
from tools.environments import CreateFailed, Timeout, windows_vm
from tools.scripts import ROOT

SERVER, CLIENT = "windows-server-2025", "windows-11-24h2"
CONTENT = b"iso"
SHA256 = hashlib.sha256(CONTENT).hexdigest()
PASSWORD = "Aa1-secret-value"


class FakeAgent:
    def __init__(self, test):
        self.test = test

    def wait_ready(self, deadline, need_stage=True):
        self.test.assertFalse(need_stage)
        self.test.events.append("ready")
        if self.test.ready_error:
            raise self.test.ready_error

    def control(self, action, value, deadline):
        self.test.events.append(action)
        if action == "activate":
            self.test.system["licensed"] = self.test.activates
            return (0, "") if self.test.activates else (1, "無法啟用 Windows\n")
        return 0, json.dumps(self.test.system) + "\n"


class FakeMachine:
    """替身的 VM；記錄每次啟動的光碟與動作。"""

    def __init__(self, test, spec):
        self.test = test
        self.agent = FakeAgent(test)

    def start(self, disk, discs, deadline, state=None):
        self.test.assertEqual(disk.parent, state)
        self.test.events.append(("start", [disc.name for disc in discs]))
        self.test.modes = {file.name: file.stat().st_mode & 0o777 for file in [state, *state.iterdir()]}

    def press_key(self):
        self.test.events.append("key")

    def power_off(self, deadline):
        self.test.events.append("off")

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.test.events.append("close")


@unittest.skipUnless(os.name == "posix", "需要 POSIX 的檔案權限、st_blocks 與符號連結")
class WindowsImageTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)
        self.root = self.directory / "repo"
        self.cache = self.directory / "cache"
        self.iso = self.directory / "windows.iso"
        self.iso.write_bytes(CONTENT)
        (self.root / "tools").mkdir(parents=True)
        self.platforms = json.loads((ROOT / windows_scripts.PLATFORMS).read_text(encoding="utf-8"))
        self.edit(sha256=SHA256, size=len(CONTENT))

        self.events = []
        self.modes = {}
        self.ready_error = None
        self.activates = True
        self.use(SERVER)
        self.missing = mock.Mock(return_value=[])
        for target, name, value in (
            (windows_vm, "Machine", lambda spec: FakeMachine(self, spec)),
            (windows_vm, "new_password", lambda: PASSWORD),
            (windows_vm, "create_disk", lambda disk, deadline: disk.write_bytes(b"disk")),
            (windows_vm, "create_state", self.create_state),
            (windows_vm, "answer_disc", lambda spec, password, disc, deadline: disc.write_text(password)),
            (windows_vm.WindowsMachine, "missing_tools", self.missing),
            (windows_image, "KEY_SECONDS", 0.05),
            (windows_image, "KEY_INTERVAL", 0.01),
            (windows_image, "ACTIVATE_INTERVAL", 0),
            (windows_image, "FREE_BYTES", 0),
        ):
            self.patch(mock.patch.object(target, name, value))
        self.patch(mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(self.cache)}))

    def patch(self, patcher):
        patcher.start()
        self.addCleanup(patcher.stop)

    @staticmethod
    def create_state(directory, spec):
        if spec["firmware"] == windows_vm.TPM_FIRMWARE:
            (directory / windows_vm.VARS).write_bytes(b"vars")
            (directory / windows_vm.TPM).mkdir()
            (directory / windows_vm.TPM / "state").write_bytes(b"tpm")

    def edit(self, **fields):
        for spec in self.platforms["platforms"].values():
            spec |= fields
        (self.root / windows_scripts.PLATFORMS).write_text(json.dumps(self.platforms), encoding="utf-8")

    def use(self, platform, **fields):
        """VM 回報的系統資訊。"""
        spec = self.platforms["platforms"][platform]
        self.system = {key: spec[key] for key in ("build", "installation_type", "edition_id")}
        self.system |= {"licensed": False} | fields

    def call(self, action, **fields):
        """回傳結束碼、stdout 與 stderr。"""
        output, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            status = windows_image.main(argparse.Namespace(action=action, **fields), self.root)
        self.assertNotIn(PASSWORD, output.getvalue() + errors.getvalue())
        return status, output.getvalue(), errors.getvalue()

    def build(self, platform=SERVER):
        return self.call("build", platform=platform, iso=str(self.iso))

    def base(self, platform=SERVER):
        return windows_vm.base_directory(platform)

    def assert_refused(self, text, platform=SERVER):
        """在建立任何檔案前停止。"""
        status, _, errors = self.build(platform)
        self.assertEqual(status, 1)
        self.assertIn(text, errors)
        self.assertEqual(self.events, [])
        self.assertFalse(self.cache.exists())

    def assert_failed(self, text):
        """開始建立後失敗：不留下底層與暫存檔。"""
        status, _, errors = self.build()
        self.assertEqual(status, 1)
        self.assertIn(text, errors)
        self.assertEqual(list(self.base().parent.iterdir()), [])
        self.assertEqual(self.events[-1], "close")

    def test_measure(self):
        self.assertEqual(self.call("measure", iso=str(self.iso)), (0, f"size: {len(CONTENT)}\nsha256: {SHA256}\n", ""))
        status, output, errors = self.call("measure", iso=str(self.directory / "none.iso"))
        self.assertEqual((status, output), (1, ""))
        self.assertIn("none.iso", errors)

    def test_repo_values_are_not_measured_yet_or_complete(self):
        for name, spec in windows_scripts.load_platforms(ROOT).items():
            with self.subTest(name):
                self.assertEqual(spec["sha256"] is None, spec["size"] is None)

    def test_unknown_platform(self):
        for action, fields in (("build", {"iso": str(self.iso)}), ("remove", {})):
            with self.subTest(action):
                status, _, errors = self.call(action, platform="windows-7", **fields)
                self.assertEqual(status, 2)
                self.assertIn(SERVER, errors)

    def test_refuses_without_measured_sha256(self):
        self.edit(sha256=None, size=None)
        self.assert_refused("sha256")

    def test_refuses_other_iso(self):
        self.edit(size=None, sha256="0" * 64)
        self.assert_refused("SHA-256")
        self.edit(size=1, sha256=SHA256)
        self.assert_refused("大小")
        self.iso.unlink()
        self.assert_refused("沒有這個檔案")

    def test_refuses_missing_tools(self):
        self.missing.return_value = ["swtpm"]
        self.assert_refused("swtpm", CLIENT)
        self.missing.assert_called_once_with([CLIENT])

    def test_refuses_without_disk_space(self):
        with mock.patch.object(windows_image, "FREE_BYTES", 1 << 80):
            self.assert_refused("可用空間")

    def test_refuses_to_replace_existing_base(self):
        self.base().mkdir(parents=True)
        (self.base() / "x").write_text("x")
        status, _, errors = self.build()
        self.assertEqual((status, self.events), (1, []))
        self.assertIn(f"windows-image remove {SERVER}", errors)
        self.assertEqual((self.base() / "x").read_text(), "x")

    def test_build_server(self):
        status, output, errors = self.build()
        self.assertEqual((status, errors), (0, ""))
        for text in (SERVER, "ServerStandardEval", "啟用：已啟用", "磁碟用量：", str(self.base())):
            self.assertIn(text, output)
        self.assertEqual(
            self.events,
            [
                *[("start", ["windows.iso", "answer.iso"]), "ready", "off", "close"],
                *[("start", []), "ready", "system", "activate", "system", "off", "close"],
            ],
        )
        self.assertEqual(self.modes[windows_vm.PASSWORD], 0o600)

        # 含密碼的光碟沒有留下；底層只有擁有者可以讀取
        self.assertEqual([path.name for path in self.base().parent.iterdir()], [SERVER])
        self.assertEqual(self.base().stat().st_mode & 0o777, 0o700)
        modes = {file.name: file.stat().st_mode & 0o777 for file in self.base().iterdir()}
        self.assertEqual(modes, {"base.qcow2": 0o400, "base.json": 0o400, "password": 0o600})
        self.assertEqual(windows_vm.read_info(SERVER)["iso_sha256"], SHA256)
        self.assertIsNone(windows_vm.WindowsMachine(self.root).base_problem(SERVER))

    def test_build_client(self):
        self.use(CLIENT)
        self.activates = False
        status, output, _ = self.build(CLIENT)
        self.assertEqual(status, 0)
        # 用戶端沒有啟用時仍可使用，但要如實顯示
        self.assertIn("啟用：沒有啟用", output)
        self.assertIn("key", self.events[: self.events.index("ready")])
        self.assertEqual((self.base(CLIENT) / windows_vm.TPM / "state").read_bytes(), b"tpm")
        self.assertIsNone(windows_vm.WindowsMachine(self.root).base_problem(CLIENT))

    def test_no_agent(self):
        for error, text in ((Timeout(), "沒有完成"), (CreateFailed("QEMU 提前結束"), "QEMU 提前結束")):
            with self.subTest(text):
                self.ready_error = error
                self.assert_failed(text)

    def test_interrupted(self):
        self.ready_error = KeyboardInterrupt()
        with self.assertRaises(KeyboardInterrupt):
            self.build()
        self.assertEqual(list(self.base().parent.iterdir()), [])

    def test_wrong_system(self):
        for key, value in (("build", 1), ("installation_type", "Server Core"), ("edition_id", "ServerDatacenterEval")):
            with self.subTest(key):
                self.use(SERVER, licensed=True, **{key: value})
                self.assert_failed(key)

    def test_server_must_be_activated(self):
        self.activates = False
        self.assert_failed("沒有啟用")
        self.assertEqual(self.events.count("activate"), windows_image.ACTIVATE_ATTEMPTS)

    def test_remove(self):
        self.use(CLIENT)
        self.assertEqual(self.build(CLIENT)[0], 0)
        self.use(SERVER)
        self.assertEqual(self.build(SERVER)[0], 0)
        # 建立途中被強制終止留下的暫存目錄
        left = self.base(CLIENT).parent / f".build-{CLIENT}-abc"
        shutil.copytree(self.base(CLIENT), left)
        (left / windows_image.ANSWER_DISC).write_text("x")

        self.assertEqual(self.call("remove", platform=CLIENT)[0], 0)
        self.assertEqual([path.name for path in self.base().parent.iterdir()], [SERVER])
        self.assertEqual(self.iso.read_bytes(), CONTENT)
        self.assertEqual(self.call("remove", platform=CLIENT), (0, f"沒有 {CLIENT} 的底層\n", ""))

    def test_remove_keeps_files_of_others(self):
        self.assertEqual(self.build()[0], 0)
        mine = self.base() / "windows.iso"
        mine.write_bytes(CONTENT)
        status, _, errors = self.call("remove", platform=SERVER)
        self.assertEqual(status, 1)
        self.assertIn("windows.iso", errors)
        self.assertEqual(list(self.base().iterdir()), [mine])

    def test_remove_does_not_follow_links(self):
        other = self.directory / "other"
        other.mkdir()
        (other / windows_vm.BASE_DISK).write_bytes(b"x")
        self.base().parent.mkdir(parents=True)
        self.base().symlink_to(other)
        self.assertEqual(self.call("remove", platform=SERVER)[0], 1)
        self.assertTrue((other / windows_vm.BASE_DISK).is_file())


if __name__ == "__main__":
    unittest.main()
