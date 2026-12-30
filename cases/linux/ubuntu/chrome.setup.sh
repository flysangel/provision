#!/usr/bin/env bash
set -euo pipefail

saved=/var/lib/provision-case

# 首次開機時其他程序可能正在使用套件清單
install_packages() {
  local count=0
  until apt-get update; do
    count=$((count + 1))
    ((count < 60)) || return 1
    sleep 5
  done
  # 有 TERM 但沒有終端機時，26.04 的套件設定會失敗
  env -u TERM DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 \
    apt-get -o DPkg::Lock::Timeout=300 install -y --no-install-recommends "$@"
}

# 在 https://127.0.0.1:8443/ 提供自簽憑證的網頁
start_site() {
  local _
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=127.0.0.1 \
    -addext subjectAltName=IP:127.0.0.1 -keyout "$saved/key.pem" -out "$saved/cert.pem"
  cat >/usr/local/sbin/provision-case-site <<'EOF'
import http.server
import ssl


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"<!doctype html><title>provision-case-page</title><p>provision-case-page</p>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain("/var/lib/provision-case/cert.pem", "/var/lib/provision-case/key.pem")
server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
# 交握留給各連線的執行緒，沒有送出內容的預先連線才不會擋住其他連線
server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
server.serve_forever()
EOF
  systemd-run --unit=provision-case-site python3 /usr/local/sbin/provision-case-site
  for _ in {1..30}; do
    if curl -ks --max-time 5 https://127.0.0.1:8443/ | grep -q provision-case-page; then
      return
    fi
    sleep 1
  done
  echo "錯誤：測試網站沒有啟動" >&2
  return 1
}

# 由登入的 commands 執行：以選單項目的命令開啟 Chrome，經 DevTools 協定讀回原則並開啟測試網站
install_reader() {
  install -m 0755 /dev/stdin /usr/local/bin/provision-case-chrome <<'EOF'
#!/usr/bin/env python3
"""印出下列各行，由驗證腳本比對：

policy: <名稱>=<值> <狀態>      chrome://policy 顯示的內容
page error、page title          以選單的命令開啟自簽憑證的網站
control error、control title    加上忽略憑證錯誤的旗標，證明測試網站本身可用
"""

import base64
import contextlib
import http.client
import json
import os
import re
import shlex
import shutil
import signal
import socket
import struct
import subprocess
import tempfile
import time
from pathlib import Path
from urllib.parse import urlsplit

PORT = 9222
SITE = "https://127.0.0.1:8443/"
WAIT_SECONDS = 90
POLICY_FILE = Path("/etc/opt/chrome/policies/managed/provision.json")
STATUS = re.compile(r"(OK|Error|Warning|Ignored|Deprecated|Conflict)\b")
# 依畫面的順序列出每段文字，包含 shadow root 內的
TEXT = """
(() => {
  const found = [];
  const walk = (node) => {
    if (node.nodeType === Node.TEXT_NODE) {
      const text = node.textContent.trim();
      if (text) found.push(text);
      return;
    }
    if (["STYLE", "SCRIPT", "TEMPLATE"].includes(node.nodeName)) return;
    if (node.shadowRoot) walk(node.shadowRoot);
    node.childNodes.forEach(walk);
  };
  walk(document);
  return found;
})()
"""


class Page:
    """一個分頁的 DevTools 連線；只實作需要的 WebSocket 功能。"""

    def __init__(self, url):
        self.socket = socket.create_connection(("127.0.0.1", PORT), timeout=60)
        self.stream = self.socket.makefile("rb")
        self.count = 0
        key = base64.b64encode(os.urandom(16)).decode()
        self.socket.sendall(
            (
                f"GET {urlsplit(url).path} HTTP/1.1\r\nHost: 127.0.0.1:{PORT}\r\n"
                "Upgrade: websocket\r\nConnection: Upgrade\r\n"
                f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
            ).encode()
        )
        status = self.stream.readline()
        if b" 101 " not in status:
            raise RuntimeError(f"WebSocket 交握失敗：{status!r}")
        while self.stream.readline().strip():
            pass

    def close(self):
        self.stream.close()
        self.socket.close()

    def _send(self, data):
        size = len(data)
        # 用戶端送出的內容必須加上遮罩
        if size < 126:
            header = struct.pack("!BB", 0x81, 0x80 | size)
        else:
            header = struct.pack("!BBH", 0x81, 0x80 | 126, size)
        mask = os.urandom(4)
        self.socket.sendall(header + mask + bytes(byte ^ mask[i % 4] for i, byte in enumerate(data)))

    def _read(self, size):
        data = self.stream.read(size)
        if len(data) != size:
            raise RuntimeError("DevTools 連線中斷")
        return data

    def _receive(self):
        message = b""
        while True:
            first, size = self._read(2)
            if size == 126:
                (size,) = struct.unpack("!H", self._read(2))
            elif size == 127:
                (size,) = struct.unpack("!Q", self._read(8))
            data = self._read(size)
            if first & 0x0F == 8:
                raise RuntimeError("DevTools 結束連線")
            if first & 0x0F in (0, 1):
                message += data
                if first & 0x80:
                    return json.loads(message)

    def call(self, method, **parameters):
        self.count += 1
        self._send(json.dumps({"id": self.count, "method": method, "params": parameters}).encode())
        while True:
            reply = self._receive()
            if reply.get("id") == self.count:
                if "error" in reply:
                    raise RuntimeError(f"{method}：{reply['error']}")
                return reply["result"]

    def evaluate(self, expression):
        result = self.call("Runtime.evaluate", expression=expression, returnByValue=True)
        return result["result"].get("value")


def until(check, what):
    """重複 check 直到有結果；載入與換頁途中的錯誤也重試。"""
    limit = time.monotonic() + WAIT_SECONDS
    reason = "沒有結果"
    while time.monotonic() < limit:
        try:
            if value := check():
                return value
        except (OSError, RuntimeError, ValueError, http.client.HTTPException) as error:
            reason = repr(error)
        time.sleep(1)
    raise RuntimeError(f"等不到{what}：{reason}")


def menu_command():
    """選單生效的命令；/usr/local 優先於套件的檔案。"""
    for directory in ("/usr/local/share", "/usr/share"):
        file = Path(directory, "applications/google-chrome.desktop")
        if file.is_file():
            line = re.search(r"^Exec=(.*)$", file.read_text(encoding="utf-8"), re.MULTILINE)[1]
            return [word for word in shlex.split(line) if not word.startswith("%")]
    raise RuntimeError("沒有 Chrome 的選單項目")


def new_page():
    """自己開一個分頁：命令列的 chrome:// 網址不一定會開啟，擴充功能也會另開歡迎頁。"""
    connection = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
    try:
        connection.request("PUT", "/json/new?about:blank")
        return Page(json.load(connection.getresponse())["webSocketDebuggerUrl"])
    finally:
        connection.close()


@contextlib.contextmanager
def chrome(*options):
    """以新的設定目錄開啟；介面固定為英文，狀態的文字才固定。"""
    work = Path(tempfile.mkdtemp(prefix="provision-case-"))
    command = [
        *menu_command(),
        *options,
        f"--user-data-dir={work / 'profile'}",
        f"--remote-debugging-port={PORT}",
        "--remote-allow-origins=*",
        "--no-first-run",
        "--no-default-browser-check",
        "about:blank",
    ]
    language = {"LANGUAGE": "en_US", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"}
    with (work / "log").open("wb") as log:
        process = subprocess.Popen(
            command,
            env={**os.environ, **language},
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=log,
            start_new_session=True,
        )
    try:
        page = until(new_page, " Chrome 的分頁")
        try:
            yield page
        finally:
            page.close()
    except Exception:
        print((work / "log").read_text(encoding="utf-8", errors="replace")[-3000:])
        subprocess.run(["free", "-m"])
        raise
    finally:
        for number in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(process.pid, number)
                process.wait(20)
                break
            except ProcessLookupError:
                break
            except subprocess.TimeoutExpired:
                pass
        shutil.rmtree(work, ignore_errors=True)


def print_policies(page):
    page.call("Page.navigate", url="chrome://policy")
    names = list(json.loads(POLICY_FILE.read_text(encoding="utf-8")))
    texts = []

    def rows():
        texts[:] = page.evaluate(TEXT) or []
        found = {}
        for name in names:
            if name not in texts:
                return None
            row = []
            for text in texts[texts.index(name) + 1 :]:
                if text in names:
                    break
                row.append(text)
            status = next((text for text in row[1:] if STATUS.match(text)), None)
            if status is None:
                return None
            # 清單可能顯示成 JSON 或以逗號分隔
            found[name] = (re.sub(r'[\[\]"\s]', "", row[0]), status)
        return found

    try:
        for name, (value, status) in until(rows, "全部原則").items():
            print(f"policy: {name}={value} {status}")
    except RuntimeError as error:
        print(f"policy error: {error}")
        print(f"policy texts: {texts}")


def visit(page, label):
    result = page.call("Page.navigate", url=SITE)
    print(f"{label} error: {result.get('errorText') or 'none'}")
    title = until(lambda: page.evaluate("location.protocol === 'chrome:' ? '' : document.title"), "網頁的標題")
    print(f"{label} title: {title}")


for label, options in (("page", []), ("control", ["--ignore-certificate-errors"])):
    try:
        with chrome(*options) as page:
            if label == "page":
                print_policies(page)
            visit(page, label)
    except Exception as error:
        print(f"{label} failed: {error!r}")
EOF
}

case $PROVISION_TEST_CASE in
settings | reset)
  # dave 已有書籤，erin 是新使用者
  useradd -m -s /bin/bash -u 1002 dave
  useradd -m -s /bin/bash -u 1003 erin
  runuser -u dave -- mkdir -p /home/dave/.config/google-chrome/Default
  runuser -u dave -- tee /home/dave/.config/google-chrome/Default/Bookmarks >/dev/null <<<'{"case": "dave"}'
  mkdir -m 0700 "$saved"
  cp -a /home/dave/.config/google-chrome "$saved/dave"
  ;;
restore-cert)
  PROVISION_CHROME_IGNORE_CERT_ERRORS=yes sh "$PROVISION_TEST_SET/run.sh" ubuntu/chrome.sh
  # 確認旗標原本存在，之後的消失才有意義
  for name in google-chrome com.google.Chrome; do
    grep -q '^Exec=.* --ignore-certificate-errors' "/usr/local/share/applications/$name.desktop"
  done
  ;;
bad-fingerprint)
  table=$PROVISION_TEST_SET/lib/apt-source.sh
  wrong=$(printf '%040d' 0)
  sed -i -E "s/^( *'google-chrome\|.*\|)[0-9A-F]{40}'/\1$wrong'/" "$table"
  grep -q "^ *'google-chrome|.*|$wrong'" "$table"
  ;;
desktop)
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  install_packages xdotool libgtk-3-bin python3 openssl curl
  mkdir -m 0700 "$saved"
  start_site
  install_reader
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
