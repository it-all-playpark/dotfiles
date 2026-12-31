#!/usr/bin/env bash
# cloud/setup.sh
# Claude Code のクラウドセッションで、dotfiles の安全用の hook を効かせる setup。クラウド環境の setup スクリプトから、
# dotfiles を clone したあとに呼ぶ（手順は cloud/README.md）。何度実行しても同じ結果になる。
#
#   1. jq が無ければ入れる（クラウドのコンテナは root で動く前提で、apt-get に sudo を付けない）
#   2. CLOUD_HOOKS の hook を $HOME/.claude/hooks/ に symlink する
#   3. cloud/settings.jq で、今の $HOME/.claude/settings.json に Mac 版と同じ形でその hook と、hook が読む env を足す（他の値は変えない）
#   4. cloud/bin/pg-broker を $HOME/.local/bin に symlink する（dev-flow の local_verify / visual_snapshots が使う）
#   5. claude-code/rules/*.md（全 repo に効く規則）を $HOME/.claude/rules/ に symlink する
#
# Usage: bash cloud/setup.sh [--denylist <path>] [--checkout-root <dir>]
#   --denylist       public repo guard の denylist（dotfiles-private の public-guard/denylist）。無いと固有語は検査しない
#   --checkout-root  repo の checkout が <dir>/<NAME> に並ぶ場所。gh api repos/OWNER/NAME/… の提出先の .public-repo をここで探す

set -euo pipefail

# クラウドで効かせる hook。Mac の実体（Seatbelt・osascript・Jev の鍵）を前提にせず、決定論で判定するものだけ
CLOUD_HOOKS=(
  pretool-public-repo-guard.sh
  pretool-bash-credential-guard.sh
  pretool-gh-pr-self-approve-guard.sh
  session-start-wiki.sh
)

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAUDE_DIR="$HOME/.claude"
denylist=""
checkout_root=""
while [ $# -gt 0 ]; do
  case "$1" in
  --denylist)
    denylist="${2:?}"; shift 2
    ;;
  --checkout-root)
    checkout_root="${2:?}"; shift 2
    ;;
  *)
    echo "cloud/setup.sh: unknown option: $1" >&2; exit 2
    ;;
  esac
done

# 1. tools
if ! command -v jq >/dev/null 2>&1; then
  apt-get update
  apt-get install -y --no-install-recommends jq
fi

# 2. hooks
mkdir -p "$CLAUDE_DIR/hooks"
for f in "${CLOUD_HOOKS[@]}"; do
  ln -sfn "$DOTFILES/claude-code/hooks/$f" "$CLAUDE_DIR/hooks/$f"
done

# 3. settings
settings="$CLAUDE_DIR/settings.json"
current='{}'
if [ -s "$settings" ]; then
  current="$(cat "$settings")"
fi
generated="$(mktemp "${TMPDIR:-/tmp}/cloud-settings.XXXXXX")"
trap 'rm -f "$generated"' EXIT
jq --argjson current "$current" \
  --argjson hook_files "$(printf '%s\n' "${CLOUD_HOOKS[@]}" | jq -R . | jq -sc .)" \
  --arg denylist "$denylist" \
  --arg checkout_root "$checkout_root" \
  -f "$DOTFILES/cloud/settings.jq" "$DOTFILES/claude-code/settings.json" >"$generated"
cmp -s "$generated" "$settings" 2>/dev/null || cp "$generated" "$settings"

# 4. pg-broker
mkdir -p "$HOME/.local/bin"
ln -sfn "$DOTFILES/cloud/bin/pg-broker" "$HOME/.local/bin/pg-broker"

# 5. rules
mkdir -p "$CLAUDE_DIR/rules"
for f in "$DOTFILES"/claude-code/rules/*.md; do
  ln -sfn "$f" "$CLAUDE_DIR/rules/$(basename "$f")"
done
