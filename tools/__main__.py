"""維護工具的命令列入口（contracts/tools-cli.md）。"""

import argparse
import importlib
import signal
import sys

ENVIRONMENTS = ("container", "system-container", "vm")


def _seconds(text: str) -> int:
    try:
        value = int(text)
    except ValueError:
        value = 0
    if value <= 0:
        raise argparse.ArgumentTypeError(f"時限必須是正整數秒數：{text}")
    return value


def _run(module: str, args: argparse.Namespace, func: str = "main") -> int:
    # 執行到該命令才載入模組
    return getattr(importlib.import_module(f"tools.{module}"), func)(args)


def _verify(args: argparse.Namespace) -> int:
    """依序執行 check、selftest、三層實測，任一步失敗就中止。"""
    steps = [(n, n, argparse.Namespace()) for n in ("check", "selftest")]
    steps += [
        (f"test {e}", "judge", argparse.Namespace(environment=e, script=[], timeout=args.timeout))
        for e in ENVIRONMENTS
    ]
    for i, (name, module, params) in enumerate(steps):
        print(f"== {name}", flush=True)
        if _run(module, params) != 0:
            print(f"失敗：{name}", file=sys.stderr, flush=True)
            rest = "、".join(s[0] for s in steps[i + 1 :])
            if rest:
                print(f"沒有執行：{rest}", file=sys.stderr, flush=True)
            return 1
    return 0


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="python -m tools", description="維護工具")
    sub = parser.add_subparsers(dest="command", required=True, metavar="<命令>")

    def command(name: str, text: str) -> argparse.ArgumentParser:
        return sub.add_parser(name, help=text, description=text)

    command("doctor", "檢查開發環境")
    command("check", "離線檢查")
    command("selftest", "驗證工具的自我檢查")

    test = command("test", "一層實測")
    test.add_argument("environment", choices=ENVIRONMENTS, help="實測環境")
    test.add_argument("--script", action="append", default=[], metavar="<路徑>", help="只測指定腳本，可重複")
    test.add_argument(
        "--timeout", type=_seconds, metavar="<秒>", help="每支腳本在每個系統版本的總時限；有案例時是每個案例的總時限"
    )

    verify = command("verify", "組合驗證")
    verify.add_argument("--timeout", type=_seconds, metavar="<秒>", help="傳給每一層實測的時限")

    command("index", "產生索引與清單")
    command("affected", "列出相對於上一版受影響的腳本")

    release = command("release", "核對並發佈")
    release.add_argument("version", metavar="<版本>")
    release.add_argument("--breaking", action="append", default=[], metavar="<說明>", help="不相容的變更，可重複")
    release.add_argument("--dry-run", action="store_true", help="只核對並印出說明")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    match args.command:
        case "verify":
            return _verify(args)
        case "test":
            return _run("judge", args)
        case "affected":
            return _run("release", args, "affected_main")
        case name:
            return _run(name, args)


if __name__ == "__main__":
    # 被終止時也要執行清除，不留下容器或 VM
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    sys.exit(main())
