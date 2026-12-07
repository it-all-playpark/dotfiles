#!/usr/bin/env bash
# claude-code/settings.json の enabledPlugins で true のものを全部 install する（新しい Mac の bootstrap 用）。
# GitHub 由来の plugin は起動時に自動では入らないので、extraKnownMarketplaces の github source と、
# @claude-plugins-official を使うなら公式 marketplace を add してから install する。
# 既に add / install 済みで claude が失敗しても警告して続け、最後に失敗があれば非 0 で終わる。
# Usage: scripts/install-claude-plugins.sh [settings.json]
set -euo pipefail

SETTINGS="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/claude-code/settings.json}"
OFFICIAL_MARKETPLACE_REPO="anthropics/claude-plugins-official"

failed=0
try() {
  if ! claude "$@"; then
    echo "WARNING: claude $* に失敗" >&2
    failed=1
  fi
}

marketplaces="$(jq -r '
  (.extraKnownMarketplaces // {} | .[] | select(.source.source == "github") | .source.repo),
  (if [.enabledPlugins // {} | to_entries[] | select(.value == true and (.key | endswith("@claude-plugins-official")))] | length > 0
   then "'"$OFFICIAL_MARKETPLACE_REPO"'" else empty end)
' "$SETTINGS")"
plugins="$(jq -r '.enabledPlugins // {} | to_entries[] | select(.value == true) | .key' "$SETTINGS")"

while IFS= read -r repo; do
  [ -n "$repo" ] && try plugin marketplace add "$repo"
done <<<"$marketplaces"

while IFS= read -r plugin; do
  [ -n "$plugin" ] && try plugin install "$plugin"
done <<<"$plugins"

exit "$failed"
