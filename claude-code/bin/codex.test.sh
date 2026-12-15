#!/usr/bin/env bash
# claude-code/bin/codex.test.sh
# Codex の sandbox 内の gh / git を agent-vault 経由にする wrapper (bin/codex) のテスト。
#
# Usage: bash claude-code/bin/codex.test.sh
#
# 一時 HOME の shim dir ($HOME_T/.claude/bin) から実物の bin/codex を symlink して呼び、
# 別 dir に置いた fake の codex（受け取った env と argv を出す）に exec させる。
# agent-vault の proxy port の代わりに、python3 で 127.0.0.1 の空き port を listen する。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRAPPER="$SCRIPT_DIR/codex"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/codex-wrapper-test.XXXXXX")"
LISTENER_PID=""
cleanup() {
  if [[ -n $LISTENER_PID ]]; then
    kill "$LISTENER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMPROOT"
}
trap cleanup EXIT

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
FAKE_BIN="$TMPROOT/fake-bin"
SHIM_BIN="$HOME_T/.claude/bin"
TOKEN_FILE="$HOME_T/.agent-vault/proxy-token"
CA_BUNDLE="$HOME_T/.local/state/agent-vault/ca-bundle.pem"
mkdir -p "$FAKE_BIN" "$SHIM_BIN" "$(dirname "$TOKEN_FILE")" "$(dirname "$CA_BUNDLE")"

cat >"$FAKE_BIN/codex" <<'FAKE'
#!/usr/bin/env bash
for v in HTTPS_PROXY HTTP_PROXY NO_PROXY SSL_CERT_FILE GIT_SSL_CAINFO NODE_EXTRA_CA_CERTS NIX_SSL_CERT_FILE \
  CLOUDSDK_CORE_CUSTOM_CA_CERTS_FILE CLAUDE_GH_VAULT GIT_CONFIG_COUNT CODEX_WRAPPER_REAL; do
  printf '%s=%s\n' "$v" "${!v-<unset>}"
done
i=0
while [ "$i" -lt "${GIT_CONFIG_COUNT:-0}" ]; do
  k="GIT_CONFIG_KEY_$i" v="GIT_CONFIG_VALUE_$i"
  printf 'git_config=%s=%s\n' "${!k}" "${!v}"
  i=$((i + 1))
done
for a in "$@"; do printf 'arg=[%s]\n' "$a"; done
FAKE
chmod +x "$FAKE_BIN/codex"
ln -s "$WRAPPER" "$SHIM_BIN/codex"

printf '  tok_123\n' >"$TOKEN_FILE"
printf 'fake-ca\n' >"$CA_BUNDLE"

python3 -I -c '
import socket, time
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(16)
print(s.getsockname()[1], flush=True)
time.sleep(600)
' >"$TMPROOT/port" &
LISTENER_PID=$!
for _ in $(seq 1 50); do
  [[ -s "$TMPROOT/port" ]] && break
  sleep 0.1
done
OPEN_PORT="$(cat "$TMPROOT/port")"
CLOSED_PORT="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"

run() {
  env -i HOME="$HOME_T" PATH="$SHIM_BIN:$FAKE_BIN:/usr/bin:/bin" "$@" "$SHIM_BIN/codex" exec "a b" 2>&1
}

echo "=== agent-vault available ==="
out="$(run AGENT_VAULT_PROXY_PORT="$OPEN_PORT")"
check "HTTPS_PROXY points at agent-vault with the token" "$out" "HTTPS_PROXY=http://tok_123:default@127.0.0.1:$OPEN_PORT"
check "HTTP_PROXY is the same" "$out" "HTTP_PROXY=http://tok_123:default@127.0.0.1:$OPEN_PORT"
check "Codex's own traffic bypasses agent-vault" "$out" "NO_PROXY=localhost,127.0.0.1,::1,chatgpt.com,openai.com"
check "SSL_CERT_FILE is the agent-vault bundle" "$out" "SSL_CERT_FILE=$CA_BUNDLE"
check "GIT_SSL_CAINFO is the agent-vault bundle" "$out" "GIT_SSL_CAINFO=$CA_BUNDLE"
check "gh uses the placeholder config" "$out" "CLAUDE_GH_VAULT=1"
check "github.com credential helper is emptied" "$out" "git_config=credential.https://github.com.helper="
check "argv is passed through" "$out" "arg=[a b]"

out="$(run AGENT_VAULT_PROXY_PORT="$OPEN_PORT" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0=x)"
check "existing GIT_CONFIG entries are kept" "$out" "git_config=safe.directory=x"
check "helper is appended after them" "$out" "GIT_CONFIG_COUNT=2"

echo "=== fail-open ==="
out="$(run AGENT_VAULT_PROXY_PORT="$CLOSED_PORT")"
check "closed port: no proxy" "$out" "HTTPS_PROXY=<unset>"
check "closed port: warns" "$out" "codex (agent-vault wrapper): agent-vault is not listening on 127.0.0.1:$CLOSED_PORT; starting without agent-vault (gh and git push/fetch inside the Codex sandbox cannot authenticate to GitHub)"
out="$(run AGENT_VAULT_PROXY_PORT="$OPEN_PORT" AGENT_VAULT_PROXY_TOKEN_FILE="$TMPROOT/none")"
check "no token file: no proxy" "$out" "HTTPS_PROXY=<unset>"
check "no token file: no gh vault flag" "$out" "CLAUDE_GH_VAULT=<unset>"
out="$(run AGENT_VAULT_PROXY_PORT="$OPEN_PORT" AGENT_VAULT_CA_BUNDLE="$TMPROOT/none.pem")"
check "no CA bundle: no proxy" "$out" "HTTPS_PROXY=<unset>"
out="$(run AGENT_VAULT_PROXY_PORT="$OPEN_PORT" HTTPS_PROXY=http://other:1)"
check "existing HTTPS_PROXY is left alone" "$out" "HTTPS_PROXY=http://other:1"
check "existing HTTPS_PROXY: no gh vault flag" "$out" "CLAUDE_GH_VAULT=<unset>"

echo "=== real codex lookup ==="
set +e
out="$(env -i HOME="$HOME_T" PATH="$SHIM_BIN:/usr/bin:/bin" AGENT_VAULT_PROXY_PORT="$CLOSED_PORT" "$SHIM_BIN/codex" 2>&1)"
code=$?
set -e
if [[ $code == 127 ]] && grep -qF "real 'codex' not found" <<<"$out"; then
  pass "exits 127 when only the shim is on PATH"
else
  fail "exits 127 when only the shim is on PATH" "code=$code out=$out"
fi

echo "=== CODEX_WRAPPER_REAL ==="
ALT_BIN="$TMPROOT/alt-bin"
mkdir -p "$ALT_BIN"
{
  echo '#!/usr/bin/env bash'
  echo 'echo alt=1'
  sed 1d "$FAKE_BIN/codex"
} >"$ALT_BIN/codex"
chmod +x "$ALT_BIN/codex"
out="$(env -i HOME="$HOME_T" PATH="$SHIM_BIN:/usr/bin:/bin" AGENT_VAULT_PROXY_PORT="$OPEN_PORT" CODEX_WRAPPER_REAL="$ALT_BIN/codex" "$SHIM_BIN/codex" app-server 2>&1)"
check "execs CODEX_WRAPPER_REAL without a PATH lookup" "$out" "alt=1"
check "CODEX_WRAPPER_REAL: env is still added" "$out" "CLAUDE_GH_VAULT=1"
check "CODEX_WRAPPER_REAL is not passed on" "$out" "CODEX_WRAPPER_REAL=<unset>"
check "CODEX_WRAPPER_REAL: argv is passed through" "$out" "arg=[app-server]"
set +e
out="$(env -i HOME="$HOME_T" PATH="$SHIM_BIN:$FAKE_BIN:/usr/bin:/bin" AGENT_VAULT_PROXY_PORT="$CLOSED_PORT" CODEX_WRAPPER_REAL="$TMPROOT/none" "$SHIM_BIN/codex" 2>&1)"
code=$?
set -e
if [[ $code == 127 ]] && grep -qF "CODEX_WRAPPER_REAL is not executable" <<<"$out"; then
  pass "missing CODEX_WRAPPER_REAL exits 127 instead of falling back to PATH"
else
  fail "missing CODEX_WRAPPER_REAL exits 127 instead of falling back to PATH" "code=$code out=$out"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
[[ $FAIL -eq 0 ]]
