"""tools/cases.py 的測試。"""

import json
import tempfile
import unittest
from pathlib import Path

from tools import cases
from tools.scripts import Script, ScriptError

SETUP = "#!/usr/bin/env bash\n# 前置\n\nset -euo pipefail\necho ok\n"
FILE = "cases/linux/ubuntu/a.json"
SETUP_FILE = "cases/linux/ubuntu/a.setup.sh"


def case(**fields):
    return {"name": "basic", "environments": ["container", "vm"], **fields}


def login(**fields):
    return {"name": "console", "user": "bigred", "via": "console", "commands": [], **fields}


class CasesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.write("linux/run.sh", 'SUPPORTED_PLATFORMS="alpine-3.25 ubuntu-22.04 ubuntu-24.04"\n')
        self.scripts = {"ubuntu/a.sh": Script("ubuntu/a.sh", "示範", ("container", "vm"), False, ())}

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content if isinstance(content, bytes) else content.encode())

    def cases(self, *items, **document):
        self.write(FILE, json.dumps({"schema": 1, "cases": list(items), **document}))

    def load(self):
        return cases.load(self.root, "ubuntu/a.sh")

    def reasons(self, file=FILE):
        found = cases.problems(self.root, self.scripts)
        self.assertEqual({(p.file, p.code) for p in found} - {(file, "cases")}, set())
        return [p.reason for p in found]

    def assert_invalid(self, expected):
        """load 與 problems 都回報同一個問題。"""
        with self.assertRaises(ScriptError) as caught:
            self.load()
        self.assertIn(expected, str(caught.exception))
        self.assertIn(expected, "\n".join(self.reasons()))
        return str(caught.exception)

    def test_no_cases(self):
        self.assertEqual(self.load(), [])
        self.assertEqual(self.reasons(), [])

    def test_defaults(self):
        self.cases(case())
        self.assertEqual(self.load(), [cases.Case("basic", ("container", "vm"))])
        self.assertEqual(self.reasons(), [])

    def test_all_fields(self):
        self.write(SETUP_FILE, SETUP)
        self.cases(
            case(),
            case(
                name="full",
                environments=["vm"],
                platforms=["ubuntu-24.04"],
                setup=True,
                env={"PROVISION_BIGRED_PASSWORD": {"random": True}, "PROVISION_DNS": ""},
                expect="failure",
                reboot=True,
                logins=[
                    login(password="PROVISION_BIGRED_PASSWORD", commands=["id -u", "true"]),
                    login(name="public", password={"literal": "bigred"}),
                    login(name="key", via="ssh"),
                ],
            ),
            case(name="image", environments=["container"], compare_image=["sh", "-c", "true\ntrue"]),
        )
        self.assertEqual(self.reasons(), [])
        _, full, image = self.load()
        self.assertEqual(
            full,
            cases.Case(
                "full",
                ("vm",),
                ("ubuntu-24.04",),
                True,
                {"PROVISION_BIGRED_PASSWORD": cases.RANDOM, "PROVISION_DNS": ""},
                "failure",
                True,
                (
                    cases.Login("console", "bigred", "console", ("id -u", "true"), "PROVISION_BIGRED_PASSWORD"),
                    cases.Login("public", "bigred", "console", password_literal="bigred"),
                    cases.Login("key", "bigred", "ssh"),
                ),
            ),
        )
        self.assertEqual(image.compare_image, ("sh", "-c", "true\ntrue"))

    def test_invalid_documents(self):
        for content, expected in {
            b"\xff": "不是 UTF-8",
            b"{": "不是有效的 JSON",
            b"": "不是有效的 JSON",
            b"[" * 200000: "不是有效的 JSON",
            b'{"schema": 1, "schema": 1, "cases": []}': "重複的欄位",
            b"[]": "必須是物件",
            b'{"schema": 1}': "缺少欄位：cases",
            b'{"schema": 1, "cases": []}': "至少一個案例",
            b'{"schema": 1, "cases": {}}': "至少一個案例",
            b'{"schema": 1, "cases": [1]}': "cases[0]：必須是物件",
        }.items():
            with self.subTest(content[:40]):
                self.write(FILE, content)
                self.assert_invalid(expected)

    def test_invalid_schema(self):
        for value in (True, 1.0, "1", 2, None):
            with self.subTest(value):
                self.cases(case(), schema=value)
                self.assert_invalid("schema 必須是 1")
        self.cases(case(), other=1)
        self.assert_invalid("不認得的欄位")

    def test_invalid_case_fields(self):
        for fields, expected in (
            ({"name": "Bad"}, "name 必須符合"),
            ({"name": "a\n"}, "name 必須符合"),
            ({"name": 1}, "name 必須符合"),
            ({"environments": []}, "environments 必須是"),
            ({"environments": "vm"}, "environments 必須是"),
            ({"environments": [["vm"]]}, "environments 必須是"),
            ({"environments": ["vm", "vm"]}, "environments 有重複"),
            ({"environments": ["docker"]}, "不認得的實測環境：docker"),
            ({"platforms": []}, "platforms 必須是"),
            ({"platforms": None}, "platforms 必須是"),
            ({"platforms": ["alpine-3.25"]}, "platforms 必須是 ubuntu"),
            ({"setup": 1}, "setup 必須是 true 或 false"),
            ({"setup": True}, "缺少前置腳本"),
            ({"reboot": "true"}, "reboot 必須是 true 或 false"),
            ({"reboot": True}, "reboot 不能用於 container"),
            ({"expect": "fail"}, "expect 必須是"),
            ({"expect": []}, "expect 必須是"),
            ({"compare_image": ["true"]}, "compare_image 的環境"),
            ({"environments": ["container"], "compare_image": []}, "compare_image 必須是"),
            ({"environments": ["container"], "compare_image": "true"}, "compare_image 必須是"),
            ({"environments": ["container"], "compare_image": [1]}, "compare_image 必須是"),
            ({"environments": ["container"], "compare_image": [""]}, "compare_image 必須是"),
            ({"logins": {}}, "logins 必須是陣列"),
            ({"logins": [login(), login()]}, "logins 的 name 重複：console"),
            ({"environments": ["system-container"], "nesting": 1}, "nesting 必須是 true 或 false"),
            ({"environments": ["system-container"], "nesting": None}, "nesting 必須是 true 或 false"),
            ({"nesting": True}, "nesting 的環境"),
            ({"environments": ["system-container", "vm"], "nesting": True}, "nesting 的環境"),
            ({"environments": ["container"], "nesting": True}, "nesting 的環境"),
            ({"environments": ["vm"], "nesting": True}, "nesting 的環境"),
            ({"unknown": 1}, "不認得的欄位"),
        ):
            with self.subTest(fields):
                self.cases(case(**fields))
                self.assert_invalid(expected)

    def test_nesting(self):
        self.cases(
            case(name="nested", environments=["system-container"], nesting=True),
            case(name="plain", environments=["system-container"], nesting=False),
            case(name="omitted"),
        )
        self.assertEqual([c.nesting for c in self.load()], [True, False, False])

    def test_required_fields(self):
        for key in ("name", "environments"):
            with self.subTest(key):
                item = case()
                del item[key]
                self.cases(item)
                self.assert_invalid(f"缺少欄位：{key}")
        for key in ("name", "user", "via", "commands"):
            with self.subTest(f"logins.{key}"):
                item = login()
                del item[key]
                self.cases(case(logins=[item]))
                self.assert_invalid(f"缺少欄位：{key}")

    def test_duplicate_case_names(self):
        self.cases(case(), case())
        self.assert_invalid("案例的 name 重複：basic")

    def test_invalid_env(self):
        for env, expected in (
            ([], "env 必須是物件"),
            ({"OTHER": "x"}, "env 的名稱"),
            ({"PROVISION_": "x"}, "env 的名稱"),
            ({"PROVISION_A-B": "x"}, "env 的名稱"),
            ({"PROVISION_密碼": "x"}, "env 的名稱"),
            ({"PROVISION_A\n": "x"}, "env 的名稱"),
            ({"PROVISION_TEST_CASE": "x"}, "入口或實測工具的變數"),
            ({"PROVISION_RUN_DIR": "x"}, "入口或實測工具的變數"),
            ({"PROVISION_OS_RELEASE": "x"}, "入口或實測工具的變數"),
            ({"PROVISION_A": 1}, "env 的值"),
            ({"PROVISION_A": {"random": False}}, "env 的值"),
            ({"PROVISION_A": {"random": 1}}, "env 的值"),
            ({"PROVISION_A": {"random": True, "x": 1}}, "env 的值"),
            ({"PROVISION_A": "a\0b"}, "env 的值"),
            ({"PROVISION_A": "\ud800"}, "env 的值"),
        ):
            with self.subTest(env):
                self.cases(case(env=env))
                self.assert_invalid(expected)

    def test_invalid_logins(self):
        for item, expected in (
            (1, "必須是物件"),
            (login(name="../x"), "name 必須符合"),
            (login(user="-f"), "user 必須符合"),
            (login(user=""), "user 必須符合"),
            (login(via="telnet"), "via 必須是"),
            (login(via=[]), "via 必須是"),
            (login(commands="id"), "commands 必須是"),
            (login(commands=["a\nb"]), "commands 必須是"),
            (login(commands=[1]), "commands 必須是"),
            (login(via="ssh", password={"literal": "x"}), "password 只能用於 console"),
            (login(shell="bash"), "不認得的欄位"),
        ):
            with self.subTest(item):
                self.cases(case(logins=[item]))
                self.assert_invalid(expected)

    def test_rdp(self):
        keys = ["ctrl+space", "s", "3", "Return", "Return"]
        self.cases(
            case(),
            case(
                name="desktop",
                environments=["system-container", "vm"],
                env={"PROVISION_RDP_PASSWORD": {"random": True}},
                logins=[
                    login(name="typed", via="rdp", password="PROVISION_RDP_PASSWORD", input=keys),
                    login(name="public", via="rdp", password={"literal": "bigred"}),
                ],
            ),
        )
        self.scripts = {"ubuntu/a.sh": Script("ubuntu/a.sh", "示範", ("container", "system-container", "vm"), False, ())}
        self.assertEqual(self.reasons(), [])
        self.assertEqual(
            self.load()[1].logins,
            (
                cases.Login("typed", "bigred", "rdp", password="PROVISION_RDP_PASSWORD", keys=tuple(keys)),
                cases.Login("public", "bigred", "rdp", password_literal="bigred"),
            ),
        )

    def test_invalid_rdp(self):
        rdp = {"via": "rdp", "password": {"literal": "hunter2"}}
        only_input = "input 只能用於 rdp"
        bad_input = "input 必須是至少一個按鍵名稱"
        default = "不得使用預設密碼"
        for item, env, expected in (
            (login(via="rdp"), {}, "rdp 必須有 password"),
            (login(via="rdp", password="hunter2"), {}, "password 必須是"),
            (login(via="rdp", password={"literal": ""}), {}, "password 的值"),
            (login(input=["a"]), {}, only_input),
            (login(via="ssh", input=["a"]), {}, only_input),
            (login(**rdp, input=[]), {}, bad_input),
            (login(**rdp, input="a"), {}, bad_input),
            (login(**rdp, input=[1]), {}, bad_input),
            (login(**rdp, input=[""]), {}, bad_input),
            (login(**rdp, input=["a b"]), {}, bad_input),
            (login(**rdp, input=["a\n"]), {}, bad_input),
            (login(**rdp, input=["-a"]), {}, bad_input),
            (login(via="rdp", password={"literal": "bigred"}, input=["a"]), {}, default),
            (login(via="rdp", password="PROVISION_A", input=["a"]), {"PROVISION_A": "bigred"}, default),
        ):
            with self.subTest(item):
                self.cases(case(environments=["vm"], env=env, logins=[item]))
                self.assertNotIn("hunter2", self.assert_invalid(expected))
        self.cases(case(logins=[login(**rdp)]))
        self.assert_invalid("rdp 不能用於 container")

    def test_invalid_passwords_are_not_printed(self):
        for password in (
            "hunter2",
            {"literal": "hunter2\n"},
            {"literal": ["hunter2"]},
            {"literal": "hunter2", "x": 1},
            ["hunter2"],
            None,
            {"literal": ""},
            "PROVISION_LINES",
        ):
            with self.subTest(password):
                self.cases(case(env={"PROVISION_LINES": "hunter2\nx"}, logins=[login(password=password)]))
                self.assertNotIn("hunter2", self.assert_invalid("password"))
        self.cases(case(env={"PROVISION_A": ["hunter2"]}))
        self.assertNotIn("hunter2", self.assert_invalid("env 的值"))

    def test_repr_hides_values(self):
        self.cases(case(env={"PROVISION_A": "hunter2"}, logins=[login(password={"literal": "hunter2"})]))
        self.assertNotIn("hunter2", repr(self.load()))

    def test_coverage(self):
        self.cases(
            case(environments=["container"]),
            case(name="new", environments=["vm"], platforms=["ubuntu-24.04"]),
        )
        self.assertEqual(self.reasons(), ["vm 在 ubuntu-22.04 沒有案例"])
        self.assertEqual(len(self.load()), 2)

    def test_against_declaration(self):
        self.cases(case(environments=["container", "system-container", "vm"]))
        self.assertEqual(self.reasons(), ["案例 basic：腳本沒有宣告 system-container"])
        self.cases(case(), case(name="old", platforms=["ubuntu-20.04"]))
        self.assertEqual(self.reasons(), ["案例 old：不支援的系統版本 ubuntu-20.04"])

    def test_case_file_without_script(self):
        self.cases(case())
        self.scripts = {}
        self.assertEqual(self.reasons(), ["沒有對應的腳本 linux/ubuntu/a.sh"])

    def test_setup_without_case(self):
        self.write(SETUP_FILE, SETUP)
        self.assertEqual(self.reasons(SETUP_FILE), ["沒有對應的案例檔"])
        self.cases(case())
        self.assertEqual(self.reasons(SETUP_FILE), ["沒有案例使用這個前置腳本"])

    def test_setup_header(self):
        self.cases(case(setup=True))
        shebang = "第一行必須是 #!/usr/bin/env bash"
        strict = "第一個指令必須是 set -euo pipefail"
        for content, expected in (
            (SETUP, []),
            (SETUP.replace("#!/usr/bin/env bash", "#!/bin/bash"), [shebang]),
            (SETUP.replace("# 前置", "echo first"), [strict]),
            (SETUP.replace("-euo", "-eu"), [strict]),
            (SETUP.replace("\n", "\r\n"), [shebang, strict]),
            ("", [shebang, strict]),
            (b"\xff\n", [shebang, strict]),
        ):
            with self.subTest(content):
                self.write(SETUP_FILE, content)
                self.assertEqual(self.reasons(SETUP_FILE), expected)

    def test_unexpected_files(self):
        for path in ("x.json", "debian/a.json", "ubuntu/a.sh", "ubuntu/a.verify.sh", "ubuntu/sub/a.json"):
            with self.subTest(path):
                file = f"cases/linux/{path}"
                self.write(file, "{}")
                self.assertEqual(self.reasons(file), ["不認得的檔案"])
                (self.root / file).unlink()


if __name__ == "__main__":
    unittest.main()
