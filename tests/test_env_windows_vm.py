"""Windows 實測環境的測試：QEMU、genisoimage、SSH 與 VM 內的代理程式都是替身，沒有執行任何 PowerShell。"""

import codecs
import contextlib
import gzip
import hashlib
import json
import os
import random
import re
import shlex
import socket
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
import xml.etree.ElementTree as ElementTree
from collections.abc import Callable
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

from tests import support
from tools import records, windows_scripts
from tools.environments import CreateFailed, Deadline, RebootFailed, Timeout, rdp, windows_vm

END = "--END--\n"
ISO = "a" * 64
SERVER, CLIENT = "windows-server-2025", "windows-11-24h2"
UNATTEND = "{urn:schemas-microsoft-com:unattend}"


class FakeGuest:
    """替身的代理程式：依 agent.ps1 開頭的協定，在 QEMU 的序列埠 socket 上回應。"""

    def __init__(self, ssh_log: Path):
        self.boot = 1
        self.items: dict[str, dict] = {}  # 每次執行的內容，鍵是 key
        self.handler: Callable[[dict], tuple[int | None, bytes]] = lambda item: (0, b"")
        self.mangle: Callable[[bytes], bytes] = lambda data: data  # 送出回應前改變它
        self.quiet = False  # 不送任何資料
        self.desktop = True
        self.network = True
        self.poll_errors = 0  # 接下來幾次查詢狀態時回報錯誤
        self.starts = True  # False 表示啟動後一直沒有開始執行
        self.on_shutdown: Callable[[list[str]], None] = self._reboot
        self._ssh_log = ssh_log
        self._stop = threading.Event()
        self._server = socket.socket(socket.AF_UNIX)
        self._thread = threading.Thread(target=self._serve, daemon=True)

    @property
    def arguments(self) -> list[list[str]]:
        """每次執行的參數，不含 PowerShell 的固定參數與腳本路徑。"""
        return [item["arguments"][len(windows_vm.POWERSHELL_FILE) + 1 :] for item in self.items.values()]

    def listen(self, path: str) -> None:
        self._server.bind(path)
        self._server.listen(1)
        self._thread.start()

    def close(self) -> None:
        self._stop.set()
        if self._thread.is_alive():
            self._thread.join()
        self._server.close()

    def _reboot(self, arguments: list[str]) -> None:
        if arguments[0] == "/r":
            self.boot += 1

    def _serve(self) -> None:
        self._server.settimeout(5)
        try:
            connection, _ = self._server.accept()
        except OSError:
            return
        with connection:
            connection.settimeout(0.02)
            buffer = b""
            while not self._stop.is_set():
                try:
                    data = connection.recv(65536)
                    if not data:
                        return
                    buffer += data
                    *lines, buffer = buffer.split(b"\n")
                    for line in lines:
                        self._line(connection, line)
                except TimeoutError:
                    if not self.quiet:
                        # 對方可能剛好關閉；下一次讀取就會結束
                        with contextlib.suppress(OSError):
                            connection.sendall(self._frame(windows_vm.HELLO_ID, {"boot": f"boot-{self.boot}"}))
                except OSError:
                    return

    @staticmethod
    def _frame(ident: str, head: dict, body: bytes = b"") -> bytes:
        payload = gzip.compress(json.dumps({"ok": True} | head).encode() + b"\n" + body, 1)
        return windows_vm.frame(windows_vm.RESPONSE_MARK, ident, payload)

    def _line(self, connection: socket.socket, line: bytes) -> None:
        found = windows_vm.unframe(windows_vm.REQUEST_MARK, line)
        if not found or self.quiet:
            return
        ident, payload = found
        boot = self.boot
        head, body = self._answer(json.loads(payload))
        if self.boot == boot:  # 重開機時來不及回應
            connection.settimeout(5)
            connection.sendall(self.mangle(self._frame(ident, head, body)))
            connection.settimeout(0.02)

    def _answer(self, request: dict) -> tuple[dict, bytes]:
        if request["op"] == "ping":
            return {"boot": f"boot-{self.boot}", "stage": "D:\\", "network": self.network}, b""
        key = request["key"]
        if request["op"] == "start":
            return self._start(key, request), b""
        item = self.items.get(key)
        if item is None:
            return {"state": "unknown"}, b""
        output = item["output"]
        if request["op"] == "read":
            return {}, output[request["offset"] :][: request["count"]]
        if self.poll_errors:
            self.poll_errors -= 1
            return {"ok": False, "error": "being used by another process"}, b""
        if not self.starts or item["via"] == "ssh" and key not in self._ssh_log.read_text(encoding="utf-8"):
            return {"state": "waiting"}, b""
        return {
            "state": "vanished" if item["code"] is None else "done",
            "code": item["code"] or 0,
            "length": len(output),
            "sha256": hashlib.sha256(output).hexdigest(),
        }, b""

    def _start(self, key: str, request: dict) -> dict:
        if key in self.items:
            return {"ready": True}
        if request["via"] == "desktop" and not self.desktop:
            self.desktop = True
            return {"ready": False}
        item = json.loads(request["job"]) | {"via": request["via"], "script": request["script"]}
        if item["program"] == windows_vm.SHUTDOWN:
            self.on_shutdown(item["arguments"])
            return {"ready": True}
        try:
            item["code"], item["output"] = self.handler(item)
        except ValueError as error:
            return {"ok": False, "error": str(error)}
        self.items[key] = item
        return {"ready": True}


@support.posix_only
class WindowsMachineTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.bin, self.log, self.tmp, self.stage = (self.root / name for name in ("bin", "log", "tmp", "stage"))
        for directory in (self.bin, self.log, self.tmp, self.stage / "cases", self.root / "tools"):
            directory.mkdir(parents=True)
        for name, text in {
            "power.ps1": "\ufeffpower\n",
            "power.verify.ps1": "\ufeffverify\n",
            "flags.json": "{}\n",
            "cases/power.changed.setup.ps1": "\ufeffsetup\n",
        }.items():
            (self.stage / name).write_text(text, encoding="utf-8")

        platforms = json.loads((support.REPO / windows_scripts.PLATFORMS).read_text(encoding="utf-8"))
        for spec in platforms["platforms"].values():
            spec["sha256"] = ISO
        (self.root / windows_scripts.PLATFORMS).write_text(json.dumps(platforms), encoding="utf-8")
        self.specs = platforms["platforms"]

        firmware = (self.root / "code.fd", self.root / "vars-template.fd")
        for file in firmware:
            file.write_bytes(b"firmware")
        self.guest = FakeGuest(self.log / "ssh")
        self.addCleanup(self.guest.close)
        self.online = True
        spawn = windows_vm._spawn

        def spawn_and_listen(command: list[str], log: Path) -> object:
            process = spawn(command, log)
            if command[0] == "qemu-system-x86_64" and self.online:
                [serial] = [argument for argument in command if argument.startswith("socket,id=com1,")]
                # 等替身記錄完參數才回應，測試才讀得到
                end = time.monotonic() + 10
                while not self.calls(command[0]) and time.monotonic() < end:
                    time.sleep(0.005)
                self.guest.listen(re.search(r"path=([^,]+)", serial)[1])
            return process

        environ = {
            "PATH": f"{self.bin}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
            "XDG_CACHE_HOME": str(self.root / "cache"),
            "TMPDIR": str(self.tmp),
        }
        constants = {
            "OVMF": [firmware],
            "ANSWER_SECONDS": 0.2,
            "POLL_SECONDS": 0.01,
            "CLIENT_SECONDS": 0.01,
            "SOCKET_SECONDS": 0.05,
            "NETWORK_SECONDS": 0.1,
            "RESEND_SECONDS": 0.1,
            "LOGIN_SECONDS": 0.1,
            "_spawn": spawn_and_listen,
        }
        for patch in (
            mock.patch.dict(os.environ, environ),
            mock.patch.object(tempfile, "tempdir", str(self.tmp)),
            mock.patch.multiple(windows_vm, **constants),
        ):
            patch.start()
            self.addCleanup(patch.stop)

        self.stub("qemu-img", 'for last; do :; done\n: >"$last"')
        self.stub("ssh-keygen", 'for last; do :; done\necho private >"$last"\necho "ssh-ed25519 AAAA test" >"$last.pub"')
        self.stub("genisoimage", 'for last; do :; done\nmkdir -p "$LOG/disc" && cp -r "$last/." "$LOG/disc"')
        self.stub("qemu-system-x86_64", 'echo $$ >>"$LOG/pids"\nexec sleep 60')
        self.stub(
            "swtpm",
            'echo $$ >>"$LOG/pids"\nfor last; do :; done\n: >"${last#type=unixio,path=}"\nexec sleep 60',
        )
        self.stub_ssh()

    def stub(self, name: str, body: str) -> None:
        """替身先記錄參數，再執行 body。"""
        file = self.bin / name
        file.write_text(
            f"#!/bin/sh\nLOG={shlex.quote(str(self.log))}\n"
            f"{{ printf '%s\\n' \"$@\"; echo '{END.strip()}'; }} >>\"$LOG/{name}\"\n{body}\n",
            encoding="utf-8",
        )
        file.chmod(0o755)

    def stub_ssh(self, login: str = "echo provision-test") -> None:
        """hostname 以外的命令不自行結束，如同連線停住。"""
        (self.log / "ssh").touch()
        self.stub(
            "ssh",
            f'for last; do :; done\nif [ "$last" = hostname ]; then {login}; exit; fi\n'
            'echo $$ >>"$LOG/pids"\nexec sleep 60',
        )

    def stub_terminal(self, body: str) -> None:
        """hostname 以外的登入先記錄輸入的內容，再執行 body。"""
        self.stub(
            "ssh",
            'for last; do :; done\nif [ "$last" = hostname ]; then echo provision-test; exit; fi\n'
            f"sed '/^exit/q' >\"$LOG/typed\"\n{body}",
        )

    def stub_rdp(self) -> None:
        """虛擬畫面與用戶端；用戶端把收到的參數存成 client.<PID>，並把密碼印到紀錄。"""
        # dash 的 >&N 只接受一位數的 N
        self.stub("Xvfb", 'echo $$ >>"$LOG/pids"\necho 7 >"/dev/fd/$2"\nexec sleep 60')
        self.stub(
            "xfreerdp3",
            'echo $$ >>"$LOG/pids"\ncat >"$LOG/new.$$"\ngrep "^/p:" "$LOG/new.$$"\n'
            'mv "$LOG/new.$$" "$LOG/client.$$"\nexec sleep 60',
        )

    def clients(self, count: int) -> list[list[str]]:
        """等到共有 count 個用戶端收完參數；回傳各自的參數，順序不固定。"""
        end = time.monotonic() + 10
        while len(files := list(self.log.glob("client.*"))) < count and time.monotonic() < end:
            time.sleep(0.005)
        self.assertEqual(len(files), count)
        return [file.read_text(encoding="utf-8").splitlines() for file in files]

    def alive(self, session: windows_vm.Session) -> int:
        """仍在執行的用戶端與虛擬畫面的數量。"""
        count = 0
        for pid in {int(line) for line in (self.log / "pids").read_text(encoding="utf-8").split()}:
            if pid != session._machine._qemu.pid:
                with contextlib.suppress(ProcessLookupError):
                    os.kill(pid, 0)
                    count += 1
        return count

    def calls(self, name: str) -> list[list[str]]:
        file = self.log / name
        if not file.exists():
            return []
        return [call.split("\n")[:-1] for call in file.read_text(encoding="utf-8").split(END)[:-1]]

    def base(self, platform: str = SERVER, days: float = 0, iso: str = ISO) -> Path:
        directory = windows_vm.base_directory(platform)
        directory.mkdir(parents=True, exist_ok=True)
        (directory / windows_vm.BASE_DISK).write_bytes(b"disk")
        windows_vm.write_info(directory, platform, self.specs[platform], iso)
        info = json.loads((directory / windows_vm.BASE_INFO).read_text(encoding="utf-8"))
        info["created"] = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat()
        (directory / windows_vm.BASE_INFO).write_text(json.dumps(info), encoding="utf-8")
        return directory

    def open(self, platform: str = SERVER, seconds: float = 30) -> windows_vm.Session:
        if windows_vm.read_info(platform) is None:
            self.base(platform)
        machine = windows_vm.WindowsMachine(self.root)
        session = machine.open_session(self.root, platform, self.stage, Deadline(seconds))
        self.addCleanup(session.close)
        return session

    def assert_clean(self) -> None:
        """沒有留下暫存目錄、程序與站台的執行緒。"""
        self.assertEqual(list(self.tmp.iterdir()), [])
        pids = self.log / "pids"
        for pid in pids.read_text(encoding="utf-8").split() if pids.exists() else []:
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid), 0)
        self.assertFalse([thread for thread in threading.enumerate() if "serve_forever" in thread.name])

    def test_missing_tools(self) -> None:
        for name in ("genisoimage", "swtpm"):
            (self.bin / name).unlink()
        machine = windows_vm.WindowsMachine(self.root)
        access = os.access
        for kvm, expected in ((True, []), (False, ["/dev/kvm"])):
            with (
                self.subTest(kvm=kvm),
                mock.patch.dict(os.environ, {"PATH": str(self.bin)}),
                mock.patch.object(windows_vm, "OVMF", [(self.root / "absent", self.root / "absent")]),
                mock.patch(
                    "os.access", lambda path, mode, kvm=kvm: kvm if path == windows_vm.KVM else access(path, mode)
                ),
            ):
                every = ["genisoimage", "swtpm", "OVMF（Secure Boot）", *expected]
                self.assertEqual(machine.missing_tools(), every)
                self.assertEqual(machine.missing_tools([CLIENT]), every)
                self.assertEqual(machine.missing_tools([SERVER]), ["genisoimage", *expected])
                remote = ["genisoimage", "xfreerdp3", "Xvfb", *expected]
                self.assertEqual(machine.missing_tools([SERVER], rdp=True), remote)
        self.assertEqual(self.calls("qemu-img"), [], "不可執行實測工具")

    def test_base_problem(self) -> None:
        machine = windows_vm.WindowsMachine(self.root)
        self.assertEqual((machine.base_problem(SERVER), machine.image(SERVER)), (records.CREATE_FAILED, ""))
        self.assertFalse((self.root / "cache").exists())
        for days, expected in ((0, None), (179.9, None), (180, records.BASE_EXPIRED)):
            with self.subTest(days=days):
                self.base(days=days)
                self.assertEqual((machine.base_problem(SERVER), machine.image(SERVER)), (expected, ISO))
        self.base(iso="b" * 64)
        self.assertEqual(machine.base_problem(SERVER), records.CREATE_FAILED, "由其他 ISO 建立")

        directory = self.base(CLIENT)
        self.assertEqual(machine.base_problem(CLIENT), records.CREATE_FAILED, "缺少 UEFI 與 TPM 的狀態")
        windows_vm.create_state(directory, self.specs[CLIENT])
        self.assertIsNone(machine.base_problem(CLIENT))
        (directory / windows_vm.BASE_INFO).write_text("[]", encoding="utf-8")
        self.assertEqual(machine.base_problem(CLIENT), records.CREATE_FAILED)
        with self.assertRaisesRegex(CreateFailed, "底層"):
            machine.open_session(self.root, CLIENT, self.stage, Deadline(5))

    def test_open_session(self) -> None:
        session = self.open()
        [directory] = self.tmp.iterdir()
        self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
        [overlay] = self.calls("qemu-img")
        disk = windows_vm.base_directory(SERVER) / "base.qcow2"
        self.assertEqual(
            overlay, ["create", "-f", "qcow2", "-F", "qcow2", "-b", str(disk), str(directory / "overlay.qcow2")]
        )
        [disc] = self.calls("genisoimage")
        self.assertLessEqual({"-J", "-joliet-long", "-r"}, set(disc))
        self.assertEqual(disc[disc.index("-V") + 1], windows_vm.STAGE_LABEL)
        self.assertEqual(disc[-1], str(self.stage), "光碟的根目錄只有 stage 的內容")

        [qemu] = self.calls("qemu-system-x86_64")
        text = " ".join(qemu)
        self.assertIn("q35,accel=kvm", qemu)
        self.assertIn(f"if=none,id=disk0,format=qcow2,cache=unsafe,file={directory}/overlay.qcow2", qemu)
        self.assertIn("ide-hd,drive=disk0,bus=ide.0,bootindex=1", qemu)
        self.assertIn(f"media=cdrom,format=raw,readonly=on,file={directory}/stage.iso", text)
        self.assertEqual(text.count("e1000,"), 2)
        forward = r"hostfwd=tcp:127\.0\.0\.1:[0-9]+-"
        self.assertRegex(text, rf" user,id=net0,{forward}:22,{forward}:3389 ")
        self.assertEqual(text.count("hostfwd="), 2)
        self.assertNotIn(str(disk), text)
        for word in ("tpm", "pflash"):
            self.assertNotIn(word, text)
        session.close()
        self.assert_clean()
        session.close()

    def test_ports_are_different(self) -> None:
        with mock.patch.object(windows_vm, "_free_port", side_effect=[5000, 5000, 5001]), self.open() as session:
            self.assertEqual((session._machine.port, session._machine.rdp_port), (5000, 5001))

    def test_uefi(self) -> None:
        base = self.base(CLIENT)
        windows_vm.create_state(base, self.specs[CLIENT])
        (base / "tpm" / "state").write_bytes(b"tpm")
        with self.open(CLIENT):
            [directory] = self.tmp.iterdir()
            self.assertEqual((directory / "vars.fd").read_bytes(), b"firmware")
            self.assertEqual((directory / "tpm" / "state").read_bytes(), b"tpm")
            [qemu], [tpm] = self.calls("qemu-system-x86_64"), self.calls("swtpm")
            self.assertIn("q35,accel=kvm,smm=on", qemu)
            self.assertIn(f"if=pflash,unit=0,format=raw,readonly=on,file={self.root}/code.fd", qemu)
            self.assertIn(f"if=pflash,unit=1,format=raw,file={directory}/vars.fd", qemu)
            self.assertIn("tpm-crb,tpmdev=tpm0", qemu)
            self.assertIn(f"dir={directory}/tpm", tpm)
        self.assert_clean()

    def test_run(self) -> None:
        self.guest.handler = lambda item: (3, "略過：沒有套用過\r\nstate: a=1\r\n".encode() + b"\xff\n")
        with self.open() as session:
            code, output = session.run("cases/power.changed.setup.ps1", ["-Name", "a b"])
            self.assertEqual((code, output), (3, "略過：沒有套用過\nstate: a=1\n\ufffd\n"))
            [item] = self.guest.items.values()
            self.assertEqual((item["program"], item["via"]), (windows_vm.POWERSHELL, "serial"))
            self.assertEqual(
                item["arguments"],
                [*windows_vm.POWERSHELL_FILE, r"D:\cases\power.changed.setup.ps1", "-Name", "a b"],
            )
            self.assertEqual(
                set(item["environment"]),
                {"PROVISION_RELEASE_URL", "PROVISION_RAW_URL", "PROVISION_TEST_NO_LATEST_URL"},
            )
            for path in ("../a.ps1", "/a.ps1", "a\\b.ps1"):
                with self.subTest(path=path), self.assertRaises(ValueError):
                    session.run(path, [])
            with self.assertRaises(ValueError):
                session.run("power.ps1", [], via="rdp")

    def test_run_environment(self) -> None:
        with self.open() as session:
            password = session.test_password
            session.run("power.ps1", [], environment={"PROVISION_TEST_PASSWORD": password})
            [item] = self.guest.items.values()
            self.assertEqual(item["environment"], session._site.env | {"PROVISION_TEST_PASSWORD": password})
            self.assertNotIn(password, " ".join(item["arguments"]))
            with windows_vm.Session(SERVER, self.specs[SERVER], Deadline(5)) as other:
                self.assertNotEqual(other.test_password, password)

    def test_connect(self) -> None:
        self.stub_rdp()
        with self.open() as session:
            password = session.test_password
            self.assertEqual(session.connection_log(), "")
            session.connect([("bigred", password), ("alice", "other-value")])
            server = f"/v:127.0.0.1:{session._machine.rdp_port}"
            self.assertEqual(
                sorted(client[:3] for client in self.clients(2)),
                [[server, "/u:alice", "/p:other-value"], [server, "/u:bigred", f"/p:{password}"]],
            )
            # 授權伺服器無法連線時，伺服器較晚才回應
            self.assertTrue(all("/timeout:120000" in client for client in self.clients(2)))
            self.assertEqual(self.alive(session), 3)
            self.assertEqual(session.connection_log(), "/p:***\n/p:***")
            self.assertEqual(self.guest.arguments, [["logoff-console"]])

            # 先結束舊的連線；同一次開機不再登出本機桌面
            session.connect([("bigred", password)])
            self.clients(3)
            self.assertEqual(self.alive(session), 2)
            self.assertEqual(self.guest.arguments, [["logoff-console"], ["logoff-remote"]])

            session.reboot()
            self.assertEqual(self.alive(session), 0)
            self.assertEqual(len(self.guest.arguments), 2, "重開機前不需要登出")
            session.connect([("bigred", password)])
            self.clients(4)
            self.assertEqual(self.guest.arguments[2:], [["logoff-console"]])
            for file in self.log.iterdir():
                if file.is_file() and not file.name.startswith("client."):
                    self.assertNotIn(password, file.read_text(encoding="utf-8"), file.name)
        self.assertEqual(len(self.guest.arguments), 3, "清除時不可對 VM 下令")
        self.assertEqual(session.connection_log(), "")
        self.assert_clean()

    def test_disconnect(self) -> None:
        self.stub_rdp()
        remaining = []

        def handler(item: dict) -> tuple[int, bytes]:
            if "logoff-remote" in item["arguments"]:
                remaining.append(self.alive(session))
            return 0, b""

        with self.open() as session:
            session.connect([("bigred", session.test_password)])
            self.clients(1)
            self.guest.handler = handler
            for _ in range(2):  # 第二次已沒有用戶端
                session.disconnect()
            self.assertEqual(remaining, [0, 0])
            self.assertEqual(session.connection_log(), "/p:***")

    def test_connect_failure(self) -> None:
        self.stub_rdp()
        with self.open() as session:
            with (
                mock.patch.object(rdp, "CLIENT", ["provision-absent-client"]),
                self.assertRaisesRegex(CreateFailed, "provision-absent-client") as caught,
            ):
                session.connect([("bigred", session.test_password)])
            self.assertNotIn(session.test_password, str(caught.exception))
            self.assertEqual(self.alive(session), 0, "虛擬畫面也要結束")
            self.stub("Xvfb", "echo 'no screen' >&2\nexit 1")
            with self.assertRaisesRegex(CreateFailed, "no screen"):
                session.connect([("bigred", session.test_password)])
            self.assertEqual(self.guest.arguments, [["logoff-console"]])

    def test_remote_sessions(self) -> None:
        with self.open() as session:
            for output, expected in (
                ('[{"id":2,"user":"bigred","active":true,"logon_ticks":"1"}]\r\n', [("bigred", True)]),
                ('[{"user":"a","active":false},{"user":"a","active":true}]', [("a", False), ("a", True)]),
                ("[]\r\n", []),
            ):
                with self.subTest(output=output):
                    self.guest.handler = lambda item, output=output: (0, output.encode())
                    self.assertEqual(session.remote_sessions(), expected)
            self.assertEqual(self.guest.arguments, [["sessions"]] * 3)
            for code, output in ((1, "denied"), (0, "null"), (0, "[1]"), (0, "not json")):
                with self.subTest(output=output):
                    content = f"{output} {session.test_password}" if code else output
                    self.guest.handler = lambda item, result=(code, content.encode()): result
                    with self.assertRaisesRegex(CreateFailed, re.escape(output)) as caught:
                        session.remote_sessions()
                    self.assertNotIn(session.test_password, str(caught.exception))

    def test_large_output(self) -> None:
        content = random.Random(1).randbytes(1_500_000).hex().encode()
        self.guest.handler = lambda item: (0, content)
        with self.open() as session:
            self.assertEqual(session.run("power.ps1", []), (0, content.decode()))

    def test_damaged_responses(self) -> None:
        """遺失、損毀、混入雜訊與重複的回應；腳本只執行一次，也不會取得舊的回應。"""
        random_source = random.Random(1)
        previous = [b""]

        def mangle(data: bytes) -> bytes:
            kind = random_source.randrange(6)
            old, previous[0] = previous[0], data
            middle = len(data) // 2
            return [
                b"",
                data[:middle],
                data[:middle] + bytes([data[middle] ^ 1]) + data[middle + 1 :],
                b"\x00\xffBOOTMGR #PVR1 " + data,
                old + data + data,
                data,
            ][kind]

        started = []
        contents = [str(number).encode() * 30000 for number in range(3)]

        def handler(item: dict) -> tuple[int, bytes]:
            started.append(item)
            return len(started), contents[len(started) - 1]

        self.guest.handler = handler
        with mock.patch.object(windows_vm, "ANSWER_SECONDS", 0.05), self.open() as session:
            self.guest.mangle = mangle
            for number, content in enumerate(contents, 1):
                self.assertEqual(session.run("power.ps1", []), (number, content.decode()))
        self.assertEqual(len(started), len(contents))

    def test_run_timeout(self) -> None:
        with self.open(seconds=2) as session:
            self.guest.quiet = True
            with self.assertRaises(Timeout):
                session.run("power.ps1", [])
        self.assert_clean()

    def test_run_vanishes(self) -> None:
        with self.open() as session:
            self.guest.handler = lambda item: (None, b"before\n")
            code, output = session.run("power.ps1", [])
            self.assertEqual(code, 1)
            self.assertRegex(output, r"\Abefore\n(?s:.*)沒有留下結束碼")
            self.guest.starts = False
            with mock.patch.object(windows_vm, "START_SECONDS", 0.1):
                self.assertEqual(session.run("power.ps1", []), (1, "腳本沒有開始執行\n"))

    def test_agent_error(self) -> None:
        def handler(item: dict) -> tuple[int, bytes]:
            raise ValueError("disk full")

        self.guest.handler = handler
        with self.open() as session, self.assertRaisesRegex(CreateFailed, "disk full"):
            session.run("power.ps1", [])

    def test_poll_error_is_retried(self) -> None:
        with mock.patch.object(windows_vm, "POLL_SECONDS", 0.01), self.open() as session:
            self.guest.poll_errors = windows_vm.POLL_ERRORS - 1
            self.assertEqual(session.run("power.ps1", []), (0, ""))
            self.assertEqual(len(self.guest.items), 1)  # 重試的是查詢，沒有再執行一次
            self.guest.poll_errors = windows_vm.POLL_ERRORS
            with self.assertRaisesRegex(CreateFailed, "being used by another process"):
                session.run("power.ps1", [])

    def test_network_is_optional(self) -> None:
        self.guest.network = False
        self.open()

    def test_desktop(self) -> None:
        self.guest.desktop = False  # 第一次詢問時還沒有登入
        self.guest.handler = lambda item: (0, b"ok\n")
        with self.open() as session:
            self.assertEqual(session.run("power.ps1", [], via="desktop"), (0, "ok\n"))
            [item] = self.guest.items.values()
            self.assertEqual(item["via"], "desktop")
            self.assertIn("PROVISION_RELEASE_URL", item["environment"])
            self.guest.desktop = False
            with mock.patch.object(windows_vm, "DESKTOP_SECONDS", 0), self.assertRaisesRegex(CreateFailed, "桌面"):
                session.run("power.ps1", [], via="desktop")

    def test_ssh(self) -> None:
        self.guest.handler = lambda item: (7, b"ok\n") if item["via"] == "ssh" else (0, b"")
        with self.open() as session:
            self.assertEqual(session.run("power.ps1", ["apply"], via="ssh"), (7, "ok\n"))
            self.assertEqual(self.guest.arguments, [["authorize-key", "ssh-ed25519 AAAA test"], ["apply"]])
            [key, item] = self.guest.items
            self.assertIn("PROVISION_RELEASE_URL", self.guest.items[item]["environment"])
            login, launch = self.calls("ssh")
            [directory] = self.tmp.iterdir()
            for call in (login, launch):
                self.assertEqual(call[call.index("-i") + 1], str(directory / "key"))
                self.assertIn("BatchMode=yes", call)
                self.assertEqual(call[-2], "Administrator@127.0.0.1")
                port = call[call.index("-p") + 1]
                self.assertIn(f"127.0.0.1:{port}-:22", " ".join(self.calls("qemu-system-x86_64")[0]))
            self.assertTrue(launch[-1].endswith(rf"-File C:\provision-agent\runner.ps1 C:\provision-agent\runs\{item}"))

            # 同一次開機只確認一次
            session.run("power.ps1", ["restore"], via="ssh")
            self.assertEqual(len(self.guest.arguments), 3)
        self.assert_clean()

    def test_ssh_installs_sshd(self) -> None:
        installed = self.log / "installed"

        def handler(item: dict) -> tuple[int, bytes]:
            if "install-sshd" in item["arguments"]:
                installed.touch()
            if "authorize-key" in item["arguments"] and not installed.exists():
                return 3, b""
            return 0, b""

        self.guest.handler = handler
        with self.open() as session:
            self.assertFalse(session.remote_login_check())
            self.assertEqual([arguments[0] for arguments in self.guest.arguments], ["authorize-key"], "檢查時不可安裝")
            self.assertEqual(self.calls("ssh"), [])
            session.run("power.ps1", [], via="ssh")
            self.assertIn(["install-sshd"], self.guest.arguments)
            self.assertTrue(session.remote_login_check())

    def test_ssh_cannot_login(self) -> None:
        self.stub_ssh(login="false")
        with self.open() as session:
            self.assertFalse(session.remote_login_check())
            with self.assertRaisesRegex(CreateFailed, "登入"):
                session.run("power.ps1", [], via="ssh")

    def test_ssh_login(self) -> None:
        # 登入結束前關閉輸入時，Windows 11 的 sshd 會提早結束終端機
        self.stub_terminal(
            'timeout 0.2 cat >/dev/null; echo $? >"$LOG/input"\n'
            r"printf '\033[2Jecho provision-%%USERNAME%%\r\nprovision-BigRed\r\n\377'"
        )
        with self.open() as session:
            output = session.ssh_login("bigred")
            self.assertEqual(output, "\x1b[2Jecho provision-%USERNAME%\r\nprovision-BigRed\r\n\ufffd")
            self.assertEqual((self.log / "typed").read_bytes(), b"echo provision-%USERNAME%\r\nexit\r\n")
            self.assertEqual((self.log / "input").read_text(encoding="utf-8"), "124\n")
            check, login = self.calls("ssh")
            self.assertEqual(check[-2:], ["Administrator@127.0.0.1", "hostname"])
            self.assertEqual((login[0], login[-1]), ("-tt", "bigred@127.0.0.1"))
            self.assertFalse({"-n", "-T"} & set(login))
            self.assertEqual(login[login.index("-p") + 1], str(session._machine.port))
            self.assertIn("BatchMode=yes", login)

    def test_ssh_login_is_retried(self) -> None:
        self.stub_terminal(
            'if [ ! -e "$LOG/again" ]; then : >"$LOG/again"; echo "echo provision-%USERNAME%"; exit; fi\n'
            "echo provision-alice"
        )
        with mock.patch.object(windows_vm, "LOGIN_SECONDS", 10), self.open() as session:
            self.assertEqual(session.ssh_login("alice"), "provision-alice\n")
            self.assertEqual(len(self.calls("ssh")), 3)

    def test_ssh_login_failure(self) -> None:
        self.stub_terminal(r"printf 'echo provision-%%USERNAME%%\r\n\033[1mdenied\r\n'")
        with self.open() as session:
            with self.assertRaisesRegex(CreateFailed, "alice(?s:.*)denied") as caught:
                session.ssh_login("alice")
            self.assertNotRegex(str(caught.exception), r"[\x1b\r]")
            self.stub_terminal("exec sleep 60")
            with (
                mock.patch.object(windows_vm, "TERMINAL_SECONDS", 0.05),
                self.assertRaisesRegex(CreateFailed, "時限"),
            ):
                session.ssh_login("alice")

    def test_delete_record(self) -> None:
        with self.open() as session:
            session.delete_record("7zip")
            self.assertEqual(self.guest.arguments, [["delete-record", "7zip"]])
            [item] = self.guest.items.values()
            self.assertIn("function Remove-StateRecord", item["script"])
            self.assertFalse(item["script"].startswith("\ufeff"))
            with self.assertRaises(ValueError):
                session.delete_record("../7zip")
            self.guest.handler = lambda item: (1, b"denied")
            with self.assertRaisesRegex(CreateFailed, "denied"):
                session.delete_record("7zip")

    def test_reboot(self) -> None:
        requests = []

        def shutdown(arguments: list[str]) -> None:
            requests.append(arguments)
            if len(requests) > 1:  # 第一次沒有生效
                self.guest.boot += 1

        self.guest.on_shutdown = shutdown
        with self.open() as session:
            session.reboot()
            self.assertEqual(requests, [["/r", "/t", "0"]] * 2)
            self.assertEqual(self.guest.boot, 2)
            session.reboot()
            self.assertEqual(self.guest.boot, 3)
            self.assertEqual(session.run("power.ps1", []), (0, ""))

    def test_reboot_failure(self) -> None:
        self.guest.on_shutdown = lambda arguments: None
        with self.open(seconds=2) as session:
            with mock.patch.object(windows_vm, "REBOOT_SECONDS", 0.3), self.assertRaises(RebootFailed):
                session.reboot()
            with self.assertRaises(Timeout):
                session.reboot()

    def test_qemu_exits_later(self) -> None:
        with self.open() as session:
            qemu = session._machine._qemu
            qemu.kill()
            qemu.wait()
            with self.assertRaisesRegex(CreateFailed, "QEMU"):
                session.run("power.ps1", [])
            with self.assertRaisesRegex(RebootFailed, "QEMU"):
                session.reboot()

    def test_failures_leave_nothing(self) -> None:
        cases = (
            ("genisoimage", "echo 'bad disc' >&2\nexit 1", "bad disc"),
            ("qemu-img", "echo 'bad base' >&2\nexit 1", "bad base"),
            ("qemu-system-x86_64", "echo 'kvm denied' >&2\nexit 1", "kvm denied"),
        )
        self.online = False
        for name, body, message in cases:
            with self.subTest(name=name):
                original = (self.bin / name).read_bytes()
                self.stub(name, body)
                with self.assertRaisesRegex(CreateFailed, message):
                    self.open()
                self.assert_clean()
                (self.bin / name).write_bytes(original)

    def test_boot_timeout_leaves_nothing(self) -> None:
        self.guest.quiet = True
        with self.assertRaises(Timeout):
            self.open(seconds=0.8)
        self.assertTrue((self.log / "pids").exists(), "QEMU 應已啟動")
        self.assert_clean()

    def test_interrupt_leaves_nothing(self) -> None:
        with (
            mock.patch.object(windows_vm.Agent, "wait_ready", side_effect=KeyboardInterrupt),
            self.assertRaises(KeyboardInterrupt),
        ):
            self.open()
        self.assert_clean()

    def test_close_kills_stubborn_qemu(self) -> None:
        self.stub("qemu-system-x86_64", "trap '' TERM\necho $$ >>\"$LOG/pids\"\nexec sleep 60")
        session = self.open()
        while not (self.log / "pids").exists():
            time.sleep(0.01)
        with mock.patch.object(windows_vm, "STOP_SECONDS", 0.1):
            session.close()
        self.assert_clean()

    def test_build_machine(self) -> None:
        """建立底層使用的部分：安裝光碟、按鍵與關機。"""
        self.stub(
            "qemu-system-x86_64", 'echo $$ >>"$LOG/pids"\nwhile [ ! -e "$LOG/off" ]; do sleep 0.02; done'
        )
        self.guest.on_shutdown = lambda arguments: (self.log / "off").touch()
        state = self.root / "new"
        state.mkdir()
        spec = self.specs[CLIENT]
        deadline = Deadline(20)
        windows_vm.create_state(state, spec)
        with windows_vm.Machine(spec) as machine:
            discs = [self.root / "a,b.iso", self.root / "answer.iso"]
            machine.start(state / "base.qcow2", discs, deadline, state=state)
            text = " ".join(self.calls("qemu-system-x86_64")[0])
            self.assertIn(f"file={self.root}/a,,b.iso", text)
            self.assertIn("ide-cd,drive=disc2,bus=ide.2,bootindex=3", text)
            self.assertIn(f"format=raw,file={state}/vars.fd", text)
            self.assertEqual(machine.agent.wait_ready(deadline, need_stage=False)["boot"], "boot-1")

            received = []
            with socket.socket(socket.AF_UNIX) as server:
                server.bind(str(machine.directory / "qmp.sock"))
                server.listen(1)

                def serve() -> None:
                    connection, _ = server.accept()
                    with connection, connection.makefile("rwb") as stream:
                        stream.write(b'{"QMP": {}}\n')
                        stream.flush()
                        for _ in range(2):
                            received.append(json.loads(stream.readline()))
                            stream.write(b'{"event": "RESET"}\n{"return": {}}\n')
                            stream.flush()

                thread = threading.Thread(target=serve, daemon=True)
                thread.start()
                machine.press_key()
                thread.join(5)
            self.assertEqual([request["execute"] for request in received], ["qmp_capabilities", "send-key"])
            machine.power_off(deadline)
        self.assert_clean()

    def test_answer_disc(self) -> None:
        target = self.root / "answer.iso"
        windows_vm.answer_disc(self.specs[SERVER], "test-value", target, Deadline(10))
        self.assertEqual(target.stat().st_mode & 0o777, 0o600)
        self.assertEqual(
            {file.name for file in (self.log / "disc").iterdir()},
            {"autounattend.xml", "bootstrap.ps1", "agent.ps1", "runner.ps1"},
        )
        self.assertNotIn("test-value", (self.log / "genisoimage").read_text(encoding="utf-8"))
        self.assertEqual(list(self.tmp.iterdir()), [])


class ProtocolTest(unittest.TestCase):
    IDENT = "0123456789abcdef" * 2

    def test_frame(self) -> None:
        for payload in (b"", b"{}", bytes(range(256)) * 10):
            data = windows_vm.frame(windows_vm.REQUEST_MARK, self.IDENT, payload)
            self.assertEqual((data[:1], data[-1:], data.count(b"\n")), (b"\n", b"\n", 2))
            line = data.strip(b"\n")
            for noisy in (line, line + b"\r", b"noise \xff" + line, line[:40] + line):
                self.assertEqual(windows_vm.unframe(windows_vm.REQUEST_MARK, noisy), (self.IDENT, payload))
            self.assertIsNone(windows_vm.unframe(windows_vm.RESPONSE_MARK, line), "方向不同")

    def test_damaged_frame(self) -> None:
        line = windows_vm.frame(windows_vm.RESPONSE_MARK, self.IDENT, b"content").strip(b"\n")
        for position in range(len(line)):
            changed = line[:position] + (b"1" if line[position : position + 1] != b"1" else b"2") + line[position + 1 :]
            self.assertIsNone(windows_vm.unframe(windows_vm.RESPONSE_MARK, changed), position)
            self.assertIsNone(windows_vm.unframe(windows_vm.RESPONSE_MARK, line[:position]), position)


class ReleaseSiteTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.stage = Path(temporary.name)
        (self.stage / "cases").mkdir()
        self.files = {"power.ps1": "\ufeffpower\n", "menu.ps1": "\ufeffmenu", "flags.json": "{}\n"}
        for name, text in {**self.files, "power.verify.ps1": "x", "cases/a.b.setup.ps1": "x"}.items():
            (self.stage / name).write_bytes(text.encode())
        self.site = windows_vm.ReleaseSite(self.stage)
        self.addCleanup(self.site.close)
        patch = mock.patch.dict(os.environ, {"no_proxy": "*"})
        patch.start()
        self.addCleanup(patch.stop)
        self.env = {name: url.replace("10.0.2.2", "127.0.0.1") for name, url in self.site.env.items()}

    def get(self, url: str) -> tuple[str, bytes]:
        with urllib.request.urlopen(url, timeout=10) as response:
            return response.geturl(), response.read()

    def test_latest(self) -> None:
        release = self.env["PROVISION_RELEASE_URL"]
        self.assertEqual(self.get(f"{release}/latest")[0], f"{release}/tag/v0.0.2")
        unknown = self.env["PROVISION_TEST_NO_LATEST_URL"]
        self.assertEqual(self.get(f"{unknown}/latest")[0], unknown)
        name = "download/v0.0.1/SHA256SUMS"
        self.assertEqual(self.get(f"{unknown}/{name}")[1], self.get(f"{release}/{name}")[1])

    def test_files(self) -> None:
        release, raw = self.env["PROVISION_RELEASE_URL"], self.env["PROVISION_RAW_URL"]
        for version in ("0.0.1", "0.0.2"):
            manifest = self.get(f"{release}/download/v{version}/SHA256SUMS")[1].decode()
            listed = {line[66:]: line[:64] for line in manifest.splitlines()}
            self.assertEqual(set(listed), {f"windows/{name}" for name in self.files})
            for name, text in self.files.items():
                content = self.get(f"{raw}/v{version}/windows/{name}")[1]
                self.assertEqual(hashlib.sha256(content).hexdigest(), listed[f"windows/{name}"])
                if version == "0.0.1" and name.endswith(".ps1"):
                    self.assertEqual(content.decode(), f"{text.rstrip()}\n# 0.0.1\n")
                else:
                    self.assertEqual(content.decode(), text)
                if name.endswith(".ps1"):
                    self.assertEqual(self.get(f"{release}/download/v{version}/{name}")[1], content)

    def test_absent(self) -> None:
        for path in ("download/v9.9.9/SHA256SUMS", "download/v0.0.2/power.verify.ps1", "download/v0.0.2/flags.json"):
            with self.subTest(path=path), self.assertRaises(urllib.error.HTTPError) as caught:
                self.get(f"{self.env['PROVISION_RELEASE_URL']}/{path}")
            self.assertEqual(caught.exception.code, 404)
            caught.exception.close()


class GuestFilesTest(unittest.TestCase):
    def test_answer_files(self) -> None:
        password = "a&b<c>\"d'"
        for platform, spec in windows_scripts.load_platforms(support.REPO).items():
            with self.subTest(platform=platform):
                spec = spec | {"image": "Windows & <Test>"}
                text = windows_vm.answer_file(spec, password)
                self.assertNotIn("@@", text)
                root = ElementTree.fromstring(text.encode())

                def values(name: str, tree: ElementTree.Element = root) -> list[str | None]:
                    return [element.text for element in tree.iter(UNATTEND + name)]

                self.assertIn("Windows & <Test>", values("Value"))
                self.assertEqual(values("Value").count(password), 2)
                user = windows_vm.user_name(spec)
                self.assertEqual(user, "Administrator" if "server" in platform else "provision")
                self.assertEqual(values("Username"), [user])
                self.assertEqual(values("Name"), [] if "server" in platform else [user])
                uefi = spec["firmware"] == "uefi-tpm"
                self.assertEqual(values("Type"), ["EFI", "MSR", "Primary"] if uefi else ["Primary", "Primary"])
                [target] = root.iter(UNATTEND + "InstallTo")
                self.assertEqual(values("PartitionID", target), ["3" if uefi else "2"])
                [command] = values("CommandLine")
                self.assertIn(windows_vm.ANSWER_LABEL, command)
                self.assertLess(len(command), 1024)

    def test_password(self) -> None:
        first, second = windows_vm.new_password(), windows_vm.new_password()
        self.assertNotEqual(first, second)
        self.assertGreaterEqual(len(first), 32)
        for file in windows_vm.GUEST.glob("*.xml"):
            for value in re.findall(r"<Value>(.*?)</Value>", file.read_text(encoding="utf-8")):
                self.assertRegex(value, r"\A@@[A-Z]+@@\Z", "範本不可有固定的密碼")

    def test_powershell_files(self) -> None:
        files = sorted(windows_vm.GUEST.glob("*.ps1"))
        self.assertEqual([file.name for file in files], ["agent.ps1", "bootstrap.ps1", "control.ps1", "runner.ps1"])
        for file in files:
            with self.subTest(file=file.name):
                content = file.read_bytes()
                self.assertTrue(content.startswith(codecs.BOM_UTF8))
                self.assertFalse(content.startswith(codecs.BOM_UTF8 * 2))
                self.assertNotIn(b"\r", content)

    def test_same_constants(self) -> None:
        """兩端的常數一致；PowerShell 的行為沒有在這裡驗證。"""
        agent = (windows_vm.GUEST / "agent.ps1").read_text(encoding="utf-8-sig")
        for line in (
            f"$Root = '{windows_vm.AGENT_ROOT}'",
            f"$StageLabel = '{windows_vm.STAGE_LABEL}'",
            f"$RequestMark = '{windows_vm.REQUEST_MARK.decode()}'",
            f"$ResponseMark = '{windows_vm.RESPONSE_MARK.decode()}'",
            "$HelloId = '0' * 32",
        ):
            self.assertIn(f"\n{line}\n", agent)
        bootstrap = (windows_vm.GUEST / "bootstrap.ps1").read_text(encoding="utf-8-sig")
        self.assertIn(f"\n$root = '{windows_vm.AGENT_ROOT}'\n", bootstrap)
        for label in (windows_vm.STAGE_LABEL, windows_vm.ANSWER_LABEL):
            self.assertLessEqual(len(label), 16, "Joliet 的卷標長度上限")


if __name__ == "__main__":
    unittest.main()
