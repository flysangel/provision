"""Windows 實測的底層映像：量測 ISO、無人安裝與刪除（contracts/tools-cli.md「windows-image」；research.md R11）。

沒有下載功能：ISO 由維護者自行登記並取得。底層在暫存目錄建立，全部確認通過後才改名到正式位置，
所以正式位置只會有完整的底層。安裝流程沒有在 Windows 實際執行過，全部待確認。
"""

import argparse
import hashlib
import json
import shutil
import sys
import tempfile
import time
from pathlib import Path

from tools.environments import CreateFailed, Deadline, Timeout, windows_vm
from tools.scripts import ROOT
from tools.windows_scripts import PLATFORMS, load_platforms

GIB = 1 << 30
FREE_BYTES = 40 * GIB  # 建立一個底層需要的可用空間；初始值，待確認
BUILD_SECONDS = 4 * 3600  # 安裝與確認的總時限；初始值，待確認
KEY_SECONDS = 60  # 由光碟開機時會要求按任意鍵的期間
KEY_INTERVAL = 1
ACTIVATE_ATTEMPTS = 3
ACTIVATE_INTERVAL = 30

ANSWER_DISC = "answer.iso"  # 含密碼，只存在於建立期間
# 工具在底層目錄建立的檔案；remove 只刪除這些與 TPM 目錄
_FILES = (
    windows_vm.BASE_INFO,  # 最先刪除，刪到一半的目錄就不會被當成底層
    windows_vm.BASE_DISK,
    windows_vm.PASSWORD,
    windows_vm.VARS,
    ANSWER_DISC,
)


class _Refused(Exception):
    """不能繼續的原因。"""


def _gib(size: int) -> str:
    return f"{size / GIB:.1f} GiB"


def _sha256(file: Path) -> str:
    with file.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def _iso(path: str) -> Path:
    iso = Path(path).absolute()
    if not iso.is_file():
        raise _Refused(f"沒有這個檔案：{path}")
    return iso


def _measure(path: str) -> None:
    iso = _iso(path)
    print(f"size: {iso.stat().st_size}")
    print(f"sha256: {_sha256(iso)}")


def _temporary_prefix(platform: str) -> str:
    return f".build-{platform}-"


# ---- 建立 ----


def _check(root: Path, platform: str, spec: dict, iso_path: str) -> Path:
    """全部前提；這裡 MUST NOT 建立任何檔案。最慢的雜湊放在最後。"""
    if not spec["sha256"]:
        raise _Refused(f"{PLATFORMS} 沒有 {platform} 的 sha256；請先以 windows-image measure 量測並填入")
    iso = _iso(iso_path)
    if missing := windows_vm.WindowsMachine(root).missing_tools([platform]):
        raise _Refused(f"缺少實測工具：{'、'.join(missing)}")
    target = windows_vm.base_directory(platform)
    if target.exists() or target.is_symlink():
        raise _Refused(f"{target} 已經存在；要重新建立時，請先執行 windows-image remove {platform}")
    existing = next(parent for parent in target.parents if parent.is_dir())
    free = shutil.disk_usage(existing).free
    if free < FREE_BYTES:
        raise _Refused(f"{existing} 的可用空間是 {_gib(free)}，至少需要 {_gib(FREE_BYTES)}")
    if spec["size"] and iso.stat().st_size != spec["size"]:
        raise _Refused(f"ISO 的大小與 {PLATFORMS} 不同：{iso_path}")
    if _sha256(iso) != spec["sha256"]:
        raise _Refused(f"ISO 的 SHA-256 與 {PLATFORMS} 不同：{iso_path}")
    return iso


def _install(spec: dict, iso: Path, work: Path, deadline: Deadline) -> None:
    """無人安裝到 work 的磁碟，等代理程式回應後正常關機。"""
    password = windows_vm.new_password()
    secret = work / windows_vm.PASSWORD
    secret.touch(mode=0o600)
    secret.write_text(password, encoding="utf-8")
    windows_vm.create_disk(work / windows_vm.BASE_DISK, deadline)
    windows_vm.create_state(work, spec)
    answers = work / ANSWER_DISC
    windows_vm.answer_disc(spec, password, answers, deadline)
    with windows_vm.Machine(spec) as machine:
        machine.start(work / windows_vm.BASE_DISK, [iso, answers], deadline, state=work)
        if spec["firmware"] == windows_vm.TPM_FIRMWARE:
            end = time.monotonic() + KEY_SECONDS
            while time.monotonic() < end:
                time.sleep(min(KEY_INTERVAL, deadline.remaining()))
                machine.press_key()
        machine.agent.wait_ready(deadline, need_stage=False)
        machine.power_off(deadline)
    answers.unlink()


def _system(agent: windows_vm.Agent, deadline: Deadline) -> dict:
    code, output = agent.control("system", "", deadline)
    try:
        value = json.loads(output) if code == 0 else None
    except ValueError:
        value = None
    if not isinstance(value, dict):
        raise _Refused(f"無法讀取 VM 的系統資訊：{output.strip()[-500:]}")
    return value


def _confirm(spec: dict, work: Path, deadline: Deadline) -> bool:
    """不接安裝光碟，與實測一樣由磁碟開機，確認系統與啟用狀態；回傳是否已啟用。"""
    with windows_vm.Machine(spec) as machine:
        machine.start(work / windows_vm.BASE_DISK, [], deadline, state=work)
        machine.agent.wait_ready(deadline, need_stage=False)
        system = _system(machine.agent, deadline)
        for key in ("build", "installation_type", "edition_id"):
            if system.get(key) != spec[key]:
                raise _Refused(f"VM 的 {key} 是 {system.get(key)}，應為 {spec[key]}")
        detail = ""
        for attempt in range(ACTIVATE_ATTEMPTS):
            if system.get("licensed") is True:
                break
            if attempt:
                time.sleep(min(ACTIVATE_INTERVAL, deadline.remaining()))
            detail = machine.agent.control("activate", "", deadline)[1]
            system = _system(machine.agent, deadline)
        licensed = system.get("licensed") is True
        if not licensed and spec["installation_type"] == "Server":
            raise _Refused(f"Server 沒有啟用；建立時必須連網：{detail.strip()[-500:]}")
        machine.power_off(deadline)
    return licensed


def _usage(directory: Path) -> int:
    """實際佔用的空間；qcow2 是稀疏檔案，不能用檔案大小。"""
    return sum(file.stat().st_blocks * 512 for file in directory.rglob("*") if file.is_file())


def _build(root: Path, platform: str, spec: dict, iso_path: str) -> None:
    iso = _check(root, platform, spec, iso_path)
    target = windows_vm.base_directory(platform)
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=_temporary_prefix(platform), dir=target.parent))  # 權限為 0700
    try:
        deadline = Deadline(BUILD_SECONDS)
        print(f"開始安裝 {platform}，總時限 {BUILD_SECONDS // 60} 分鐘", flush=True)
        _install(spec, iso, work, deadline)
        print("安裝完成，重新開機確認", flush=True)
        licensed = _confirm(spec, work, deadline)
        windows_vm.write_info(work, platform, spec, spec["sha256"])
        # 實測只使用複本或 overlay；TPM 目錄會連同權限複製，所以保持可寫
        for name in (windows_vm.BASE_DISK, windows_vm.BASE_INFO, windows_vm.VARS):
            if (work / name).exists():
                (work / name).chmod(0o400)
        usage = _usage(work)
        work.rename(target)
    except BaseException:
        shutil.rmtree(work, ignore_errors=True)
        raise
    print(f"系統：{platform}")
    print(f"版次：{spec['edition']}（{spec['edition_id']}）")
    print(f"啟用：{'已啟用' if licensed else '沒有啟用'}")
    print(f"磁碟用量：{_gib(usage)}")
    print(f"已建立：{target}")


# ---- 刪除 ----


def _remove(platform: str) -> None:
    """刪除底層與中斷的建立留下的暫存目錄；不認得的檔案留著並回報。"""
    target = windows_vm.base_directory(platform)
    found = [target] if target.exists() or target.is_symlink() else []
    found += sorted(target.parent.glob(f"{_temporary_prefix(platform)}*"))
    if not found:
        print(f"沒有 {platform} 的底層")
        return
    for directory in found:
        if directory.is_symlink() or not directory.is_dir():
            raise _Refused(f"不是工具建立的目錄，沒有刪除：{directory}")
        for name in _FILES:
            (directory / name).unlink(missing_ok=True)
        tpm = directory / windows_vm.TPM
        if tpm.is_dir() and not tpm.is_symlink():
            shutil.rmtree(tpm)
        if rest := sorted(file.name for file in directory.iterdir()):
            raise _Refused(f"{directory} 有不是工具建立的檔案，沒有刪除：{'、'.join(rest)}")
        directory.rmdir()
        print(f"已刪除：{directory}")


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    try:
        if args.action == "measure":
            _measure(args.iso)
            return 0
        platforms = load_platforms(root)
        if args.platform not in platforms:
            print(f"錯誤：不認得的系統：{args.platform}；支援 {'、'.join(platforms)}", file=sys.stderr)
            return 2
        if args.action == "remove":
            _remove(args.platform)
        else:
            _build(root, args.platform, platforms[args.platform], args.iso)
    except Timeout:
        print(f"錯誤：超過 {BUILD_SECONDS} 秒仍沒有完成，沒有留下底層", file=sys.stderr)
        return 1
    except (_Refused, CreateFailed, OSError) as error:
        print(f"錯誤：{error}", file=sys.stderr)
        return 1
    return 0
