"""實測紀錄的路徑、讀寫與「有效的通過紀錄」判定（data-model.md）。

紀錄會進公開的 repo，只接受固定的原因文字，不接受主機名稱、使用者名稱、路徑或腳本輸出。
"""

import json
import re
from dataclasses import asdict, dataclass, fields
from datetime import datetime, timezone
from pathlib import Path

from tools import scripts

SCHEMA = 1

PASS = "pass"
SKIP = "skip"
FAIL = "fail"
LABELS = {PASS: "通過", SKIP: "略過", FAIL: "失敗"}

NOT_DECLARED = "腳本沒有宣告支援這個環境"
MISSING_TOOL = "缺少實測工具"
CREATE_FAILED = "無法建立環境"
FIRST_RUN_FAILED = "第 1 次執行失敗"
FIRST_VERIFY_FAILED = "第 1 次驗證失敗"
SECOND_RUN_FAILED = "第 2 次執行失敗"
SECOND_VERIFY_FAILED = "第 2 次驗證失敗"
NO_STATE = "驗證腳本沒有輸出 state 行"
STATE_CHANGED = "兩次驗證的狀態不同"
TIMEOUT = "逾時"
CONTENT_CHANGED = "實測期間內容改變"
SETUP_FAILED = "前置狀態失敗"
UNEXPECTED_SUCCESS = "預期失敗卻成功"
REBOOT_FAILED = "重開機失敗"
REBOOT_VERIFY_FAILED = "重開機後驗證失敗"
LOGIN_FAILED = "登入檢查失敗"
IMAGE_COMPARE_FAILED = "映像比較失敗"
REASONS = frozenset(
    {
        NOT_DECLARED,
        MISSING_TOOL,
        CREATE_FAILED,
        FIRST_RUN_FAILED,
        FIRST_VERIFY_FAILED,
        SECOND_RUN_FAILED,
        SECOND_VERIFY_FAILED,
        NO_STATE,
        STATE_CHANGED,
        TIMEOUT,
        CONTENT_CHANGED,
        SETUP_FAILED,
        UNEXPECTED_SUCCESS,
        REBOOT_FAILED,
        REBOOT_VERIFY_FAILED,
        LOGIN_FAILED,
        IMAGE_COMPARE_FAILED,
    }
)

# 沒有有效通過紀錄的原因
NO_RECORD = "沒有紀錄"
OUTDATED = "內容已改變"
WAS_SKIPPED = "結果為略過"
WAS_FAILED = "結果為失敗"

_SCRIPT = re.compile(r"linux/(?:alpine|ubuntu)/[a-z0-9][a-z0-9-]*\.sh")
_PATH_OR_SPACE = re.compile(r"[\s/\\]")


@dataclass(frozen=True)
class Record:
    script: str  # 相對於 repo，例如 linux/ubuntu/demo-base.sh
    environment: str
    platform: str
    result: str
    reason: str
    fingerprint: str
    image: str  # 映像的 digest、fingerprint 或校驗碼；沒有建立環境時為空
    finished_at: str

    def __post_init__(self):
        # 錯誤訊息只寫欄位名稱，不帶出被拒絕的內容
        if not all(isinstance(getattr(self, field.name), str) for field in fields(self)):
            raise ValueError("紀錄的欄位必須是字串")
        if not _SCRIPT.fullmatch(self.script):
            raise ValueError("script 必須是 linux/<發行版>/<名稱>.sh")
        if self.environment not in scripts.ENVIRONMENTS:
            raise ValueError("不認得的 environment")
        if _PATH_OR_SPACE.search(self.platform):
            raise ValueError("platform 必須是系統版本識別字")
        if self.result not in LABELS:
            raise ValueError("不認得的 result")
        if not (self.reason == "" if self.result == PASS else self.reason in REASONS):
            raise ValueError("pass 的 reason 必須是空的，skip 與 fail 必須使用固定的原因文字")
        if _PATH_OR_SPACE.search(self.image):
            raise ValueError("image 只能是 digest、fingerprint、校驗碼或空字串")


def now() -> str:
    """目前的 UTC 時間，ISO 8601，到秒。"""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def record_path(root: Path, script: str, environment: str, platform: str) -> Path:
    """script 是相對於 linux/ 的識別字，例如 ubuntu/demo-base.sh。"""
    return root / "records" / "linux" / script.removesuffix(".sh") / f"{environment}--{platform}.json"


def write(root: Path, record: Record) -> Path:
    path = record_path(root, record.script.removeprefix("linux/"), record.environment, record.platform)
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps({"schema": SCHEMA, **asdict(record)}, ensure_ascii=False, indent=2) + "\n"
    path.write_bytes(text.encode("utf-8"))
    return path


def read(root: Path, script: str, environment: str, platform: str) -> Record | None:
    """讀取紀錄；沒有檔案、內容不合格式或與所在位置不符時為 None。"""
    try:
        data = json.loads(record_path(root, script, environment, platform).read_bytes().decode("utf-8"))
        if not isinstance(data, dict):
            return None
        schema = data.pop("schema", None)
        if type(schema) is not int or schema != SCHEMA:
            return None
        # 欄位缺少或多出時 Record() 丟出 TypeError
        record = Record(**data)
    except (OSError, ValueError, TypeError):
        return None
    location = (f"linux/{script}", environment, platform)
    return record if (record.script, record.environment, record.platform) == location else None


def missing_reason(root: Path, script: str, environment: str, platform: str, fingerprint: str) -> str | None:
    """沒有有效通過紀錄的原因；有則為 None。"""
    record = read(root, script, environment, platform)
    if record is None:
        return NO_RECORD
    if record.fingerprint != fingerprint:
        return OUTDATED
    return {PASS: None, SKIP: WAS_SKIPPED, FAIL: WAS_FAILED}[record.result]
