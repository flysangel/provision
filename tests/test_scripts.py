"""tools/scripts.py 的測試。"""

import hashlib
import tempfile
import unittest
from pathlib import Path

from tools import scripts

HEADER = "#!/usr/bin/env bash\n# provision:summary {summary}\n# provision:environments {environments}\n"
BODY = 'set -euo pipefail\n. "$(dirname "$0")/../lib/common.sh"\n'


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
