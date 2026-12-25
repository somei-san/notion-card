#!/bin/bash
# 画面のテストに使うシミュレーターを起動し、UDID を出力する。
# 基準の画像は機種とiOSの版が同じでないと合わないので、ここで決める。iOSは、本人のiPhoneに合わせて26。
# 版を変えるときは、.github/workflows/ci.yml のビルドの宛先もそろえ、基準の画像を全部撮り直す。
set -euo pipefail

name="iPhone 17"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-26-2"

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
xcrun simctl bootstatus "$udid" -b >/dev/null
# キーボードが最初に出す「なぞって入力」の説明を出さない（出るとキーを押せない）
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true >&2
xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true >&2

# 画面のテストは、アクセシビリティの仕組みを通して画面を操作する。テストの開始時に起こすと、遅いMacでは時間切れで始まらない
xcrun simctl spawn "$udid" defaults write com.apple.Accessibility AccessibilityEnabled -bool true >&2
xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool true >&2

echo "$udid"
