#!/usr/bin/env bash
# scripts/install-claude-plugins.sh の検証。claude は引数を記録する stub。
# enabledPlugins で true のものだけが install され、github の marketplace と（公式 plugin を使うときだけ）
# 公式 marketplace が install より先に add されること、claude が失敗しても残りを続けて非 0 で終わることを確かめる。
# Run from the repo root: bash tests/install-claude-plugins.test.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/install-claude-plugins.sh"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/install-claude-plugins-test.XXXXXX")"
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

mkdir -p "$TMPROOT/bin"
cat >"$TMPROOT/bin/claude" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$CLAUDE_LOG"
[ "$*" != "${CLAUDE_FAIL_ON:-}" ]
EOF
chmod +x "$TMPROOT/bin/claude"
export PATH="$TMPROOT/bin:$PATH"

cat >"$TMPROOT/settings.json" <<'EOF'
{
  "enabledPlugins": {
    "a@mine": true,
    "b@claude-plugins-official": true,
    "c@claude-plugins-official": false
  },
  "extraKnownMarketplaces": {
    "mine": {"source": {"source": "github", "repo": "o/mine-plugins"}}
  }
}
EOF

echo "=== install-claude-plugins tests ==="

echo "- installs_enabled_after_marketplaces"
export CLAUDE_LOG="$TMPROOT/log1"
: >"$CLAUDE_LOG"
if bash "$SCRIPT" "$TMPROOT/settings.json" >/dev/null 2>&1; then
  expected="plugin marketplace add o/mine-plugins
plugin marketplace add anthropics/claude-plugins-official
plugin install a@mine
plugin install b@claude-plugins-official"
  actual="$(cat "$CLAUDE_LOG")"
  if [ "$actual" = "$expected" ]; then
    pass "installs_enabled_after_marketplaces"
  else
    fail "installs_enabled_after_marketplaces" "calls were: $actual"
  fi
else
  fail "installs_enabled_after_marketplaces" "script exited non-zero"
fi

echo "- no_official_marketplace_without_official_plugin"
export CLAUDE_LOG="$TMPROOT/log2"
: >"$CLAUDE_LOG"
jq '.enabledPlugins = {"a@mine": true, "c@claude-plugins-official": false}' "$TMPROOT/settings.json" >"$TMPROOT/s2.json"
bash "$SCRIPT" "$TMPROOT/s2.json" >/dev/null 2>&1 || true
if grep -q 'claude-plugins-official' "$CLAUDE_LOG"; then
  fail "no_official_marketplace_without_official_plugin" "calls were: $(cat "$CLAUDE_LOG")"
else
  pass "no_official_marketplace_without_official_plugin"
fi

echo "- failure_continues_and_exits_nonzero"
export CLAUDE_LOG="$TMPROOT/log3"
: >"$CLAUDE_LOG"
if CLAUDE_FAIL_ON="plugin install a@mine" bash "$SCRIPT" "$TMPROOT/settings.json" >/dev/null 2>&1; then
  fail "failure_continues_and_exits_nonzero" "script exited 0 although an install failed"
elif grep -qx 'plugin install b@claude-plugins-official' "$CLAUDE_LOG"; then
  pass "failure_continues_and_exits_nonzero"
else
  fail "failure_continues_and_exits_nonzero" "later install did not run: $(cat "$CLAUDE_LOG")"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  printf '  - %s\n' "${ERRORS[@]}"
  exit 1
fi
