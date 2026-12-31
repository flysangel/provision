"""tools/records.py 的測試。"""

import getpass
import json
import socket
import tempfile
import unittest
from dataclasses import fields, replace
from pathlib import Path

from tools import records

SCRIPT = "ubuntu/demo-base.sh"
KEY = (SCRIPT, "container", "ubuntu-24.04")
PASSED = records.Record(
    script=f"linux/{SCRIPT}",
    environment="container",
    platform="ubuntu-24.04",
    result=records.PASS,
    reason="",
    fingerprint="f" * 64,
    image="sha256:" + "a" * 64,
    finished_at="2026-12-29T01:02:03Z",
)
EXPECTED = {
    "schema": 1,
    "script": "linux/ubuntu/demo-base.sh",
    "environment": "container",
    "platform": "ubuntu-24.04",
    "result": "pass",
    "reason": "",
    "fingerprint": "f" * 64,
    "image": "sha256:" + "a" * 64,
    "finished_at": "2026-12-29T01:02:03Z",
}


class RecordsTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.path = records.record_path(self.root, *KEY)

    def put(self, content):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_bytes(content)

    def reason(self, fingerprint=PASSED.fingerprint):
        return records.missing_reason(self.root, *KEY, fingerprint)

    def test_path(self):
        self.assertEqual(self.path, self.root / "records/linux/ubuntu/demo-base/container--ubuntu-24.04.json")

    def test_roundtrip(self):
        self.assertIsNone(records.read(self.root, *KEY))
        self.assertEqual(records.write(self.root, PASSED), self.path)
        self.assertEqual(records.read(self.root, *KEY), PASSED)

    def test_file_format(self):
        records.write(self.root, replace(PASSED, result=records.FAIL, reason=records.TIMEOUT))
        content = self.path.read_bytes()
        self.assertTrue(content.startswith(b'{\n  "schema": 1,\n'))
        self.assertTrue(content.endswith(b"}\n"))
        self.assertNotIn(b"\r", content)
        self.assertIn("逾時".encode(), content)

    def test_file_has_only_the_allowed_values(self):
        records.write(self.root, PASSED)
        data = json.loads(self.path.read_bytes())
        # 鍵與值完全相符，就不可能另外記下主機名稱、使用者名稱、路徑或輸出
        self.assertEqual(data, EXPECTED)
        private = {socket.gethostname(), getpass.getuser(), str(self.root)}
        self.assertFalse(private & {str(value) for value in data.values()})

    def test_rejects_free_text(self):
        failed = {"result": records.FAIL, "reason": records.TIMEOUT}
        cases = {
            "自由的原因": {**failed, "reason": "bash: /home/x: not found"},
            "原因後接輸出": {**failed, "reason": records.TIMEOUT + "\noutput"},
            "pass 帶原因": {"reason": records.TIMEOUT},
            "fail 沒有原因": {"result": records.FAIL},
            "skip 沒有原因": {"result": records.SKIP},
            "不認得的結果": {"result": "ok"},
            "不認得的環境": {"environment": "docker"},
            "映像是路徑": {"image": "/var/lib/images/a.qcow2"},
            "映像是 Windows 路徑": {"image": "C:\\images\\a.qcow2"},
            "映像含空白": {"image": "sha256:a b"},
            "腳本是本機路徑": {"script": str(self.root / "linux" / SCRIPT)},
            "平台是路徑": {"platform": "../x"},
            "欄位不是字串": {"fingerprint": None},
        }
        for name, changes in cases.items():
            with self.subTest(name), self.assertRaises(ValueError):
                replace(PASSED, **changes)

    def test_accepts_every_reason_and_empty_image(self):
        for reason in records.REASONS:
            replace(PASSED, result=records.FAIL, reason=reason, image="")
        self.assertEqual(len(records.REASONS), 25)

    def test_accepts_linux_system_settings_reasons(self):
        for reason in (
            records.SETUP_FAILED,
            records.UNEXPECTED_SUCCESS,
            records.REBOOT_FAILED,
            records.REBOOT_VERIFY_FAILED,
            records.LOGIN_FAILED,
            records.IMAGE_COMPARE_FAILED,
        ):
            with self.subTest(reason):
                record = replace(PASSED, result=records.FAIL, reason=reason)
                self.assertEqual(record.reason, reason)
                records.write(self.root, record)
                self.assertEqual(records.read(self.root, *KEY), record)

    def test_windows_reasons(self):
        expected = {
            records.RESTORE_FAILED: "還原失敗",
            records.RESTORE_STATE_CHANGED: "還原後狀態不同",
            records.NOT_SKIPPED: "沒有套用卻未略過",
            records.REMOTE_LOGIN_FAILED: "遠端連線檢查失敗",
            records.BASE_EXPIRED: "底層過期",
            records.RDP_LOGIN_FAILED: "遠端桌面登入失敗",
            records.SESSIONS_MISMATCH: "同時連線的結果不符",
            records.REMINDER_MISMATCH: "登入提醒不符",
        }
        for constant, text in expected.items():
            with self.subTest(text):
                self.assertEqual(constant, text)
                self.assertIn(text, records.REASONS)

    def test_windows_roundtrip(self):
        key = ("windows/tls.ps1", "vm", "windows-server-2025")
        record = replace(PASSED, script=key[0], environment=key[1], platform=key[2], image="a" * 64)
        path = self.root / "records/windows/tls/vm--windows-server-2025.json"
        self.assertEqual(records.record_path(self.root, *key), path)
        self.assertIsNone(records.read(self.root, *key))
        self.assertEqual(records.write(self.root, record), path)
        self.assertEqual(records.read(self.root, *key), record)
        self.assertEqual(json.loads(path.read_bytes())["script"], "windows/tls.ps1")
        self.assertIsNone(records.missing_reason(self.root, *key, record.fingerprint))
        self.assertEqual(records.missing_reason(self.root, *key, "0" * 64), records.OUTDATED)
        # 內容與所在位置不符時不算
        path.write_bytes(path.read_bytes().replace(b"windows/tls.ps1", b"windows/ipv6.ps1"))
        self.assertIsNone(records.read(self.root, *key))

    def test_rejects_bad_windows_records(self):
        windows = {"script": "windows/tls.ps1", "environment": "vm"}
        cases = {
            "容器": {"environment": "container"},
            "系統容器": {"environment": "system-container"},
            "驗證腳本": {"script": "windows/tls.verify.ps1"},
            "子目錄": {"script": "windows/lib/common.ps1"},
            "副檔名": {"script": "windows/tls.sh"},
            "名稱大寫": {"script": "windows/Tls.ps1"},
        }
        for name, changes in cases.items():
            with self.subTest(name), self.assertRaises(ValueError):
                replace(PASSED, **{**windows, **changes})

    def test_schema_and_fields_are_unchanged(self):
        self.assertEqual(records.SCHEMA, 1)
        self.assertEqual(
            [field.name for field in fields(records.Record)],
            ["script", "environment", "platform", "result", "reason", "fingerprint", "image", "finished_at"],
        )

    def test_old_format_record_still_reads(self):
        self.put(json.dumps(EXPECTED).encode())
        self.assertEqual(records.read(self.root, *KEY), PASSED)

    def test_missing_reason(self):
        self.assertEqual(self.reason(), records.NO_RECORD)
        for result, reason, expected in (
            (records.PASS, "", None),
            (records.SKIP, records.NOT_DECLARED, records.WAS_SKIPPED),
            (records.FAIL, records.CREATE_FAILED, records.WAS_FAILED),
        ):
            with self.subTest(result):
                records.write(self.root, replace(PASSED, result=result, reason=reason))
                self.assertEqual(self.reason(), expected)
                # 指紋不同時，不論結果都是內容已改變
                self.assertEqual(self.reason("0" * 64), records.OUTDATED)

    def test_invalid_files_do_not_count(self):
        def encode(data):
            return json.dumps(data).encode()

        cases = {
            "空檔案": b"",
            "不是 JSON": b"{",
            "不是 UTF-8": b"\xff\xfe\x00",
            "不是物件": b"[]",
            "schema 不同": encode({**EXPECTED, "schema": 2}),
            "schema 是布林": encode({**EXPECTED, "schema": True}),
            "缺 schema": encode({k: v for k, v in EXPECTED.items() if k != "schema"}),
            "缺欄位": encode({k: v for k, v in EXPECTED.items() if k != "image"}),
            "多欄位": encode({**EXPECTED, "host": "x"}),
            "型別錯誤": encode({**EXPECTED, "result": ["pass"]}),
            "自由的原因": encode({**EXPECTED, "result": "fail", "reason": "其他"}),
            "腳本不符": encode({**EXPECTED, "script": "linux/ubuntu/other.sh"}),
            "環境不符": encode({**EXPECTED, "environment": "vm"}),
            "平台不符": encode({**EXPECTED, "platform": "ubuntu-22.04"}),
        }
        for name, content in cases.items():
            with self.subTest(name):
                self.put(content)
                self.assertIsNone(records.read(self.root, *KEY))
                self.assertEqual(self.reason(), records.NO_RECORD)

    def test_now(self):
        self.assertRegex(records.now(), r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")


if __name__ == "__main__":
    unittest.main()
