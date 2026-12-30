"""VM 層的測試：QEMU、SSH 等命令都是替身（US2-6、US2-12）。"""

import hashlib
import io
import os
import re
import shlex
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import environments
from tools.environments import CreateFailed, Deadline, RebootFailed, Timeout, vm

CONTENT = b"cloud image\n"
END = "--END--\n"
# 含系統路徑的片段；保留原始內容，同一個測試才能重複替換路徑
SNIPPETS = {name: getattr(vm, name) for name in ("BOOT_ID", "WORK", "COLLECT", "REBOOT", "READY")}


@support.posix_only
class VirtualMachineTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.bin, self.log, self.tmp = (self.root / name for name in ("bin", "log", "tmp"))
        for directory in (self.bin, self.log, self.tmp):
            directory.mkdir()
        self.images = self.root / "cache" / "provision" / "images"
        self.upstream = self.root / "image.qcow2"
        self.upstream.write_bytes(CONTENT)

        environ = {
            "PATH": f"{self.bin}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
            "XDG_CACHE_HOME": str(self.root / "cache"),
            "TMPDIR": str(self.tmp),
            "no_proxy": "*",
        }
        for patch in (
            mock.patch.dict(os.environ, environ),
            mock.patch.object(tempfile, "tempdir", str(self.tmp)),
            mock.patch.object(vm, "RETRY_SECONDS", 0.02),
            mock.patch.object(vm, "POLL_SECONDS", 0.02),
        ):
            patch.start()
            self.addCleanup(patch.stop)

        self.stub("qemu-img", ': >"$8"')
        self.stub("ssh-keygen", 'for last; do :; done\necho private >"$last"\necho "ssh-ed25519 $last" >"$last.pub"')
        self.stub("cloud-localds", ': >"$1"\ncat "$2" >>"$LOG/user-data"\ncat "$3" >>"$LOG/meta-data"')
        self.stub("qemu-system-x86_64", 'echo $$ >>"$LOG/pids"\nexec sleep 60')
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

    def stub_ssh(self, login: str = '[ -s "$LOG/pids" ] || exit 255', copy: str = "exit 0") -> None:
        self.stub(
            "ssh",
            "for last; do :; done\n"
            'case "$last" in\n'
            f"true) {login} ;;\n"
            "*cloud-init*) exit 0 ;;\n"
            f'*"tar -xf"*) cat >"$LOG/copy.tar"; {copy} ;;\n'
            "*) echo out; echo err >&2; exit 3 ;;\n"
            "esac",
        )

    def calls(self, name: str) -> list[list[str]]:
        file = self.log / name
        if not file.exists():
            return []
        return [call.split("\n")[:-1] for call in file.read_text(encoding="utf-8").split(END)[:-1]]

    def spec(self, **changes: str) -> dict:
        return {
            "vm": {
                "url": self.upstream.as_uri(),
                "algorithm": "sha256",
                "checksum": hashlib.sha256(CONTENT).hexdigest(),
                "user": "ubuntu",
                "elevate": "sudo",
            }
            | changes
        }

    def create(self, seconds: float = 30, **changes: str) -> vm.VirtualMachineSession:
        session = vm.VirtualMachine().create("ubuntu-24.04", self.spec(**changes), Deadline(seconds))
        self.addCleanup(session.close)
        return session

    def assert_clean(self) -> None:
        """沒有留下暫存目錄與 QEMU 程序。"""
        self.assertEqual(list(self.tmp.iterdir()), [])
        pids = self.log / "pids"
        for pid in pids.read_text(encoding="utf-8").split() if pids.exists() else []:
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid), 0)

    def test_interface(self) -> None:
        environment = environments.get("vm")
        self.assertIsInstance(environment, vm.VirtualMachine)
        self.assertEqual((environment.name, environment.default_timeout), ("vm", 1800))

    def test_missing_tools(self) -> None:
        access = os.access
        for name in ("qemu-img", "ssh"):
            (self.bin / name).unlink()
        for kvm, expected in ((True, []), (False, ["/dev/kvm"])):
            with (
                self.subTest(kvm=kvm),
                mock.patch.dict(os.environ, {"PATH": str(self.bin)}),
                mock.patch("os.access", lambda path, mode, kvm=kvm: kvm if path == vm.KVM else access(path, mode)),
            ):
                self.assertEqual(vm.VirtualMachine().missing_tools(), ["qemu-img", "ssh", *expected])
        self.assertEqual(list(self.log.iterdir()), [], "不可執行實測工具")

    def test_create_arguments(self) -> None:
        checksum = hashlib.sha512(CONTENT).hexdigest()
        session = self.create(algorithm="sha512", checksum=checksum)
        self.assertEqual(session.image, f"sha512:{checksum}")
        self.assertEqual(session.base, "/opt/provision-test")

        image = self.images / f"{checksum[:16]}-image.qcow2"
        self.assertEqual(image.read_bytes(), CONTENT)
        [directory] = self.tmp.iterdir()
        self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
        [overlay] = self.calls("qemu-img")
        self.assertEqual(
            overlay,
            ["create", "-f", "qcow2", "-F", "qcow2", "-b", str(image), str(directory / "overlay.qcow2"), "20G"],
        )

        [qemu] = self.calls("qemu-system-x86_64")
        self.assertIn("-enable-kvm", qemu)
        self.assertIn(f"file={directory}/overlay.qcow2,if=virtio,format=qcow2", qemu)
        self.assertIn(f"file={directory}/seed.img,if=virtio,format=raw,readonly=on", qemu)
        self.assertNotIn(str(image), " ".join(qemu))
        self.assertIn(f"socket,path={directory}/qga.sock,server=on,wait=off,id=qga0", qemu)
        channel = qemu.index("virtserialport,chardev=qga0,name=org.qemu.guest_agent.0")
        self.assertLess(qemu.index("virtio-serial-pci"), channel, "匯流排要在通道之前")
        ssh = self.calls("ssh")[0]
        self.assertIn("ServerAliveInterval=15", ssh)
        self.assertNotIn("-tt", ssh)
        port = ssh[ssh.index("-p") + 1]
        self.assertIn(f"user,id=net0,hostfwd=tcp:127.0.0.1:{port}-:22", qemu)
        self.assertEqual(ssh[ssh.index("-i") + 1], str(directory / "key"))
        self.assertEqual(ssh[-2:], ["ubuntu@127.0.0.1", "true"])
        self.assertIn("cloud-init status --wait", self.calls("ssh")[-1][-1])

        user_data = (self.log / "user-data").read_text(encoding="utf-8")
        self.assertTrue(user_data.startswith("#cloud-config\n"))
        self.assertIn(f'ssh_authorized_keys: ["ssh-ed25519 {directory}/key"]\n', user_data)
        self.assertIn("ssh_pwauth: false\n", user_data)

        session.close()
        self.assert_clean()
        session.close()

    def test_copy(self) -> None:
        source = self.root / "source"
        (source / "lib").mkdir(parents=True)
        (source / "run.sh").write_text("run\n", encoding="utf-8")
        (source / "run.sh").chmod(0o755)
        (source / "lib" / "a b.sh").write_text("lib\n", encoding="utf-8")
        (source / "lib" / "a b.sh").chmod(0o644)
        self.create(user="alpine", elevate="doas").copy(source, "with space", Deadline(30))

        *_, destination, remote = self.calls("ssh")[-1]
        self.assertEqual(destination, "alpine@127.0.0.1")
        target = "'/opt/provision-test/with space'"
        self.assertEqual(
            shlex.split(remote), ["doas", "sh", "-c", f"mkdir -p {target} && tar -xf - -C {target}"]
        )
        with tarfile.open(fileobj=io.BytesIO((self.log / "copy.tar").read_bytes())) as tar:
            members = {os.path.normpath(member.name): member for member in tar.getmembers()}
        self.assertEqual(set(members), {".", "run.sh", "lib", "lib/a b.sh"})
        self.assertEqual((members["run.sh"].mode, members["lib/a b.sh"].mode), (0o755, 0o644))
        self.assertEqual({(m.uid, m.gid, m.uname, m.gname) for m in members.values()}, {(0, 0, "root", "root")})

    def test_copy_failure(self) -> None:
        self.stub_ssh(copy="echo 'disk full' >&2; exit 1")
        source = self.root / "source"
        source.mkdir()
        with self.create() as session, self.assertRaisesRegex(CreateFailed, "disk full"):
            session.copy(source, "files", Deadline(30))
        self.assert_clean()

    def test_run(self) -> None:
        for elevate in ("sudo", "doas"):
            with self.subTest(elevate=elevate), self.create(elevate=elevate) as session:
                command = ["bash", "-c", "echo \"$A\" 'x  y'; echo $B"]
                result = session.run(command, {"A": "b c", "B": "$HOME"}, Deadline(30))
                self.assertEqual((result.returncode, result.stdout, result.stderr), (3, "out\n", "err\n"))
                remote = self.calls("ssh")[-1][-1]
                self.assertEqual(shlex.split(remote), [elevate, "env", "A=b c", "B=$HOME", *command])

    def test_every_create_is_new(self) -> None:
        self.create()
        self.upstream.unlink()  # 第二次 MUST 使用快取
        self.create()
        overlays = self.calls("qemu-img")
        self.assertEqual(overlays[0][6], overlays[1][6])
        self.assertNotEqual(overlays[0][7], overlays[1][7])
        keys = [call[-1] for call in self.calls("ssh-keygen")]
        self.assertEqual(len(set(keys)), 2)
        self.assertEqual(len(list(self.tmp.iterdir())), 2)
        lines = (self.log / "meta-data").read_text(encoding="utf-8").splitlines()
        self.assertEqual(len({line for line in lines if line.startswith("instance-id: ")}), 2)

    def test_checksum_mismatch(self) -> None:
        with self.assertRaisesRegex(CreateFailed, "校驗碼"):
            self.create(checksum="0" * 64)
        self.assertEqual(list(self.images.iterdir()), [])
        self.assertEqual(self.calls("qemu-img"), [])
        self.assert_clean()

    def test_download_over_http(self) -> None:
        with support.ReleaseServer() as server:
            server.publish("1.0.0", {"image.qcow2": CONTENT.decode()})
            base = f"{server.env['PROVISION_RAW_URL']}/v1.0.0/linux"
            with self.assertRaises(CreateFailed):
                self.create(url=f"{base}/absent.qcow2")
            self.assertEqual(list(self.images.iterdir()), [])
            self.create(url=f"{base}/image.qcow2")
        [image] = self.images.iterdir()
        self.assertEqual(image.read_bytes(), CONTENT)

    def test_wrong_cache_is_replaced(self) -> None:
        self.images.mkdir(parents=True)
        image = self.images / f"{hashlib.sha256(CONTENT).hexdigest()[:16]}-image.qcow2"
        image.write_bytes(b"broken")
        self.create()
        self.assertEqual(image.read_bytes(), CONTENT)
        self.assertEqual(list(self.images.iterdir()), [image])

    def test_timeout_leaves_nothing(self) -> None:
        for login in ("exit 255", "exec sleep 60"):
            with self.subTest(login=login):
                self.stub_ssh(login=login)
                with self.assertRaises(Timeout):
                    self.create(seconds=0.8)
                self.assertTrue((self.log / "pids").exists(), "QEMU 應已啟動")
                self.assert_clean()

    def test_hung_login_is_retried(self) -> None:
        self.stub_ssh(login='[ -e "$LOG/tried" ] || { : >"$LOG/tried"; exec sleep 60; }')
        with mock.patch.object(vm, "ATTEMPT_SECONDS", 0.5):
            self.create()

    def test_interrupt_leaves_nothing(self) -> None:
        started = []

        def interrupt(session: vm.VirtualMachineSession, *_: object) -> None:
            started.append(session._qemu)
            raise KeyboardInterrupt

        with mock.patch.object(vm.VirtualMachineSession, "_until", interrupt), self.assertRaises(KeyboardInterrupt):
            self.create()
        self.assertIsNotNone(started[0].returncode)
        self.assert_clean()

    def test_qemu_exits_early(self) -> None:
        self.stub("qemu-system-x86_64", "echo 'kvm denied' >&2\nexit 1")
        with self.assertRaisesRegex(CreateFailed, "kvm denied"):
            self.create()
        self.assert_clean()

    def test_tool_failure(self) -> None:
        self.stub("cloud-localds", "echo 'no genisoimage' >&2\nexit 1")
        with self.assertRaisesRegex(CreateFailed, "no genisoimage"):
            self.create()
        self.assertEqual(self.calls("qemu-system-x86_64"), [])
        self.assert_clean()

    def test_close_kills_stubborn_qemu(self) -> None:
        # 忽略的訊號在 exec 之後仍然忽略
        self.stub("qemu-system-x86_64", "trap '' TERM\necho $$ >>\"$LOG/pids\"\nexec sleep 60")
        session = self.create()
        with mock.patch.object(vm, "STOP_SECONDS", 0.1):
            session.close()
        self.assert_clean()

    def target(self, before: str = "", **changes: str) -> vm.VirtualMachineSession:
        """ssh 的替身在本機實際執行遠端命令；系統的路徑改到暫存目錄。before 在執行前插入。"""
        if shutil.which("setsid") is None:
            self.skipTest("沒有 setsid")
        fake = self.root / "target"
        self.boot_id = fake / "proc" / "sys" / "kernel" / "random" / "boot_id"
        for directory in (self.boot_id.parent, fake / "run" / "systemd" / "system", fake / "etc"):
            directory.mkdir(parents=True, exist_ok=True)
        self.boot_id.write_text("first\n", encoding="utf-8")
        (fake / "etc" / "resolv.conf").write_text("nameserver 10.0.2.3\n", encoding="utf-8")

        for name, original in SNIPPETS.items():
            text = re.sub(r"/(?:proc|run|etc)/", lambda match: f"{fake}{match[0]}", original)
            patch = mock.patch.object(vm, name, text)
            patch.start()
            self.addCleanup(patch.stop)
        patch = mock.patch.object(vm.VirtualMachineSession, "base", str(fake / "base"))
        patch.start()
        self.addCleanup(patch.stop)

        for name in ("sudo", "doas"):
            self.stub(name, 'exec "$@"')
        self.stub("ip", "echo 'default via 10.0.2.2 dev eth0'")
        self.stub("systemctl", "echo running")
        self.stub(
            "ssh",
            "for last; do :; done\n"
            'case "$last" in true | *cloud-init*) exit 0 ;; esac\n'
            f'{before}\nexec sh -c "$last"',
        )
        return self.create(**changes)

    def test_put(self) -> None:
        session = self.target()
        data = b"A='secret value'\n\0\xff"
        session.put("values/env", b"longer old content" * 9, Deadline(30))
        session.put("values/env", data, Deadline(30))
        file = Path(session.base) / "values" / "env"
        self.assertEqual(file.read_bytes(), data)
        self.assertEqual((file.stat().st_mode & 0o777, file.parent.stat().st_mode & 0o777), (0o600, 0o700))
        self.assertNotIn("secret", (self.log / "ssh").read_text(encoding="utf-8"))

        self.stub("sudo", "echo 'disk full' >&2; exit 1")
        with self.assertRaisesRegex(CreateFailed, "disk full"):
            session.put("env", b"", Deadline(30))

    def test_run_script(self) -> None:
        for elevate in ("sudo", "doas"):
            with self.subTest(elevate=elevate), self.target(elevate=elevate) as session:
                command = ["sh", "-c", 'umask; echo "$A"; echo err >&2; exit 255']
                result = session.run_script(command, {"A": "b  $c"}, Deadline(30))
                self.assertEqual(result.returncode, 255, "腳本的結束碼不可當成連線中斷")
                mask, output = result.stdout.split("\n", 1)
                self.assertEqual((int(mask, 8), output, result.stderr), (0o022, "b  $c\n", "err\n"))
                for directory in Path(session.base).iterdir():
                    self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
                    self.assertEqual({file.stat().st_mode & 0o777 for file in directory.iterdir()}, {0o600})

    def test_run_script_starts_once(self) -> None:
        """啟動後連線中斷或停住時重試，但腳本只執行一次。"""
        for ending in ("exit 255", "exec sleep 60"):
            with self.subTest(ending=ending), mock.patch.object(vm, "ATTEMPT_SECONDS", 1.5):
                for name in ("ssh", "dropped", "count"):
                    (self.log / name).unlink(missing_ok=True)
                session = self.target(
                    'case "$last" in *setsid*)\n'
                    f'[ -e "$LOG/dropped" ] || {{ : >"$LOG/dropped"; sh -c "$last"; {ending}; }} ;;\nesac'
                )
                command = ["sh", "-c", 'echo x >>"$1"', "sh", str(self.log / "count")]
                self.assertEqual(session.run_script(command, {}, Deadline(30)).returncode, 0)
                self.assertEqual((self.log / "count").read_text(encoding="utf-8"), "x\n")
                starts = [call for call in self.calls("ssh") if any("setsid" in line for line in call)]
                self.assertEqual(len(starts), 2)

    def test_run_script_reconnects(self) -> None:
        session = self.target(
            'case "$last" in *"kill -0"*)\n'
            'echo >>"$LOG/polls"; [ "$(wc -l <"$LOG/polls")" -gt 2 ] || exit 255 ;;\nesac'
        )
        result = session.run_script(["sh", "-c", "sleep 0.3; echo done; exit 4"], {}, Deadline(30))
        self.assertEqual((result.returncode, result.stdout), (4, "done\n"))

    def test_run_script_vanishes(self) -> None:
        """背景程序被終止或系統意外重開機時，不等到時限用完。"""
        session = self.target()
        for command in ('echo before; kill -9 "$PPID"', 'echo before; echo other >"$1"; exec sleep 5'):
            with self.subTest(command=command):
                result = session.run_script(["sh", "-c", command, "sh", str(self.boot_id)], {}, Deadline(30))
                self.assertEqual((result.returncode, result.stdout), (1, "before\n"))
                self.assertIn("沒有留下結束碼", result.stderr)

    def test_run_script_cannot_start(self) -> None:
        session = self.target()
        self.stub("sudo", "echo 'not allowed' >&2; exit 1")
        result = session.run_script(["true"], {}, Deadline(30))
        self.assertEqual((result.returncode, result.stderr), (1, "not allowed\n"))

    def test_run_script_timeout(self) -> None:
        with self.assertRaises(Timeout):
            self.target().run_script(["sleep", "3"], {}, Deadline(0.8))

    def test_qemu_exits_later(self) -> None:
        session = self.target()
        session._qemu.kill()
        session._qemu.wait()
        with self.assertRaisesRegex(CreateFailed, "QEMU"):
            session.run_script(["true"], {}, Deadline(30))
        with self.assertRaisesRegex(RebootFailed, "QEMU"):
            session.reboot(Deadline(30))

    def test_reboot(self) -> None:
        session = self.target()
        # 識別碼過一會才改變，期間不可再次要求重開機
        self.stub("reboot", f"(sleep 0.3; echo $$ >{shlex.quote(str(self.boot_id))}) >/dev/null 2>&1 &")
        self.stub("ip", '[ -e "$LOG/routed" ] && echo "default via 10.0.2.2 dev eth0"\n: >"$LOG/routed"')
        self.stub(
            "systemctl", '[ -e "$LOG/booted" ] || { : >"$LOG/booted"; echo starting; exit 1; }\necho degraded; exit 1'
        )
        for count in (1, 2):
            before = self.boot_id.read_text(encoding="utf-8")
            session.reboot(Deadline(30))
            self.assertNotEqual(self.boot_id.read_text(encoding="utf-8"), before)
            self.assertEqual(len(self.calls("reboot")), count)
            self.assertIn("cloud-init status --wait", self.calls("ssh")[-1][-1])
        self.assertEqual(len(self.calls("ip")), 4, "第一次沒有路由、第二次還在開機，之後各一次")

    def test_reboot_openrc(self) -> None:
        session = self.target()
        self.stub("reboot", f"echo $$ >{shlex.quote(str(self.boot_id))}")
        run = self.root / "target" / "run"
        shutil.rmtree(run / "systemd")
        (run / "openrc" / "rc.starting").mkdir(parents=True)
        (run / "openrc" / "softlevel").write_text("default\n", encoding="utf-8")
        with mock.patch.object(vm, "REBOOT_SECONDS", 1), self.assertRaises(RebootFailed):
            session.reboot(Deadline(30))
        (run / "openrc" / "rc.starting").rmdir()
        session.reboot(Deadline(30))

    def test_reboot_failure(self) -> None:
        session = self.target()
        self.stub("reboot", "exit 1")
        with mock.patch.object(vm, "REBOOT_SECONDS", 0.5), self.assertRaises(RebootFailed):
            session.reboot(Deadline(30))
        with self.assertRaises(Timeout):
            session.reboot(Deadline(0.5))

    def test_login(self) -> None:
        done = subprocess.CompletedProcess([], 0, "", "")
        for elevate, console in (
            ("sudo", ["script", "-qec", "login bigred", "/dev/null"]),
            ("doas", ["login", "bigred"]),
        ):
            with (
                self.subTest(elevate=elevate),
                self.create(elevate=elevate) as session,
                mock.patch.object(vm.VirtualMachineSession, "run", return_value=done),
                mock.patch.object(vm.terminal, "interact", return_value=done) as interact,
            ):
                self.assertIs(session.login("bigred", "console", "secret", ["id"], Deadline(30)), done)
                command, password, commands, _ = interact.call_args.args
                self.assertEqual((password, commands), ("secret", ["id"]))
                self.assertEqual(command[:4], ["ssh", "-tt", "-e", "none"])
                self.assertIn("BatchMode=yes", command)
                self.assertEqual(shlex.split(command[-1]), [elevate, *console])
                self.assertNotIn("secret", " ".join(command))

                session.login("bigred", "ssh", None, [], Deadline(30))
                remote = shlex.split(interact.call_args.args[0][-1])
                self.assertEqual(remote[:3], [elevate, "ssh", "-tt"])
                self.assertEqual(remote[-1], "bigred@127.0.0.1")

    def test_login_rdp(self) -> None:
        done = subprocess.CompletedProcess([], 0, "", "")
        with self.create() as session, mock.patch.object(vm.rdp, "login", return_value=done) as login:
            deadline = Deadline(30)
            self.assertIs(session.login("bigred", "rdp", "test-value", ["id"], deadline, ["a"]), done)
            target, forward, *rest = login.call_args.args
            self.assertIs(target, session)
            self.assertEqual(rest, ["bigred", "test-value", ["id"], ["a"], deadline])
            # 選項與一般連線相同；-W 在主機名稱之前，主機名稱之後沒有遠端命令
            options = session._ssh("true")[1:-2]
            self.assertEqual(forward, ["ssh", *options, "-W", "127.0.0.1:3389", "ubuntu@127.0.0.1"])


if __name__ == "__main__":
    unittest.main()
