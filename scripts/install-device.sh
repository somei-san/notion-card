#!/bin/bash
# GitHub の main の最新をビルドして、Mac とペアリング済みの iPhone に入れる。
# 手元の作業中のブランチや変更には触らないよう、main は別の場所(worktree)に取ってビルドする。
#
#   scripts/install-device.sh          今すぐ入れる
#   scripts/install-device.sh --auto   定期実行用(scripts/schedule-install.sh が登録する)。次のときだけ入れる
#                                      - 署名の期限まで 2 日を切った
#                                      - 前に入れてから 1 日たった(main が変わっていなくても入れる)
#
# 入れられたら、入れた日時と署名の期限を、非公開リポジトリ somei-san/device-install-status に書く。
# クラウドの Claude の定期タスクが毎朝これを読み、5 日入れられていないか、署名の期限が近いときに通知する。
# Mac がスリープしたままでも知らせが届くよう、見張りは Mac の外に置いている。書くのには gh を使う(gh auth login 済みのこと)。
# 日時が公開リポジトリに出ないよう、このリポジトリではなく非公開のリポジトリに書く
#
# 無料のアカウントで署名したアプリは、署名のプロファイルを作ってから 7 日で起動できなくなる。
# 入れた日からではないので、入れ直しても、Xcode が前のプロファイルを使い回すと期限は延びない。
# 期限が近いときは、プロファイルを消して Xcode に作り直させてからビルドする。
#
# 署名のチームの ID は、環境変数 NOTION_CARD_TEAM か、無ければ scripts/schedule-install.sh で登録した値を使う
# (docs/development.md の「iPhoneに入れる」)。
# 入れる iPhone は、ペアリング済みの iPhone が 1 台ならそれを使う。2 台以上あるときは、
# 環境変数 NOTION_CARD_DEVICE に iPhone の名前か UDID を入れる。
# iPhone は USB でつなぐか、Xcode の Devices で「Connect via network」を入れて同じ Wi-Fi に置く
set -euo pipefail

# 定期実行では、スクリプトをファイルからではなく main から読んで回すので、リポジトリの場所を NOTION_CARD_REPO で受け取る
repo=${NOTION_CARD_REPO:-$(cd "$(dirname "$0")/.." && pwd)}
work="$HOME/Library/Caches/notion-card-device"
state="$HOME/Library/Caches/notion-card-device.last"
app="$work/build/Build/Products/Debug-iphoneos/NotionCard.app"
extension="$app/PlugIns/ShareExtension.appex"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
auto=false
[ "${1:-}" = --auto ] && auto=true

log() { echo "$(date '+%F %T') $*"; }
notify() { osascript -e "display notification \"$1\" with title \"NotionCard\"" >/dev/null 2>&1 || true; }
# 前にビルドしたアプリ(2 つ目の引数があれば、その中の拡張)の署名プロファイルから、キーの値を読む
profile_value() { security cms -D -i "${2:-$app}/embedded.mobileprovision" 2>/dev/null | plutil -extract "$1" raw -o - -; }
expiry_of() { date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$(profile_value ExpirationDate "$1")" +%s; }

git -C "$repo" fetch --quiet origin main
head=$(git -C "$repo" rev-parse origin/main)

# Mac がスリープしていて 1 日以上回らないこともあるので、2 日前から作り直す
renew=true
if [ -f "$app/embedded.mobileprovision" ]; then
  expiry=$(expiry_of "$app")
  # 共有の拡張のプロファイルは別に作られるので、早く切れる方で見る
  if [ -f "$extension/embedded.mobileprovision" ]; then
    extension_expiry=$(expiry_of "$extension")
    [ "$extension_expiry" -ge "$expiry" ] || expiry=$extension_expiry
  fi
  [ $(( expiry - $(date +%s) )) -lt $(( 2 * 86400 )) ] || renew=false
fi

# 前に入れてから 5 日たっていたら、失敗を Mac にも知らせる
stale=false
if [ -f "$state" ]; then
  read -r last_time _ < "$state"
  [ $(( $(date +%s) - last_time )) -lt $(( 5 * 86400 )) ] || stale=true
fi

if $auto && ! $renew && [ -f "$state" ]; then
  read -r last_time _ < "$state"
  age=$(( $(date +%s) - last_time ))
  # main が変わっていなくても毎日入れる。毎日入れておくと、「最後に入れた日」だけで止まっていないかを見張れるため。
  # 定期実行の間隔(6 時間)の分だけ早めに見て、1 日の境目で次の回まで待たされないようにする
  if [ $age -lt $(( 86400 - 6 * 3600 )) ]; then
    log "前に入れてから 1 日たっていないので、入れない"
    exit 0
  fi
fi

# 定期実行で失敗を知らせるのは、署名の期限が近いときと、前に入れてから 5 日たったときだけにする。
# それ以外は iPhone が近くに無いだけのことが多く、次の回に任せる
fail() {
  log "$1"
  if ! $auto || $renew || $stale; then notify "$2"; fi
  exit 1
}

# 手で回すときに毎回 ID を渡さなくて済むよう、定期実行に登録した値を読む
if [ -z "${NOTION_CARD_TEAM:-}" ]; then
  plist="$HOME/Library/LaunchAgents/io.github.somei-san.notion-card.install.plist"
  # plutil は、キーが無いときのエラーも標準出力に出すので、成功したときだけ使う
  if registered=$(plutil -extract EnvironmentVariables.NOTION_CARD_TEAM raw -o - "$plist" 2>/dev/null); then
    export NOTION_CARD_TEAM=$registered
  fi
fi

if [ -z "${NOTION_CARD_TEAM:-}" ]; then
  log "署名のチームの ID が無い。scripts/schedule-install.sh で登録するか、NOTION_CARD_TEAM に入れて実行する(docs/development.md の「iPhoneに入れる」)"
  notify "署名のチームの ID が無く、入れられませんでした"
  exit 1
fi

# 入れる iPhone を探す。一覧で unavailable と出ていても、同じ Wi-Fi にいれば入れられるので、候補から外さない
devices=$(mktemp)
trap 'rm -f "$devices"' EXIT
xcrun devicectl list devices --quiet --json-output "$devices" >/dev/null
udid=$(/usr/bin/python3 - "$devices" "${NOTION_CARD_DEVICE:-}" <<'EOF'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
wanted = sys.argv[2]
found = [
    d for d in devices
    if d["hardwareProperties"].get("deviceType") == "iPhone"
    # シミュレーターも deviceType が iPhone で並ぶので、実機だけにする
    and d["hardwareProperties"].get("reality") == "physical"
    and d["connectionProperties"].get("pairingState") == "paired"
    and (not wanted or wanted in (d["deviceProperties"].get("name"), d["hardwareProperties"].get("udid")))
]
if len(found) == 1:
    print(found[0]["hardwareProperties"]["udid"])
EOF
)
[ -n "$udid" ] || fail "入れられる iPhone が見つからない(ペアリングしていないか、2 台以上ある)" "iPhone が見つからず、入れられませんでした"

if [ -d "$work" ]; then
  git -C "$work" checkout --quiet --detach "$head"
else
  git -C "$repo" worktree add --quiet --detach "$work" "$head"
fi
cd "$work"
xcodegen generate --quiet

# コマンドラインの xcodebuild はプロファイルを作れない(No Accounts で落ちる)。
# 開いている Xcode は、プロファイルが消えるとすぐ作り直すので、Xcode にプロジェクトを開かせて任せる
if $renew && [ -f "$app/embedded.mobileprovision" ]; then
  log "署名の期限が近いので、Xcode に署名のプロファイルを作り直させる"
  app_id=$(profile_value Entitlements.application-identifier)
  grep -laF "$app_id" "$profiles"/*.mobileprovision 2>/dev/null | xargs -I{} rm -f {} || true
  open -g -a Xcode NotionCard.xcodeproj
  # 筋トレ記録など、ほかのアプリの定期実行も同じ時に作り直すことがあるので、このアプリのプロファイルができたかで見る。
  # アプリと共有の拡張で 1 つずつ要る
  has_profile() { [ -n "$(find "$profiles" -name '*.mobileprovision' -newer "$devices" -exec grep -laF "<string>$1</string>" {} + 2>/dev/null)" ]; }
  renewed() { has_profile "$app_id" && has_profile "$app_id.Share"; }
  for _ in $(seq 60); do
    renewed && break
    sleep 2
  done
  renewed ||
    fail "Xcode が署名のプロファイルを作り直さなかった" "署名の期限が近いのに作り直せませんでした。Xcode で実機向けに 1 回ビルドしてください"
fi

log "$(git log -1 --format='%h %s') をビルドする"
# Xcode から入れるときと同じ Debug でビルドする。ただし最適化は付ける(付けないと、チェックや文字入力の反応が遅い)。iPhone が unavailable でもビルドできるよう、実行先は iOS 全般にする
xcodebuild build \
  -project NotionCard.xcodeproj -scheme NotionCard -configuration Debug \
  -destination generic/platform=iOS -derivedDataPath build \
  SWIFT_OPTIMIZATION_LEVEL=-O \
  -allowProvisioningUpdates -quiet || {
  log "ビルドに失敗した"
  notify "ビルドに失敗しました。~/Library/Logs/notion-card-install.log を見てください"
  exit 1
}

xcrun devicectl device install app --quiet --device "$udid" "$app" ||
  fail "iPhone に入れられなかった" "iPhone に入れられませんでした。ロックを外して、Mac と同じ Wi-Fi に置いてください"

echo "$(date +%s) $head" > "$state"
expires=$(profile_value ExpirationDate)
log "入れた(署名の期限は $expires)"

# 見張りのために、入れた時刻・署名の期限・コミットを、非公開リポジトリ somei-san/device-install-status に書く。
# 書き方はそのリポジトリの README。書けなくても入れたことは変わらないので、止めない
if gh api -H 'Accept: application/vnd.github.raw' repos/somei-san/device-install-status/contents/scripts/record.sh 2>/dev/null |
  bash -s -- notion-card "$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$expires" +%s)" "$head" 2>/dev/null; then
  log "入れたことを GitHub に書いた"
else
  log "入れたことを GitHub に書けなかった(gh が無いか、gh auth login していない)。5 日たつと、入れられていないと通知が来る"
fi
notify "最新のビルドを iPhone に入れました"
