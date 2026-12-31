#!/usr/bin/env bash
# tests/codex-permissions.test.sh
# codex/config.base.toml の permissions profile が claude-code/settings.json の sandbox とずれていないかを見る。
# Run from the repo root: bash tests/codex-permissions.test.sh
# Requires: jq
#
# Codex の通信先の許可リスト（[permissions.dotfiles.network.domains]）は Claude の
# sandbox.network.allowedDomains と同じ一覧にする。片方だけにホストを足すと、Codex か Claude の
# どちらかだけで通信が拒否される（または許される）ので、一覧の一致をここで固定する。
# 読み取り拒否は Claude の sandbox.filesystem.denyRead を写す（~/.config/gh* も。Codex の git / gh は
# claude-code/bin/codex が向ける agent-vault で認証する）。書き込み拒否は denyWrite を "read" に写す。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CODEX_CONFIG="$REPO_ROOT/codex/config.base.toml"
CLAUDE_SETTINGS="$REPO_ROOT/claude-code/settings.json"

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/codex-permissions-test.XXXXXX")"
trap 'rm -rf "$TMPROOT"' EXIT

PASS=0
FAIL=0

pass() {
  echo "  PASS: $1"
  PASS=$((PASS + 1))
}

fail() {
  echo "  FAIL: $1"
  echo "        $2"
  FAIL=$((FAIL + 1))
}

# TOML の 1 つの table の `"key" = "value"` 行から、value が一致する key を取り出す
table_keys() {
  local table="$1" value="$2"
  awk -v table="[$table]" -v value="\"$value\"" '
    /^\[/ { in_table = ($0 == table); next }
    in_table && $0 ~ /^"/ {
      split($0, kv, " = ")
      if (kv[2] == value) { key = kv[1]; gsub(/^"|"$/, "", key); print key }
    }
  ' "$CODEX_CONFIG"
}

echo "=== Codex permissions profile ==="

codex_domains="$(table_keys permissions.dotfiles.network.domains allow | sort)"
claude_domains="$(jq -r '.sandbox.network.allowedDomains[]' "$CLAUDE_SETTINGS" | sort)"
if [[ -n $codex_domains && $codex_domains == "$claude_domains" ]]; then
  pass "network domains match Claude allowedDomains"
else
  fail "network domains match Claude allowedDomains" \
    "$(
      printf '%s\n' "$claude_domains" >"$TMPROOT/claude"
      printf '%s\n' "$codex_domains" >"$TMPROOT/codex"
      diff "$TMPROOT/claude" "$TMPROOT/codex" || true
    )"
fi

codex_denied="$(table_keys permissions.dotfiles.filesystem deny | sort)"
jq -r '.sandbox.filesystem.denyRead[]' "$CLAUDE_SETTINGS" >"$TMPROOT/deny-read"
missing=()
while IFS= read -r path; do
  path="${path%/\*\*}"
  if ! grep -qxF -- "$path" <<<"$codex_denied"; then
    missing+=("$path")
  fi
done <"$TMPROOT/deny-read"
if [[ ${#missing[@]} -eq 0 ]]; then
  pass "filesystem deny covers Claude denyRead"
else
  fail "filesystem deny covers Claude denyRead" "missing: ${missing[*]}"
fi

# glob は deny しか取れないので、glob の無い denyWrite だけを read と突き合わせる
codex_read="$(table_keys permissions.dotfiles.filesystem read | sort)"
jq -r '.sandbox.filesystem.denyWrite[] | select(contains("*") | not)' "$CLAUDE_SETTINGS" >"$TMPROOT/deny-write"
missing=()
while IFS= read -r path; do
  if ! grep -qxF -- "$path" <<<"$codex_read"; then
    missing+=("$path")
  fi
done <"$TMPROOT/deny-write"
if [[ -s $TMPROOT/deny-write && ${#missing[@]} -eq 0 ]]; then
  pass "filesystem read covers Claude denyWrite (no glob)"
else
  fail "filesystem read covers Claude denyWrite (no glob)" "missing: ${missing[*]:-denyWrite is empty}"
fi

if grep -qE '^sandbox_mode|^\[sandbox_workspace_write\]' "$CODEX_CONFIG"; then
  fail "sandbox is set only by default_permissions" "sandbox_mode / sandbox_workspace_write still present"
else
  pass "sandbox is set only by default_permissions"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
[[ $FAIL -eq 0 ]]
