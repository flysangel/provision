"""lib/kubernetes.sh：次版本、要做的動作、金鑰的指紋與設定檔。"""

import os
import re
import subprocess
import tempfile
import tomllib
import unittest
from pathlib import Path

from tests.support import REPO, posix_only

LINUX = REPO / "linux"
LOAD = "".join(f'. "$PROVISION_RUN_DIR/lib/{name}.sh"\n' for name in ("common", "system", "kubernetes"))
PACKAGES = ("kubeadm", "kubelet", "kubectl", "cri-o", "cri-tools")
KEYS = {
    "Kubernetes": "DE15B14486CD377B9E876E1A234654DA9A296436",
    "CRI-O": "85B67D5C50100B1AC8CEFE49CBA9C85640A2B579",
}


@posix_only
class KubernetesLibraryTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()

    def bash(self, body: str, *args: str, **env: str) -> subprocess.CompletedProcess:
        clean = {name: value for name, value in os.environ.items() if not name.startswith("PROVISION_")}
        return subprocess.run(
            ["bash", "-c", f"set -euo pipefail\n{LOAD}{body}", "test", *args],
            env=clean | {"PROVISION_RUN_DIR": str(LINUX.resolve()), "LC_ALL": "C.UTF-8"} | env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )

    # 帶入的次版本

    def version(self, **env: str) -> subprocess.CompletedProcess:
        return self.bash('target=$(provision_kubernetes_version); echo "$target"', **env)

    def test_default_version(self) -> None:
        self.assertEqual(self.version().stdout, "1.37\n")
        self.assertEqual(self.version(PROVISION_KUBERNETES_VERSION="").stdout, "1.37\n")
        text = (LINUX / "lib/kubernetes.sh").read_text(encoding="utf-8")
        self.assertEqual(re.findall(r"^PROVISION_KUBERNETES_DEFAULT=(.*)$", text, re.MULTILINE), ["1.37"])

    def test_accepted_versions(self) -> None:
        for value in ("1.36", "1.0", "1.100"):
            with self.subTest(value):
                self.assertEqual(self.version(PROVISION_KUBERNETES_VERSION=value).stdout, f"{value}\n")

    def test_refused_versions(self) -> None:
        for value in ("1", "1.", "1.036", "1.37.4", "v1.37", "2.0", "1.37 ", " 1.37", "1.37\n", "1.37\n1.36", "latest"):
            with self.subTest(value):
                result = self.version(PROVISION_KUBERNETES_VERSION=value)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn("PROVISION_KUBERNETES_VERSION", result.stderr)

    # 要做的動作

    def action(self, installed: dict[str, str], **env: str) -> subprocess.CompletedProcess:
        lines = "".join(f"{name} {version}\n" for name, version in installed.items())
        body = '_provision_kubernetes_installed() { printf %s "$INSTALLED"; }\n'
        body += 'target=$(provision_kubernetes_version)\naction=$(provision_kubernetes_action "$target")\necho "$action"'
        return self.bash(body, INSTALLED=lines, **env)

    def test_actions(self) -> None:
        def all_at(version: str, **changes: str) -> dict[str, str]:
            return dict.fromkeys(PACKAGES, version) | {name.replace("_", "-"): v for name, v in changes.items()}

        def without(name: str) -> dict[str, str]:
            return {key: value for key, value in all_at("1.37.4-1.1").items() if key != name}

        stop = None
        for label, installed, unspecified, explicit in (
            ("沒有", {}, "install", "install"),
            ("只有 cri-tools", {"cri-tools": "1.36.0-1.1"}, "install", "install"),
            ("全部是目標", all_at("1.37.1-1.1"), "skip", "skip"),
            ("修補版本不同", all_at("1.37.4-r0", cri_o="1.37.5-r1"), "skip", "skip"),
            ("cri-tools 不比對", all_at("1.37.4-r0", cri_tools="1.36.0-r2"), "skip", "skip"),
            ("缺少 cri-o", without("cri-o"), "complete", "complete"),
            ("缺少 cri-tools", without("cri-tools"), "complete", "complete"),
            ("全部是別的", all_at("1.36.8-1.1"), stop, "replace"),
            ("只有一個是別的", all_at("1.37.4-1.1", cri_o="1.36.10-1.1"), stop, "replace"),
            ("不齊全且是別的", {"kubectl": "1.38.0-1.1"}, stop, "replace"),
            ("前綴相同的次版本", all_at("1.370.0-1.1"), stop, "replace"),
        ):
            for env, expected in (
                ({}, unspecified),
                ({"PROVISION_KUBERNETES_VERSION": ""}, unspecified),
                ({"PROVISION_KUBERNETES_VERSION": "1.37"}, explicit),
            ):
                with self.subTest(label, env=env):
                    result = self.action(installed, **env)
                    if expected is stop:
                        self.assertEqual((result.returncode, result.stdout), (1, ""))
                    else:
                        self.assertEqual((result.returncode, result.stdout), (0, f"{expected}\n"), result.stderr)

    def test_stop_message(self) -> None:
        result = self.action(dict.fromkeys(PACKAGES, "1.36.8-1.1"))
        self.assertTrue(result.stderr.startswith("錯誤："))
        for text in ("kubeadm 1.36.8-1.1", "cri-o 1.36.8-1.1", "預設是 1.37", "PROVISION_KUBERNETES_VERSION=1.37"):
            self.assertIn(text, result.stderr)

    # 簽章金鑰

    def check_key(self, name: str, listing: str, code: int = 0) -> subprocess.CompletedProcess:
        stub = 'gpg() { printf %s "$LISTING"; return "$CODE"; }\n'
        return self.bash(
            stub + 'provision_kubernetes_check_key "$1" key.asc; echo ok', name, LISTING=listing, CODE=str(code)
        )

    @staticmethod
    def key(fingerprint: str, kind: str = "pub") -> str:
        subkey = f"sub:-:2048:1:X:1:::::::e:\nfpr:::::::::{'A' * 40}:\n"
        return f"{kind}:-:2048:1:X:1:2::-:::scSC:\nfpr:::::::::{fingerprint}:\nuid:-::::1::X::name:\n{subkey}"

    def test_accepted_keys(self) -> None:
        for name, fingerprint in KEYS.items():
            with self.subTest(name):
                self.assertEqual(self.check_key(name, self.key(fingerprint)).stdout, "ok\n")

    def test_refused_keys(self) -> None:
        good, other = KEYS["Kubernetes"], KEYS["CRI-O"]
        for label, listing, code in (
            ("指紋不符", self.key(other), 0),
            ("多一把主金鑰", self.key(good) + self.key(other), 0),
            ("多的在前面", self.key(other) + self.key(good), 0),
            ("同一把出現兩次", self.key(good) * 2, 0),
            ("只有子金鑰相符", self.key("B" * 40).replace("A" * 40, good), 0),
            ("空的", "", 0),
            ("gpg 失敗", self.key(good), 2),
        ):
            with self.subTest(label):
                result = self.check_key("Kubernetes", listing, code)
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn(f"Kubernetes 套件來源的簽章金鑰不符：預期 {good}，實際 ", result.stderr)
        self.assertIn(other, self.check_key("Kubernetes", self.key(other)).stderr)

    # 設定檔

    def test_config(self) -> None:
        body = (
            'provision_write_file() { mkdir -p "$ROOT${1%/*}"; cat >"$ROOT$1"; PROVISION_CHANGED=$CHANGED; '
            '[[ $1 != /etc/crictl.yaml ]] || PROVISION_CHANGED=0; }\nprovision_kubernetes_config\necho "$PROVISION_CHANGED"'
        )
        for changed in ("0", "1"):
            with self.subTest(changed):
                result = self.bash(body, ROOT=str(self.directory), CHANGED=changed)
                # 任一個檔案有改動就算有改動
                self.assertEqual(result.stdout, f"{changed}\n", result.stderr)
        config = tomllib.loads((self.directory / "etc/crio/crio.conf.d/20-provision.conf").read_text(encoding="utf-8"))
        runtime = config["crio"]["runtime"]
        self.assertEqual((runtime["conmon_cgroup"], runtime["default_runtime"]), ("pod", "crun"))
        self.assertLessEqual({"SETFCAP", "AUDIT_WRITE", "SYS_CHROOT", "NET_RAW"}, set(runtime["default_capabilities"]))
        self.assertEqual(config["crio"]["network"]["plugin_dirs"], ["/opt/cni/bin/", "/usr/libexec/cni/"])
        crictl = (self.directory / "etc/crictl.yaml").read_text(encoding="utf-8")
        self.assertEqual(crictl.count("unix:///run/crio/crio.sock\n"), 2)


if __name__ == "__main__":
    unittest.main()
