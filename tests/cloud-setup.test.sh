#!/usr/bin/env bash
# tests/cloud-setup.test.sh
# cloud/setup.sh を一時 HOME で実行して検証する（jq がある環境では何も install しない）。
#
# 検証項目:
#   1. setup_succeeds             - setup が exit 0 で終わる
#   2. links_cloud_hooks          - setup.sh の CLOUD_HOOKS だけが $HOME/.claude/hooks/ に symlink される
#   3. hook_files_exist           - 生成した settings の hook の command が参照するファイルが、setup 後に存在する
#   4. keeps_existing_settings    - 既にあった settings の値（enabledPlugins）を残す
#   5. rerun_same_result          - 再実行しても settings が変わらない

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/cloud-setup-test.XXXXXX")"
trap 'rm -rf "$TMPROOT"' EXIT

PASS=0
FAIL=0
ERRORS=()
pass() {
  echo "  PASS: $1"
  PASS=$((PASS + 1))
}
fail() {
  echo "  FAIL: $1"
  echo "        $2"
  FAIL=$((FAIL + 1))
  ERRORS+=("$1: $2")
}

SETUP="$REPO_ROOT/cloud/setup.sh"
FAKE_HOME="$TMPROOT/home"
SETTINGS="$FAKE_HOME/.claude/settings.json"
mkdir -p "$FAKE_HOME/.claude"
echo '{"enabledPlugins":{"dev-flow@playpark":true}}' >"$SETTINGS"

echo "=== cloud-setup tests ==="

if HOME="$FAKE_HOME" bash "$SETUP" --denylist "$TMPROOT/denylist" >"$TMPROOT/run1.out" 2>&1; then
  pass "1_setup_succeeds"
else
  fail "1_setup_succeeds" "$(cat "$TMPROOT/run1.out")"
fi

expected_hooks="$(sed -n '/^CLOUD_HOOKS=(/,/^)/p' "$SETUP" | sed '1d;$d' | tr -d ' ' | sort | tr '\n' ' ')"
linked="$(find "$FAKE_HOME/.claude/hooks" -type l -exec basename {} \; | sort | tr '\n' ' ')"
if [ -n "$expected_hooks" ] && [ "$linked" = "$expected_hooks" ]; then
  pass "2_links_cloud_hooks"
else
  fail "2_links_cloud_hooks" "linked=$linked expected=$expected_hooks"
fi

missing=""
while IFS= read -r f; do
  [ -e "$FAKE_HOME/.claude/hooks/$f" ] || missing="$missing $f"
done < <(jq -r '[.. | .command? | strings | capture("\\.claude/hooks/(?<f>[A-Za-z0-9._-]+)") | .f] | unique[]' "$SETTINGS")
if [ -z "$missing" ] && [ "$(jq '[.. | .command? | strings] | length' "$SETTINGS")" -gt 0 ]; then
  pass "3_hook_files_exist"
else
  fail "3_hook_files_exist" "missing:$missing"
fi

if [ "$(jq -c '.enabledPlugins' "$SETTINGS")" = '{"dev-flow@playpark":true}' ]; then
  pass "4_keeps_existing_settings"
else
  fail "4_keeps_existing_settings" "$(jq -c '.enabledPlugins' "$SETTINGS")"
fi

cp "$SETTINGS" "$TMPROOT/first.json"
if HOME="$FAKE_HOME" bash "$SETUP" --denylist "$TMPROOT/denylist" >/dev/null 2>&1 && cmp -s "$TMPROOT/first.json" "$SETTINGS"; then
  pass "5_rerun_same_result"
else
  fail "5_rerun_same_result" "settings changed on rerun"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  for err in "${ERRORS[@]}"; do echo "  - ${err}"; done
  exit 1
fi
