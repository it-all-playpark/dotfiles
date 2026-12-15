#!/usr/bin/env bash
# claude-code/bin/codex-app.test.sh
# desktop app 用の codex-app（同梱の codex を wrapper 経由で起動する）のテスト。
#
# Usage: bash claude-code/bin/codex-app.test.sh
#
# 一時 dir に fake の .app（同梱 codex の位置に argv と CODEX_WRAPPER_REAL を出す script）を作り、
# CODEX_APP_BUNDLES で探させる。wrapper は実物の bin/codex を通る（agent-vault は無い扱い）。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/codex-app-test.XXXXXX")"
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
check() {
  local name="$1" out="$2" want="$3"
  if grep -qxF -- "$want" <<<"$out"; then pass "$name"; else fail "$name" "want [$want] in: $out"; fi
}

HOME_T="$TMPROOT/home"
SHIM_BIN="$HOME_T/.claude/bin"
mkdir -p "$SHIM_BIN"
ln -s "$SCRIPT_DIR/codex-app" "$SHIM_BIN/codex-app"
ln -s "$SCRIPT_DIR/codex" "$SHIM_BIN/codex"

make_app() {
  local exe="$1" name="$2"
  mkdir -p "$(dirname "$exe")"
  cat >"$exe" <<FAKE
#!/usr/bin/env bash
echo "bundled=$name"
echo "CODEX_WRAPPER_REAL=\${CODEX_WRAPPER_REAL-<unset>}"
for a in "\$@"; do printf 'arg=[%s]\n' "\$a"; done
FAKE
  chmod +x "$exe"
}
A="$TMPROOT/A.app"
B="$TMPROOT/B.app"
make_app "$A/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex" A
make_app "$B/Contents/Resources/codex-cli/bin/codex" B

run() {
  env -i HOME="$HOME_T" PATH="/usr/bin:/bin" AGENT_VAULT_PROXY_TOKEN_FILE="$TMPROOT/none" "$@" \
    "$SHIM_BIN/codex-app" app-server --listen "x y" 2>&1
}

echo "=== bundled codex lookup ==="
out="$(run CODEX_APP_BUNDLES="$TMPROOT/missing.app:$A:$B")"
check "uses the first bundle that has a codex (CodexCLI.app layout)" "$out" "bundled=A"
check "argv is passed through" "$out" "arg=[x y]"
check "CODEX_WRAPPER_REAL does not reach the bundled codex" "$out" "CODEX_WRAPPER_REAL=<unset>"
out="$(run CODEX_APP_BUNDLES="$B:$A")"
check "bin/codex layout is found" "$out" "bundled=B"

set +e
out="$(run CODEX_APP_BUNDLES="$TMPROOT/missing.app")"
code=$?
set -e
if [[ $code == 127 ]] && grep -qF "codex-app: no bundled codex found" <<<"$out"; then
  pass "exits 127 when no bundle has a codex"
else
  fail "exits 127 when no bundle has a codex" "code=$code out=$out"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
[[ $FAIL -eq 0 ]]
