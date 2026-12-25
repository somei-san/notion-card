#!/bin/bash
# CIで撮った画面の画像を、新しい基準の画像にする。
#
#   scripts/accept-snapshots.sh <CIの実行の番号>
#
# 番号は、落ちたCIのURL（/actions/runs/<番号>）にある。
# 取り込んだあとは、必ず画像を見て、意図した変更だけかを確かめてからコミットする。
set -euo pipefail

run=${1:?CIの実行の番号を渡してください}
repo=somei-san/notion-card
target="$(cd "$(dirname "$0")/.." && pwd)/NotionCardUITests/__Snapshots__"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 画像は、落ちたジョブのログに固めて書いてある（.github/workflows/ci.yml）
job=$(gh api "repos/$repo/actions/runs/$run/jobs?per_page=100" -q '[.jobs[] | select(.name | startswith("アプリ"))][0].id // empty')
gh api "repos/$repo/actions/jobs/${job:?アプリのジョブがありません}/logs" | tr -d '\r' | sed 's/^[^ ]* //' \
  | sed -n '/^SNAPSHOTS_BEGIN$/,/^SNAPSHOTS_END$/p' | sed '1d;$d' > "$work/images.b64"
if [ ! -s "$work/images.b64" ]; then
  echo "この実行には、画面の画像がありません（画像の違いで落ちた実行だけに付きます）" >&2
  exit 1
fi
mkdir "$work/images"
base64 --decode < "$work/images.b64" | tar xz -C "$work/images"
# iOSの版ごとのフォルダー（iOS18、iOS26）に入っている。failed-*.png は落ちたときの画面なので取り込まない
for folder in "$work"/images/iOS*/; do
  mkdir -p "$target/$(basename "$folder")"
  find "$folder" -name '*.png' ! -name '*.diff.png' -exec cp {} "$target/$(basename "$folder")/" \;
done
git -C "$target" status --short .
