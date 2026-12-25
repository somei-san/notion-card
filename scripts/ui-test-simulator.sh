#!/bin/bash
# 画面のテストに使うシミュレーターを起動し、UDID を出力する。
# 機種とiOSの版は、環境変数 SIMULATOR_NAME と SIMULATOR_OS で決める（.github/workflows/ci.yml）。
# 基準の画像は、機種とiOSの版が同じでないと合わない。版を変えるときは、その版の画像を全部撮り直す。
set -euo pipefail

name=${SIMULATOR_NAME:-iPhone 17}
runtime="com.apple.CoreSimulator.SimRuntime.iOS-$(tr . - <<< "${SIMULATOR_OS:-26.2}")"

udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
name, runtime = sys.argv[1:]
print(next((d["udid"] for d in json.load(sys.stdin)["devices"].get(runtime, []) if d["name"] == name), ""))
' "$name" "$runtime")
if [ -z "$udid" ]; then
  echo "$name（$runtime）のシミュレーターがありません" >&2
  exit 1
fi

# 起動済みなら boot は失敗するので、無視する
xcrun simctl boot "$udid" 2>/dev/null || true
# 起動しきるのは待たない（約5分かかる）。アプリのテストを先に始めれば、その間に終わる
# キーボードが最初に出す「なぞって入力」の説明を出さない（出るとキーを押せない）
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true >&2
xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true >&2

# 使うキーボードを決めておく。決めないと、回すたびに日本語か英語のどちらかになり、上に付くバーの位置もずれる
xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array 'en_US@sw=QWERTY;hw=Automatic' 'emoji@sw=Emoji' >&2

# 画面のテストは、アクセシビリティの仕組みを通して画面を操作する。テストの開始時に起こすと、遅いMacでは時間切れで始まらない
xcrun simctl spawn "$udid" defaults write com.apple.Accessibility AccessibilityEnabled -bool true >&2
xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool true >&2

echo "$udid"
