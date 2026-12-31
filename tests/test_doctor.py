"""tools/doctor.py 的測試：以指令替身取代全部命令。"""

import argparse
import contextlib
import io
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import doctor
from tools.environments import vm, windows_vm

VERSIONS = {
    "git": "git version 2.43.0",
    "bash": "GNU bash, version 5.2.21(1)-release (x86_64-pc-linux-gnu)",
    "shellcheck": "ShellCheck - shell script analysis tool\nversion: 0.11.0\nlicense: GPL",
    "shfmt": "v3.8.0",
    "gh": "gh version 2.45.0 (2025-07-18)",
}
TOOLS = ["podman", "incus", "qemu-system-x86_64", "qemu-img", "cloud-localds", "ssh", "ssh-keygen"]
# 遠端桌面登入需要的本機工具，依 rdp.missing_tools() 的順序
RDP_TOOLS = ["xfreerdp3", "Xvfb", "xdotool"]
# Windows 實測另外需要的命令
WINDOWS_TOOLS = ["genisoimage", "swtpm"]


@support.posix_only
class DoctorTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.bin = Path(directory.name) / "bin"
        self.bin.mkdir()
        self.executed = Path(directory.name) / "executed"
        for name, output in VERSIONS.items():
            self.command(name, f"cat <<'EOF'\n{output}\nEOF")
        for name in [*TOOLS, *RDP_TOOLS, *WINDOWS_TOOLS]:
            # 實測工具一執行就留下紀錄
            self.command(name, f"echo {name} >>'{self.executed}'")
        kvm = Path(directory.name) / "kvm"
        kvm.touch()
        self.firmware = {name: Path(directory.name) / name for name in ("OVMF_CODE", "OVMF_VARS")}
        for path in self.firmware.values():
            path.touch()
        for patcher in (
            mock.patch.dict(os.environ, {"PATH": str(self.bin)}),
            mock.patch.object(vm, "KVM", str(kvm)),
            mock.patch.object(windows_vm, "OVMF", [tuple(self.firmware.values())]),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def command(self, name, body):
        # PATH 只有替身，所以用絕對路徑的 cat
        (self.bin / name).write_text(f"#!/bin/sh\n{body}\n".replace("\ncat ", "\n/bin/cat "), encoding="utf-8")
        (self.bin / name).chmod(0o755)

    def doctor(self):
        """回傳結束碼，以及通過以外的輸出。"""
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = doctor.main(argparse.Namespace())
        self.assertFalse(self.executed.exists(), "不應該執行實測工具")
        return code, [line for line in out.getvalue().splitlines() if not line.startswith("通過：")]

    def test_complete(self):
        self.assertEqual(self.doctor(), (0, ["環境檢查通過"]))

    def test_missing_required_command(self):
        """US5-2"""
        for name in VERSIONS:
            with self.subTest(name):
                hidden = self.bin / f"{name}.hidden"
                (self.bin / name).rename(hidden)
                self.assertEqual(self.doctor(), (1, [f"失敗：{name}：找不到命令", "環境檢查未通過"]))
                hidden.rename(self.bin / name)

    def test_wrong_kind(self):
        """US5-2：同名但不是預期的軟體。"""
        for name, output in VERSIONS.items():
            for body in ("echo something else 1.2.3", f"cat <<'EOF'\n{output}\nEOF\nexit 1"):
                with self.subTest(name=name, body=body):
                    self.command(name, body)
                    self.assertEqual(self.doctor(), (1, [f"失敗：{name}：同名但不是預期的軟體", "環境檢查未通過"]))
            self.command(name, f"cat <<'EOF'\n{output}\nEOF")

    def test_all_problems_are_listed(self):
        (self.bin / "git").unlink()
        (self.bin / "gh").unlink()
        code, lines = self.doctor()
        self.assertEqual((code, len(lines)), (1, 3))

    def test_other_version_is_only_a_hint(self):
        self.command("shfmt", "echo 3.15.0")
        code, lines = self.doctor()
        self.assertEqual((code, len(lines)), (0, 2))
        self.assertTrue(lines[0].startswith("提示：shfmt 的固定版本是 3.8.0"))

    def test_missing_test_tools_are_only_hints(self):
        """US5-3"""
        for name in TOOLS:
            (self.bin / name).unlink()
        with mock.patch.object(vm, "KVM", str(self.bin / "none")):
            code, lines = self.doctor()
        self.assertEqual(code, 0)
        self.assertEqual(len(lines), len(TOOLS) + 2)
        for name, line in zip([*TOOLS, str(self.bin / "none")], lines):
            self.assertTrue(line.startswith(f"提示：缺少實測工具 {name}，"), line)

    def test_missing_rdp_tools_are_only_hints(self):
        """遠端桌面登入的工具缺少時只提示，結束碼仍是 0；xfreerdp3 與 Xvfb 也用於 Windows 實測。"""
        for name in RDP_TOOLS:
            (self.bin / name).unlink()
        code, lines = self.doctor()
        self.assertEqual(code, 0)
        self.assertEqual(
            lines,
            [
                "提示：缺少 xfreerdp3，使用遠端桌面登入的案例與 Windows 實測都無法進行",
                "提示：缺少 Xvfb，使用遠端桌面登入的案例與 Windows 實測都無法進行",
                "提示：缺少 xdotool，使用遠端桌面登入的案例無法實測",
                "環境檢查通過",
            ],
        )

    def test_missing_windows_tools_are_only_hints(self):
        """Windows 實測的工具缺少時只提示，結束碼仍是 0。"""
        for name in WINDOWS_TOOLS:
            (self.bin / name).unlink()
        self.firmware["OVMF_CODE"].unlink()
        self.firmware["OVMF_VARS"].unlink()
        code, lines = self.doctor()
        self.assertEqual(code, 0)
        self.assertEqual(
            lines,
            [f"提示：缺少 {name}，Windows 實測無法進行" for name in [*WINDOWS_TOOLS, "OVMF"]] + ["環境檢查通過"],
        )

    def test_either_missing_firmware_is_missing_ovmf(self):
        for name, path in self.firmware.items():
            with self.subTest(name):
                path.unlink()
                self.assertEqual(self.doctor(), (0, ["提示：缺少 OVMF，Windows 實測無法進行", "環境檢查通過"]))
                path.touch()


if __name__ == "__main__":
    unittest.main()
