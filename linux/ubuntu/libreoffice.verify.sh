#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

out=$PROVISION_TEST_OUTPUT

for package in libreoffice libreoffice-l10n-zh-tw libreoffice-help-zh-tw libreoffice-gtk3; do
  installed "$package" || fail "沒有安裝 $package"
  echo "state: $package=$(dpkg-query -W -f '${Version}' "$package")"
done
version=$(dpkg-query -W -f '${Version}' libreoffice)

output=$(soffice --version 2>/dev/null) || fail "無法執行 soffice"
[[ $output == 'LibreOffice '* ]] || fail "soffice 的版本輸出不符：$output"
echo "state: soffice=$output"

files=$(dpkg -L libreoffice-l10n-zh-tw)
grep -q '/resource/zh_TW/LC_MESSAGES/.*\.mo$' <<<"$files" || fail "語言包沒有 zh-TW 的介面翻譯"
help=$(grep '/help/zh-TW$' <<<"$(dpkg -L libreoffice-help-zh-tw)") || fail "說明套件沒有 zh-TW 目錄"
help=${help%%$'\n'*}
[[ -d $help && -n $(find -L "$help" -mindepth 1 -print -quit) ]] || fail "$help 不存在或是空的"
echo "state: help=$help"

entry=/usr/share/applications/libreoffice-writer.desktop
[[ -f $entry ]] || fail "沒有選單項目 $entry"
echo "state: entry=$entry"

grep -qxF "成功：已安裝 LibreOffice $version" "$out/run-1.txt" ||
  fail "第一次執行沒有回報已安裝 LibreOffice $version"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：LibreOffice 已安裝，版本 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

# 介面語言以畫面上的視窗標題判斷，讀設定值不可靠：沒有手動選過語言時 ooLocale 可能是空的。
# 新文件在正體中文是「無題 1」（實測 24.04），不同版本的用詞可能改變，所以也接受「未命名 1」；
# 後者與簡體中文相同，所以另外按 Ctrl+O，開檔視窗在正體中文是「開啟」，簡體中文是「打开」。
log=$out/login-rdp.txt
grep -Eq '^window: (無題|未命名) 1 (-|—) LibreOffice Writer$' "$log" ||
  fail "從選單開啟後沒有出現正體中文的 Writer 視窗；實際的輸出：$(cat "$log")"
grep -qxF 'dialog: 開啟' "$log" || fail "介面不是 zh-TW；實際的輸出：$(cat "$log")"
