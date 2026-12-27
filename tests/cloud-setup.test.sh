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
#   6. links_pg_broker            - pg-broker が $HOME/.local/bin に入る
#   7. pg_broker_uses_cloud_docker - symlink 越しの create / delete が cloud/bin/lib/docker-vm を通って docker を呼ぶ（docker は偽物）
#   8. starts_daemon_when_down    - docker が応答しないときだけ dockerd を起動してから実行する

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

BROKER="$FAKE_HOME/.local/bin/pg-broker"
if [ "$(readlink "$BROKER")" = "$REPO_ROOT/cloud/bin/pg-broker" ] && [ -x "$BROKER" ]; then
  pass "6_links_pg_broker"
else
  fail "6_links_pg_broker" "$(ls -la "$FAKE_HOME/.local/bin" 2>&1)"
fi

# 偽の docker: daemon の状態を up ファイルで表し、呼ばれた引数を記録する。偽の dockerd は up ファイルを作る
FAKE_BIN="$TMPROOT/bin"
mkdir -p "$FAKE_BIN" "$TMPROOT/tmp"
cat >"$FAKE_BIN/docker" <<FAKE
#!/usr/bin/env bash
if [ "\$1" = info ]; then [ -e "$TMPROOT/up" ]; exit; fi
echo "\$*" >>"$TMPROOT/docker.log"
FAKE
cat >"$FAKE_BIN/dockerd" <<FAKE
#!/usr/bin/env bash
echo start >>"$TMPROOT/dockerd.log"
touch "$TMPROOT/up"
FAKE
chmod +x "$FAKE_BIN/docker" "$FAKE_BIN/dockerd"

# 該当する instance が無いので exit 1。docker ps まで届いたことを引数の記録で見る
: >"$TMPROOT/up"
out="$(PATH="$FAKE_BIN:$PATH" TMPDIR="$TMPROOT/tmp" "$BROKER" delete deadbeefdead 2>&1)" && rc=0 || rc=$?
if [ "$rc" -eq 1 ] && [[ $out == *"no pg-broker instance"* ]] && grep -q '^ps ' "$TMPROOT/docker.log" && [ ! -e "$TMPROOT/dockerd.log" ]; then
  pass "7_pg_broker_uses_cloud_docker"
else
  fail "7_pg_broker_uses_cloud_docker" "rc=$rc out=$out"
fi

if ! command -v flock >/dev/null 2>&1 || ! command -v setsid >/dev/null 2>&1; then
  echo "  SKIP: 8_starts_daemon_when_down（flock / setsid が無い。クラウドの Linux コンテナだけで動く経路）"
else
  rm -f "$TMPROOT/up" "$TMPROOT/docker.log"
  PATH="$FAKE_BIN:$PATH" TMPDIR="$TMPROOT/tmp" "$REPO_ROOT/cloud/bin/lib/docker-vm" ps -a >/dev/null 2>&1 || true
  if [ "$(cat "$TMPROOT/dockerd.log" 2>/dev/null)" = start ] && grep -q '^ps -a$' "$TMPROOT/docker.log"; then
    pass "8_starts_daemon_when_down"
  else
    fail "8_starts_daemon_when_down" "dockerd.log=$(cat "$TMPROOT/dockerd.log" 2>&1)"
  fi
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  for err in "${ERRORS[@]}"; do echo "  - ${err}"; done
  exit 1
fi
