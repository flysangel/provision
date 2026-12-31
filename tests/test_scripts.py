"""tools/scripts.py 的測試。"""

import hashlib
import tempfile
import unittest
from pathlib import Path

from tools import records, scripts

HEADER = "#!/usr/bin/env bash\n# provision:summary {summary}\n# provision:environments {environments}\n"
BODY = 'set -euo pipefail\n. "$(dirname "$0")/../lib/common.sh"\n'
FETCH = 'sh "$PROVISION_RUN_DIR/run.sh" --fetch '
LOAD = '. "$PROVISION_RUN_DIR/lib/{}.sh"\n'


class ScriptsTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.write("run.sh", '#!/bin/sh\nSUPPORTED_PLATFORMS="alpine-3.25 ubuntu-24.04"\n')
        self.write("lib/common.sh", "# common\n")

    def write(self, path, text):
        file = self.root / "linux" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode())

    def script(self, path, body="", summary="示範", environments="container vm", extra=""):
        header = HEADER.format(summary=summary, environments=environments)
        self.write(path, header + extra + BODY + body)
        self.write(scripts.verify_path(path), "echo 'state: a=b'\n")

    def case(self, path, text):
        file = self.root / "cases/linux" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode())

    def fingerprint(self, path):
        return scripts.fingerprint(self.root, scripts.load(self.root), path)

    def codes(self):
        return [(p.file, p.code) for p in scripts.scan(self.root)[1]]

    def test_reads_declaration(self):
        self.script("ubuntu/a.sh", extra="# provision:image-build yes\n")
        script = scripts.load(self.root)["ubuntu/a.sh"]
        self.assertEqual(
            (script.distro, script.summary, script.environments, script.image_build, script.calls),
            ("ubuntu", "示範", ("container", "vm"), True, ()),
        )

    def test_image_build_defaults_to_no(self):
        self.script("ubuntu/a.sh")
        self.assertFalse(scripts.load(self.root)["ubuntu/a.sh"].image_build)

    def test_verify_scripts_are_not_scripts(self):
        self.script("ubuntu/a.sh")
        self.assertEqual(scripts.script_paths(self.root), ["ubuntu/a.sh"])

    def test_bad_declarations(self):
        cases = {
            "空的說明": {"summary": ""},
            "說明含 tab": {"summary": "a\tb"},
            "沒有環境": {"environments": ""},
            "不認得的環境": {"environments": "container docker"},
            "重複的環境": {"environments": "vm vm"},
            "image-build 的值": {"extra": "# provision:image-build maybe\n"},
            "不認得的欄位": {"extra": "# provision:other x\n"},
        }
        for name, kwargs in cases.items():
            with self.subTest(name):
                self.script("ubuntu/a.sh", **kwargs)
                self.assertIn(("linux/ubuntu/a.sh", "declaration"), self.codes())

    def test_missing_header_and_shebang(self):
        self.write("ubuntu/a.sh", "echo\n")
        self.assertIn(("linux/ubuntu/a.sh", "declaration"), self.codes())

    def test_bad_name(self):
        self.script("ubuntu/Bad_name.sh")
        self.assertEqual(self.codes(), [("linux/ubuntu/Bad_name.sh", "declaration")])

    def test_image_build_requires_container(self):
        self.script("ubuntu/a.sh", environments="vm", extra="# provision:image-build yes\n")
        self.assertEqual(self.codes(), [("linux/ubuntu/a.sh", "image-build")])

    def test_calls(self):
        self.script("ubuntu/a.sh")
        self.script("ubuntu/b.sh")
        self.script(
            "ubuntu/c.sh",
            '# provision_run "$x"\nif provision_run ubuntu/a.sh; then provision_run "ubuntu/b.sh" x; fi\n'
            "provision_run \\\n  ubuntu/a.sh\n",
        )
        self.assertEqual(scripts.load(self.root)["ubuntu/c.sh"].calls, ("ubuntu/a.sh", "ubuntu/b.sh"))

    def test_bad_calls(self):
        self.script("alpine/x.sh")
        for body in (
            'provision_run "$name"\n',
            "provision_run ubuntu/$name.sh\n",
            "provision_run\n",
            "provision_run ubuntu/none.sh\n",
            "provision_run alpine/x.sh\n",
        ):
            with self.subTest(body):
                self.script("ubuntu/a.sh", body)
                self.assertEqual(self.codes(), [("linux/ubuntu/a.sh", "call")])

    def test_cycle(self):
        self.script("ubuntu/a.sh", "provision_run ubuntu/b.sh\n")
        self.script("ubuntu/b.sh", "provision_run ubuntu/a.sh\n")
        self.script("ubuntu/c.sh", "provision_run ubuntu/a.sh\n")
        self.assertEqual(self.codes(), [("linux/ubuntu/a.sh", "call"), ("linux/ubuntu/b.sh", "call")])
        with self.assertRaises(scripts.ScriptError):
            scripts.load(self.root)

    def test_self_call_is_a_cycle(self):
        self.script("ubuntu/a.sh", "provision_run ubuntu/a.sh\n")
        self.assertEqual(self.codes(), [("linux/ubuntu/a.sh", "call")])

    def test_fingerprint_inputs(self):
        self.script("ubuntu/a.sh")
        self.script("ubuntu/b.sh", "provision_run ubuntu/a.sh\n")
        self.script("ubuntu/c.sh", "provision_run ubuntu/b.sh\n")
        self.script("ubuntu/other.sh")
        self.write("lib/download.sh", "# download\n")

        def current():
            return scripts.fingerprint(self.root, scripts.load(self.root), "ubuntu/c.sh")

        original = current()
        self.assertEqual(original, current())
        for path, affects in {
            "ubuntu/c.sh": True,
            "ubuntu/c.verify.sh": True,
            "ubuntu/b.sh": True,
            "ubuntu/a.sh": True,
            "run.sh": True,
            "lib/common.sh": True,
            "ubuntu/a.verify.sh": False,
            "ubuntu/other.sh": False,
            "lib/download.sh": False,
        }.items():
            with self.subTest(path):
                file = self.root / "linux" / path
                content = file.read_bytes()
                file.write_bytes(content + b"# changed\n")
                self.assertEqual(current() != original, affects)
                file.write_bytes(content)

    def test_libraries(self):
        self.write("lib/system.sh", "# system\n")
        self.write("lib/ssh.sh", "# ssh\n")
        self.script("ubuntu/one.sh", FETCH + "lib/system.sh\n" + LOAD.format("system"))
        self.script(
            "ubuntu/two.sh",
            FETCH + '\\\n  lib/system.sh "lib/ssh.sh"\n' + LOAD.format("ssh") + "if true; then " + LOAD.format("system"),
        )
        self.script("ubuntu/none.sh", "# " + LOAD.format("system"))
        loaded = scripts.load(self.root)
        self.assertEqual(loaded["ubuntu/one.sh"].libraries, ("lib/system.sh",))
        self.assertEqual(loaded["ubuntu/two.sh"].libraries, ("lib/ssh.sh", "lib/system.sh"))
        self.assertEqual(loaded["ubuntu/none.sh"].libraries, ())

    def test_other_sources_are_not_libraries(self):
        self.script(
            "ubuntu/a.sh",
            ". /etc/os-release\n. /lib/lsb/init-functions\nsource /usr/lib/os-release\n"
            '. "$prefix/usr/lib/os-release"\n. "$file"\nfind . -path "$PROVISION_RUN_DIR/lib/x.sh"\n'
            "cat <<'EOF'\n. /etc/profile\n. ./settings\nEOF\n",
        )
        self.assertEqual(scripts.load(self.root)["ubuntu/a.sh"].libraries, ())

    def test_bad_libraries(self):
        self.write("lib/system.sh", "# system\n")
        fetch = FETCH + "lib/system.sh\n"
        cases = {
            "路徑不是字面值": fetch + '. "$PROVISION_RUN_DIR/lib/$name.sh"\n',
            "變數代表整個路徑": fetch + '. "$PROVISION_RUN_DIR/$library"\n',
            "沒有引號": fetch + ". $PROVISION_RUN_DIR/lib/system.sh\n",
            "使用 source": fetch + "source lib/system.sh\n",
            "相對於腳本": fetch + '. "$(dirname "$0")/../lib/system.sh"\n',
            "巢狀的命令替換": fetch + '. "$(cd "$(dirname "$0")/.." && pwd)/lib/system.sh"\n',
            "在其他命令之後": fetch + 'true && . "$PROVISION_RUN_DIR/lib/$name.sh"\n',
            "檔案不存在": FETCH + "lib/none.sh\n" + LOAD.format("none"),
            "沒有取得": LOAD.format("system"),
            "載入後才取得": LOAD.format("system") + fetch,
            "取得寫在註解": "# " + fetch + LOAD.format("system"),
            "取得其他檔案": FETCH + "lib/other.sh\n" + LOAD.format("system"),
        }
        for name, body in cases.items():
            with self.subTest(name):
                self.script("ubuntu/a.sh", body)
                self.assertEqual(self.codes(), [("linux/ubuntu/a.sh", "library")])

    def test_library_must_not_load_libraries(self):
        self.write("lib/system.sh", "# system\n")
        for body in (
            FETCH + "lib/system.sh\n" + LOAD.format("system"),
            LOAD.format("common"),
            '. "$(dirname "${BASH_SOURCE[0]}")/system.sh"\n',
            '. "${root}/lib/system.sh"\n',
        ):
            with self.subTest(body):
                self.write("lib/ssh.sh", body)
                self.assertEqual(self.codes(), [("linux/lib/ssh.sh", "library")])
        self.write("lib/ssh.sh", "# " + LOAD.format("system") + ". /etc/os-release\n")
        self.assertEqual(self.codes(), [])

    def test_scan_without_lib_directory(self):
        self.script("ubuntu/a.sh")
        (self.root / "linux/lib/common.sh").unlink()
        (self.root / "linux/lib").rmdir()
        self.assertEqual(self.codes(), [])

    def test_fingerprint_includes_loaded_libraries(self):
        for name in ("system", "ssh", "unused"):
            self.write(f"lib/{name}.sh", f"# {name}\n")
        self.script("ubuntu/a.sh", FETCH + "lib/system.sh\n" + LOAD.format("system"))
        self.script("ubuntu/b.sh", FETCH + "lib/ssh.sh\n" + LOAD.format("ssh") + "provision_run ubuntu/a.sh\n")
        original = self.fingerprint("ubuntu/b.sh")
        for name, affects in {"system": True, "ssh": True, "unused": False}.items():
            with self.subTest(name):
                self.write(f"lib/{name}.sh", "# changed\n")
                self.assertEqual(self.fingerprint("ubuntu/b.sh") != original, affects)
                self.write(f"lib/{name}.sh", f"# {name}\n")
        loaded = scripts.load(self.root)
        (self.root / "linux/lib/system.sh").unlink()
        with self.assertRaises(OSError):
            scripts.fingerprint(self.root, loaded, "ubuntu/b.sh")

    def test_fingerprint_includes_own_cases(self):
        self.script("ubuntu/a.sh")
        self.script("ubuntu/b.sh", "provision_run ubuntu/a.sh\n")
        seen = {self.fingerprint("ubuntu/b.sh")}
        # 新增與修改自己的案例檔，每次都改變指紋（US5-3）
        for name in ("b.json", "b.setup.sh"):
            for text in ("1\n", "2\n"):
                self.case(f"ubuntu/{name}", text)
                current = self.fingerprint("ubuntu/b.sh")
                self.assertNotIn(current, seen)
                seen.add(current)
        # 其他腳本的案例不影響，包含被串接的與同名的另一個發行版（US5-4）
        for path in ("ubuntu/a.json", "ubuntu/a.setup.sh", "ubuntu/new.json", "alpine/b.json"):
            with self.subTest(path):
                self.case(path, "1\n")
                self.assertEqual(self.fingerprint("ubuntu/b.sh"), current)

    def test_fingerprint_format(self):
        self.script("ubuntu/a.sh")

        def expected(*paths):
            lines = (f"{hashlib.sha256((self.root / p).read_bytes()).hexdigest()}  {p}\n" for p in paths)
            return hashlib.sha256("".join(lines).encode()).hexdigest()

        # 沒有函式檔與案例時，輸入與 001 相同
        files = ["linux/lib/common.sh", "linux/run.sh", "linux/ubuntu/a.sh", "linux/ubuntu/a.verify.sh"]
        self.assertEqual(self.fingerprint("ubuntu/a.sh"), expected(*files))
        self.case("ubuntu/a.json", "{}\n")
        self.case("ubuntu/a.setup.sh", "true\n")
        cases = ["cases/linux/ubuntu/a.json", "cases/linux/ubuntu/a.setup.sh"]
        self.assertEqual(self.fingerprint("ubuntu/a.sh"), expected(*cases, *files))

    def test_repo_records_are_valid(self):
        root = Path(__file__).parents[1]
        loaded, problems = scripts.scan(root)
        self.assertEqual([p for p in problems if p.code == "library"], [])
        # 001 到 005 的腳本。明列名稱而不掃描 records/，刪除紀錄也要失敗
        common = "demo-base demo-chain base baseline bigred boot-scripts network ssh sudo swap-off swap-on time"
        # 003 的腳本在兩個發行版都有
        common += " docker podman kubernetes hadolint helm k8s-tools kind krew kube-linter kubectl kustomize"
        common += " vcluster virtctl"
        # 004 的腳本在兩個發行版都有
        common += " gemini-cli go-task nodejs openjdk-11 openjdk-8"
        names = {
            "alpine": [*common.split(), "apk"],
            "ubuntu": [
                *common.split(),
                "apt",
                "cloud-init-remove",
                "locale",
                "netplan",
                "go",
                "hadoop-build",
                "python3",
                # 005 的腳本只有 Ubuntu 有
                *"lxqt xfce chrome vscode libreoffice intellij-idea gitkraken lens postman gpicview vlc".split(),
            ],
        }
        paths = [f"{distro}/{name}.sh" for distro in names for name in names[distro]]
        self.assertEqual([path for path in paths if path not in loaded], [])
        fingerprints = {path: scripts.fingerprint(root, loaded, path) for path in paths}
        checked = 0
        for platform in scripts.load_platforms(root):
            distro = platform.split("-")[0]
            for name in names[distro]:
                path = f"{distro}/{name}.sh"
                for environment in loaded[path].environments:
                    with self.subTest(path=path, environment=environment, platform=platform):
                        reason = records.missing_reason(root, path, environment, platform, fingerprints[path])
                        self.assertIsNone(reason)
                    checked += 1
        # 宣告的環境 × 系統版本：Alpine 一個版本 88 筆，Ubuntu 三個版本各 137 筆
        # （001、002 為 34 與 41 筆；003 的 13 支各宣告三種環境，每個版本再加 39 筆；
        # 004 的 5 支兩個發行版都有，各加 15 筆，Ubuntu 獨有的 3 支每個版本再加 9 筆；
        # 005 的 11 支各宣告三種環境，Ubuntu 每個版本再加 33 筆）
        self.assertEqual(checked, 499)

    def test_manifests(self):
        self.script("ubuntu/a.sh")
        self.script("alpine/a.sh")
        self.write("ubuntu/index.tsv", "path\n")
        lines = scripts.manifest(self.root).splitlines()
        self.assertEqual(
            [line.split("  ")[1] for line in lines],
            ["linux/alpine/a.sh", "linux/lib/common.sh", "linux/run.sh", "linux/ubuntu/a.sh", "linux/ubuntu/index.tsv"],
        )
        self.assertEqual(lines[1].split("  ")[0], hashlib.sha256(b"# common\n").hexdigest())
        self.assertEqual(
            [line.split("  ")[1] for line in scripts.set_manifest(self.root, "ubuntu", "1.0.0\n").splitlines()],
            ["lib/common.sh", "run.sh", "ubuntu/a.sh", "ubuntu/index.tsv", "VERSION"],
        )
        self.assertEqual(
            scripts.set_manifest(self.root, "ubuntu", "1.0.0\n").splitlines()[-1],
            f"{hashlib.sha256(b'1.0.0' + bytes([10])).hexdigest()}  VERSION",
        )

    def test_supported_platforms(self):
        self.assertEqual(scripts.supported_platforms(self.root), ["alpine-3.25", "ubuntu-24.04"])

    def test_repo_platforms_file(self):
        platforms = scripts.load_platforms(Path(__file__).parents[1])
        self.assertEqual(list(platforms), ["alpine-3.25", "ubuntu-22.04", "ubuntu-24.04", "ubuntu-26.04"])


if __name__ == "__main__":
    unittest.main()
