#!/usr/bin/env bash
# tests/pr-body-rule.test.sh
# PR の本文の規則（claude-code/rules/pr-body.md）が Mac の Claude・クラウドの Claude・Codex の全部に届くことを検証する。
#
# 検証項目:
#   1. codex_has_same_text   - codex/AGENTS.md の「PR の本文」の節が規則のファイルと同じ文
#   2. activation_links_rule - home-manager の symlink 処理が ~/.claude/rules/ に置く
#   3. activation_cleans_up  - dotfiles から消えた規則の symlink だけを消し、他の規則は残す
#   4. cloud_links_rule      - cloud/setup.sh が ~/.claude/rules/ に置く

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/pr-body-rule-test.XXXXXX")"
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

RULE="$REPO_ROOT/claude-code/rules/pr-body.md"

# 「## PR の本文」から次の見出しの前まで（空行は除く）
section() {
  awk '/^## / { f = ($0 == "## PR の本文") } f && NF' "$1"
}
section "$RULE" >"$TMPROOT/claude.txt"
section "$REPO_ROOT/codex/AGENTS.md" >"$TMPROOT/codex.txt"
if [ -s "$TMPROOT/claude.txt" ] && cmp -s "$TMPROOT/claude.txt" "$TMPROOT/codex.txt"; then
  pass "1_codex_has_same_text"
else
  fail "1_codex_has_same_text" "$(diff "$TMPROOT/claude.txt" "$TMPROOT/codex.txt" || true)"
fi

sed -n '/# rules-symlink: begin/,/# rules-symlink: end/p' "$REPO_ROOT/home-manager/lib/claude-code-symlinks.sh" >"$TMPROOT/block.sh"
MAC_CLAUDE="$TMPROOT/mac/.claude"
mkdir -p "$MAC_CLAUDE/rules"
ln -s "$REPO_ROOT/claude-code/rules/gone.md" "$MAC_CLAUDE/rules/gone.md"
ln -s "$TMPROOT/elsewhere.md" "$MAC_CLAUDE/rules/foreign.md"
echo local >"$MAC_CLAUDE/rules/local.md"
out="$(DOTFILES_CLAUDE="$REPO_ROOT/claude-code" CLAUDE_DIR="$MAC_CLAUDE" bash -euc '. "$1"' _ "$TMPROOT/block.sh" 2>&1)" || true
if [ "$(readlink "$MAC_CLAUDE/rules/pr-body.md")" = "$RULE" ]; then
  pass "2_activation_links_rule"
else
  fail "2_activation_links_rule" "$out"
fi
if [ ! -L "$MAC_CLAUDE/rules/gone.md" ] && [ -L "$MAC_CLAUDE/rules/foreign.md" ] && [ -f "$MAC_CLAUDE/rules/local.md" ]; then
  pass "3_activation_cleans_up"
else
  fail "3_activation_cleans_up" "$(ls -la "$MAC_CLAUDE/rules")"
fi

mkdir -p "$TMPROOT/cloud"
out="$(HOME="$TMPROOT/cloud" bash "$REPO_ROOT/cloud/setup.sh" 2>&1)" || true
if [ "$(readlink "$TMPROOT/cloud/.claude/rules/pr-body.md")" = "$RULE" ]; then
  pass "4_cloud_links_rule"
else
  fail "4_cloud_links_rule" "$out"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
[ "$FAIL" -eq 0 ]
