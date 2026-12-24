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

id=$(gh api "repos/$repo/actions/runs/$run/artifacts" -q '[.artifacts[] | select(.name == "snapshots")] | last | .id // empty')
if [ -z "$id" ]; then
  echo "この実行には、画面の画像がありません（画像の違いで落ちた実行だけに付きます）" >&2
  exit 1
fi
gh api "repos/$repo/actions/artifacts/$id/zip" > "$work/snapshots.zip"
unzip -q "$work/snapshots.zip" -d "$work/images"
mkdir -p "$target"
find "$work/images" -name '*.png' ! -name '*.diff.png' -exec cp {} "$target/" \;
git -C "$target" status --short .
