#!/usr/bin/env bash
# tests/darwin-login-shell.test.sh
# darwin/login-shell.nix の postActivation のうち `# login-shell: begin` / `: end` のブロックを抜き出し、
# nix の補間と /usr/bin/dscl を偽物に差し替えて実行する（本物の dscl は叩かない）。
#
# 検証項目:
#   1. marker_block_found          - マーカーブロックが見つかる
#   2. sets_shell_when_different   - UserShell が fish でなければ dscl -create で fish にする
#   3. noop_when_already_fish      - すでに fish なら dscl -create を呼ばない
#   4. warns_on_failure            - dscl -create が失敗しても set -e の activation を止めず、stderr に警告を出す
# Run from the repo root: bash tests/darwin-login-shell.test.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/darwin-login-shell-test.XXXXXX")"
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

FISH=/run/current-system/sw/bin/fish
NIX_FILE="$REPO_ROOT/darwin/login-shell.nix"

# nix の '' 文字列の補間を、activation が実際に受け取る形に戻す
# shellcheck disable=SC2016 # 意図的: nix の ${...} を文字列として置き換える
sed -n '/# login-shell: begin/,/# login-shell: end/p' "$NIX_FILE" |
  sed -e 's|\${username}|testuser|' \
    -e 's|/run/current-system/sw\${pkgs.fish.shellPath}|'"$FISH"'|' \
    -e "s|''\\\${|\${|g" \
    -e 's|/usr/bin/dscl|"$FAKE_DSCL"|g' >"$TMPROOT/block.sh"

if grep -q 'login-shell: begin' "$TMPROOT/block.sh" && grep -q 'FAKE_DSCL' "$TMPROOT/block.sh"; then
  pass "marker_block_found"
else
  fail "marker_block_found" "$NIX_FILE の # login-shell: begin/end か /usr/bin/dscl の呼び出しが見つからない"
  echo ""
  echo "Results: ${PASS} passed, ${FAIL} failed"
  exit 1
fi

# 偽の dscl: -read は FAKE_CURRENT を UserShell として返し、-create は引数を記録する（FAKE_FAIL=1 なら失敗する）
cat >"$TMPROOT/dscl" <<'EOF'
#!/bin/sh
case "$2" in
  -read) [ -n "$FAKE_CURRENT" ] && echo "UserShell: $FAKE_CURRENT" ;;
  -create)
    echo "$*" >>"$FAKE_LOG"
    [ "${FAKE_FAIL:-0}" = 1 ] && exit 1
    ;;
esac
exit 0
EOF
chmod +x "$TMPROOT/dscl"

# run_case <name> <今の UserShell> <FAKE_FAIL>: rc を RC に、stderr を $dir/err に、-create の記録を $dir/log に残す
run_case() {
  dir="$TMPROOT/$1"
  mkdir -p "$dir"
  : >"$dir/log"
  set +e
  FAKE_DSCL="$TMPROOT/dscl" FAKE_CURRENT="$2" FAKE_FAIL="$3" FAKE_LOG="$dir/log" \
    bash -c 'set -eu; source "$1"' _ "$TMPROOT/block.sh" >"$dir/out" 2>"$dir/err"
  RC=$?
  set -e
}

run_case c1 /bin/zsh 0
if [ "$RC" -eq 0 ] && [ "$(cat "$TMPROOT/c1/log")" = ". -create /Users/testuser UserShell $FISH" ]; then
  pass "sets_shell_when_different"
else
  fail "sets_shell_when_different" "rc=$RC log=$(cat "$TMPROOT/c1/log") err=$(cat "$TMPROOT/c1/err")"
fi

run_case c2 "$FISH" 0
if [ "$RC" -eq 0 ] && [ ! -s "$TMPROOT/c2/log" ]; then
  pass "noop_when_already_fish"
else
  fail "noop_when_already_fish" "rc=$RC log=$(cat "$TMPROOT/c2/log")"
fi

run_case c3 /bin/bash 1
if [ "$RC" -eq 0 ] && [ -s "$TMPROOT/c3/log" ] && grep -q 'login-shell: warning' "$TMPROOT/c3/err"; then
  pass "warns_on_failure"
else
  fail "warns_on_failure" "rc=$RC log=$(cat "$TMPROOT/c3/log") err=$(cat "$TMPROOT/c3/err")"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  echo "Failed tests:"
  for err in "${ERRORS[@]}"; do
    echo "  - ${err}"
  done
  exit 1
fi
echo "PASS: darwin-login-shell"
