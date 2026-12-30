#!/usr/bin/env bash
# shellcheck disable=SC2016 # 意図的: jq の式（$x などは jq の変数）をシングルクォートで渡す
# tests/cloud-settings.test.sh
# cloud/settings.jq を repo の claude-code/settings.json へ当てて検証する（cloud/setup.sh が同じファイルを jq -f で使う）。
# 入力から引き継ぐ hook の期待値は直書きせず、入力から読んで作る。
#
# 検証項目:
#   1. keeps_current_values       - 今の settings の hook 以外の値（enabledPlugins など）をそのまま残す
#   2. no_mac_settings_copied     - Mac 版の permissions・sandbox・env.PATH などを写さない
#   3. adds_listed_hooks_only     - 足す hook は、渡したファイル名を参照する Mac 版の hook と同じイベント・matcher・中身で、他は足さない
#   4. keeps_current_hooks        - 今の settings にある hook は残し、その後ろに足す
#   5. idempotent                 - 出力にもう一度当てても変わらない
#   6. env                        - dev-flow の記録の env はいつも、denylist / checkout root は渡したときだけ入る

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INPUT="$REPO_ROOT/claude-code/settings.json"
JQ_FILE="$REPO_ROOT/cloud/settings.jq"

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

HOOK_FILES='["pretool-public-repo-guard.sh","pretool-bash-credential-guard.sh"]'
CURRENT='{"enabledPlugins":{"dev-flow@playpark":true},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"existing-hook"}]}]}}'

# gen <current> [denylist] [checkout_root]
gen() {
  jq --argjson current "$1" --argjson hook_files "$HOOK_FILES" --arg denylist "${2:-}" --arg checkout_root "${3:-}" \
    -f "$JQ_FILE" "$INPUT"
}

echo "=== cloud-settings tests ==="

OUT="$(gen "$CURRENT")"

if [ "$(jq -c '.enabledPlugins' <<<"$OUT")" = '{"dev-flow@playpark":true}' ]; then
  pass "1_keeps_current_values"
else
  fail "1_keeps_current_values" "$(jq -c '.enabledPlugins' <<<"$OUT")"
fi

if [ "$(jq -c 'keys' <<<"$OUT")" = '["enabledPlugins","env","hooks"]' ]; then
  pass "2_no_mac_settings_copied"
else
  fail "2_no_mac_settings_copied" "$(jq -c 'keys' <<<"$OUT")"
fi

expected="$(jq -c --argjson f "$HOOK_FILES" '
  def hook_file: (.command // "") | (capture("\\.claude/hooks/(?<f>[A-Za-z0-9._-]+)") | .f) // null;
  .hooks | map_values(map(.hooks |= map(select(hook_file as $x | $x != null and ($f | index($x)) != null)))
                      | map(select(.hooks | length > 0)))
  | with_entries(select(.value | length > 0))' "$INPUT")"
added="$(jq -c '.hooks | .PreToolUse |= .[1:] | with_entries(select(.value | length > 0))' <<<"$OUT")"
if [ "$added" = "$expected" ] && [ "$(jq '[.. | .command? | strings] | length' <<<"$expected")" -eq 2 ]; then
  pass "3_adds_listed_hooks_only"
else
  fail "3_adds_listed_hooks_only" "added=$added expected=$expected"
fi

if [ "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<<"$OUT")" = existing-hook ]; then
  pass "4_keeps_current_hooks"
else
  fail "4_keeps_current_hooks" "$(jq -c '.hooks.PreToolUse[0]' <<<"$OUT")"
fi

if [ "$(gen "$OUT")" = "$OUT" ]; then
  pass "5_idempotent"
else
  fail "5_idempotent" "second run differs"
fi

OUT2="$(gen '{}' /x/denylist /x/repos)"
if [ "$(jq -c '.env' <<<"$OUT")" = '{"DEV_FLOW_TELEMETRY_TO_PR":"1"}' ] &&
  [ "$(jq -c '.env' <<<"$OUT2")" = '{"DEV_FLOW_TELEMETRY_TO_PR":"1","PUBLIC_GUARD_DENYLIST":"/x/denylist","PUBLIC_GUARD_CHECKOUT_ROOT":"/x/repos","AGENT_WIKI_DIR":"/x/repos/agent-wiki"}' ]; then
  pass "6_env"
else
  fail "6_env" "$(jq -c '.env' <<<"$OUT2")"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  for err in "${ERRORS[@]}"; do echo "  - ${err}"; done
  exit 1
fi
