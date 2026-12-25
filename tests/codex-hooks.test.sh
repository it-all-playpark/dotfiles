#!/usr/bin/env bash
# Smoke tests for Codex hook wrappers managed by dotfiles.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK_DIR="$REPO_ROOT/codex/hooks"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/codex-hooks-test.XXXXXX")"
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

run_test() {
  local name="$1"
  shift
  if "$@"; then
    pass "$name"
  else
    fail "$name" "command failed: $*"
  fi
}

echo "=== Codex hook wrapper tests ==="

for hook in \
  pretool-bash-credential-guard.sh \
  posttool-secret-mask.sh \
  permission-journal.sh \
  pre-compact-dump.sh \
  session-start-replay.sh \
  stop-unfinished-guard.sh \
  claude-hook-adapter.sh \
  memory-monitor.py; do
  if [[ -x "$HOOK_DIR/$hook" ]]; then
    pass "$hook is executable"
  else
    fail "$hook is executable" "missing or not executable: $HOOK_DIR/$hook"
  fi
done

run_test "shell syntax" bash -n \
  "$HOOK_DIR/pretool-bash-credential-guard.sh" \
  "$HOOK_DIR/posttool-secret-mask.sh" \
  "$HOOK_DIR/permission-journal.sh" \
  "$HOOK_DIR/pre-compact-dump.sh" \
  "$HOOK_DIR/session-start-replay.sh" \
  "$HOOK_DIR/stop-unfinished-guard.sh" \
  "$HOOK_DIR/claude-hook-adapter.sh"

if rg -q 'claude-code|\.claude|CLAUDE_' "$HOOK_DIR"; then
  fail "Codex hooks do not reference Claude runtime paths" "unexpected Claude reference under $HOOK_DIR"
else
  pass "Codex hooks do not reference Claude runtime paths"
fi

pretool_out="$(
  jq -n '{tool_name:"Bash", tool_input:{command:"echo $PROD_DATABASE_URL"}}' |
    "$HOOK_DIR/pretool-bash-credential-guard.sh"
)"
if [[ $(printf '%s' "$pretool_out" | jq -r '.hookSpecificOutput.permissionDecision // empty') == "deny" ]] &&
  [[ -n $(printf '%s' "$pretool_out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty') ]]; then
  pass "pretool credential guard detects prod env"
else
  fail "pretool credential guard detects prod env" "unexpected output: $pretool_out"
fi

set +e
aws_no_profile_out="$(
  jq -n '{tool_name:"Bash", tool_input:{command:"aws s3 ls"}}' |
    "$HOOK_DIR/pretool-bash-credential-guard.sh"
)"
aws_no_profile_rc=$?
set -e
if [[ $aws_no_profile_rc -eq 0 ]] &&
  [[ -z "$(printf '%s' "$aws_no_profile_out" | jq -r '.hookSpecificOutput.permissionDecision // empty')" ]]; then
  pass "pretool credential guard passes aws command without --profile"
else
  fail "pretool credential guard passes aws command without --profile" \
    "rc=$aws_no_profile_rc output=$aws_no_profile_out"
fi

set +e
benign_out="$(
  jq -n '{tool_name:"Bash", tool_input:{command:"ls -la"}}' |
    "$HOOK_DIR/pretool-bash-credential-guard.sh"
)"
benign_rc=$?
set -e
if [[ $benign_rc -eq 0 ]] &&
  [[ -z "$(printf '%s' "$benign_out" | jq -r '.hookSpecificOutput.permissionDecision // empty')" ]]; then
  pass "pretool credential guard passes benign command"
else
  fail "pretool credential guard passes benign command" "rc=$benign_rc output=$benign_out"
fi

# Codex の Bash の tool_response は出力全体の文字列。PostToolUse は出力の書き換えを受け付けないので、
# decision:block の reason（model に渡る結果を置き換える）にマスク済みの出力を入れる
posttool_out="$(
  jq -n --arg out 'TOKEN=ghp_1234567890123456789012345678901234567890' \
    '{tool_name:"Bash", tool_response:$out}' |
    "$HOOK_DIR/posttool-secret-mask.sh"
)"
if [[ $(printf '%s' "$posttool_out" | jq -r '.decision // empty') == "block" ]] &&
  printf '%s' "$posttool_out" | jq -e '.reason | contains("[REDACTED:GITHUB_TOKEN]") and (contains("ghp_") | not)' >/dev/null; then
  pass "posttool secret mask replaces output with redacted text"
else
  fail "posttool secret mask replaces output with redacted text" "unexpected output: $posttool_out"
fi

set +e
posttool_clean_out="$(
  jq -n '{tool_name:"Bash", tool_response:"hello"}' |
    "$HOOK_DIR/posttool-secret-mask.sh"
)"
posttool_clean_rc=$?
set -e
if [[ $posttool_clean_rc -eq 0 && -z $posttool_clean_out ]]; then
  pass "posttool secret mask passes output without secrets"
else
  fail "posttool secret mask passes output without secrets" "rc=$posttool_clean_rc output=$posttool_clean_out"
fi

# secret_mask_patterns_match_claude: Codex の検知パターンが Claude 用（playpark-core）と同じかを比べる。
# 秘密とみなすものを片方だけ直すと、もう片方の出力に秘密が素通しになるため。Codex と Claude の hook は返し方が違うので
# スクリプトは分けたまま、perl の置換の本体（コメントと空行を除く）だけを比べる。
SKILLS_PLUGINS_DIR="${SKILLS_PLUGINS_DIR:-${HOME}/ghq/github.com/it-all-playpark/claude-plugins/plugins}"
# mask_patterns <file>: mask_text の perl -0777 -pe '...' の中身を、行頭の空白・コメント行・空行を除いて出す
mask_patterns() {
  awk -v q="'" '$0 ~ "perl -0777 -pe " q "$" { f = 1; next } f && $0 ~ "^[[:space:]]*" q "$" { exit } f' "$1" |
    sed -E 's/^[[:space:]]+//; /^#/d; /^$/d'
}

if [[ -z $(mask_patterns "$HOOK_DIR/posttool-secret-mask.sh") ]]; then
  fail "secret mask patterns are extractable" "no perl substitutions found in $HOOK_DIR/posttool-secret-mask.sh"
else
  pass "secret mask patterns are extractable"
fi

claude_mask="$SKILLS_PLUGINS_DIR/playpark-core/hooks/posttool-secret-mask.sh"
if [[ -f $claude_mask ]]; then
  if diff_out=$(diff <(mask_patterns "$claude_mask") <(mask_patterns "$HOOK_DIR/posttool-secret-mask.sh")); then
    pass "secret mask patterns match Claude's playpark-core hook"
  else
    fail "secret mask patterns match Claude's playpark-core hook" "copy the patterns from $claude_mask: $diff_out"
  fi
else
  echo "  SKIP: secret mask patterns match Claude's playpark-core hook ($claude_mask not found)"
fi

# 比べ方自体が食い違いを見つけることを fixture で確かめる（checkout 無しでも走る）
fixture="$TMPROOT/mask-fixture.sh"
sed 's/AKIA\[0-9A-Z\]{16}/AKIA[0-9A-Z]{20}/' "$HOOK_DIR/posttool-secret-mask.sh" >"$fixture"
if ! diff -q <(mask_patterns "$fixture") <(mask_patterns "$HOOK_DIR/posttool-secret-mask.sh") >/dev/null; then
  pass "secret mask pattern comparison detects a changed pattern"
else
  fail "secret mask pattern comparison detects a changed pattern" "the fixture with a changed AKIA pattern compared equal"
fi

if grep -q '^@' "$REPO_ROOT/codex/AGENTS.md"; then
  fail "codex AGENTS.md has no @import lines" "Codex does not expand @file; write the rules inline"
else
  pass "codex AGENTS.md has no @import lines"
fi

# claude-hook-adapter.sh: Claude の guard の判定を Codex が受け付ける形（deny だけ）に変える
GUARDS="$TMPROOT/guards"
mkdir -p "$GUARDS" "$TMPROOT/work"
printf '%s\n' 'echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"no\"}}"' >"$GUARDS/deny.sh"
printf '%s\n' 'echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"confirm\"}}"' >"$GUARDS/ask.sh"
printf '%s\n' 'echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"allow\"}}"' >"$GUARDS/allow.sh"
printf '%s\n' 'echo blocked >&2; exit 2' >"$GUARDS/exit2.sh"
printf '%s\n' 'echo not-json' >"$GUARDS/garbage.sh"
printf '%s\n' 'pwd >"$PWD_OUT"' >"$GUARDS/pwd.sh"
adapter() {
  jq -n --arg cwd "$TMPROOT/work" '{tool_name:"Bash", cwd:$cwd, tool_input:{command:"git push"}}' |
    "$HOOK_DIR/claude-hook-adapter.sh" "$1"
}
adapter_decision() { adapter "$1" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
for case_ in "deny.sh deny" "ask.sh deny" "exit2.sh deny" "garbage.sh deny" "missing.sh deny" "allow.sh "; do
  guard="${case_%% *}"
  want="${case_#* }"
  got="$(adapter_decision "$GUARDS/$guard")"
  if [[ $got == "$want" ]]; then
    pass "claude-hook-adapter: $guard -> ${want:-pass}"
  else
    fail "claude-hook-adapter: $guard -> ${want:-pass}" "got: ${got:-pass}"
  fi
done
if adapter "$GUARDS/ask.sh" | jq -e '.hookSpecificOutput.permissionDecisionReason | startswith("confirm")' >/dev/null; then
  pass "claude-hook-adapter keeps the guard's reason"
else
  fail "claude-hook-adapter keeps the guard's reason" "$(adapter "$GUARDS/ask.sh")"
fi
PWD_OUT="$TMPROOT/pwd.out" adapter "$GUARDS/pwd.sh" >/dev/null
if [[ $(cat "$TMPROOT/pwd.out") == "$(cd "$TMPROOT/work" && pwd -P)" || $(cat "$TMPROOT/pwd.out") == "$TMPROOT/work" ]]; then
  pass "claude-hook-adapter runs the guard in the payload cwd"
else
  fail "claude-hook-adapter runs the guard in the payload cwd" "pwd: $(cat "$TMPROOT/pwd.out")"
fi
# 実物の Claude の guard（self-approve）を通しても deny になる
real_out="$(jq -n --arg cwd "$TMPROOT/work" '{tool_name:"Bash", cwd:$cwd, tool_input:{command:"gh pr review 1 --approve"}}' |
  "$HOOK_DIR/claude-hook-adapter.sh" "$REPO_ROOT/claude-code/hooks/pretool-gh-pr-self-approve-guard.sh")"
if [[ $(printf '%s' "$real_out" | jq -r '.hookSpecificOutput.permissionDecision // empty') == deny ]]; then
  pass "claude-hook-adapter denies gh pr review --approve via the Claude guard"
else
  fail "claude-hook-adapter denies gh pr review --approve via the Claude guard" "output: $real_out"
fi

# codex/requirements.toml の guard hook: 実在する Claude の guard を adapter 経由で呼び、PreToolUse は fail-closed
REQS="$REPO_ROOT/codex/requirements.toml"
for guard in allow-feature-push.sh pretool-gh-pr-self-approve-guard.sh pretool-public-repo-guard.sh pretool-npx-guard.sh; do
  if [[ -f "$REPO_ROOT/claude-code/hooks/$guard" ]] &&
    grep -qF "claude-hook-adapter.sh\" \"\$HOME/.claude/hooks/$guard\"" "$REQS"; then
    pass "requirements.toml runs $guard via the adapter"
  else
    fail "requirements.toml runs $guard via the adapter" "missing hook entry or guard file"
  fi
done
for script in pretool-bash-credential-guard.sh posttool-secret-mask.sh; do
  if [[ -f "$HOOK_DIR/$script" ]] && grep -qF "\$HOME/.codex/hooks/$script" "$REQS"; then
    pass "requirements.toml runs $script"
  else
    fail "requirements.toml runs $script" "missing hook entry or script"
  fi
done
pre_entries=$(awk '/^\[\[hooks\.PostToolUse\]\]/{exit} /^command = /{n++} END{print n+0}' "$REQS")
pre_blocks=$(awk '/^\[\[hooks\.PostToolUse\]\]/{exit} /^onFailure = "block"/{n++} END{print n+0}' "$REQS")
if [[ $pre_entries -gt 0 && $pre_entries -eq $pre_blocks ]]; then
  pass "PreToolUse guard hooks are fail-closed (onFailure = block)"
else
  fail "PreToolUse guard hooks are fail-closed (onFailure = block)" "commands=$pre_entries block=$pre_blocks"
fi
# activation が Linux で config.toml に足すので、requirements.toml は [hooks] の table しか持たない
if grep -E '^\[' "$REQS" | grep -vqE '^\[\[?hooks\.'; then
  fail "requirements.toml holds only [hooks] tables" "$(grep -E '^\[' "$REQS" | grep -vE '^\[\[?hooks\.')"
else
  pass "requirements.toml holds only [hooks] tables"
fi
if grep -qE '^\[\[?hooks' "$REPO_ROOT/codex/config.base.toml"; then
  fail "config.base.toml has no [hooks]" "guard hooks belong in codex/requirements.toml"
else
  pass "config.base.toml has no [hooks]"
fi
# shellcheck disable=SC2016
if grep -qF 'environment.etc."codex/requirements.toml".source = ../codex/requirements.toml;' "$REPO_ROOT/darwin/codex.nix" &&
  grep -qF './codex.nix' "$REPO_ROOT/darwin/default.nix"; then
  pass "nix-darwin links codex/requirements.toml to /etc/codex"
else
  fail "nix-darwin links codex/requirements.toml to /etc/codex" "check darwin/codex.nix and its import"
fi

# strip-managed-hooks.sh: hooks.json から requirements.toml と同じ hook だけを外す
STRIP="$REPO_ROOT/codex/lib/strip-managed-hooks.sh"
cat >"$TMPROOT/hooks.json" <<'JSON'
{"hooks":{
  "PreToolUse":[
    {"matcher":"Skill","hooks":[{"type":"command","command":"bash journal.sh track-skill"}]},
    {"matcher":"Bash","hooks":[{"type":"command","command":"bash '/Users/x/.codex/hooks/pretool-bash-credential-guard.sh'"}]}
  ],
  "PostToolUse":[
    {"matcher":"","hooks":[
      {"type":"command","command":"bash '/Users/x/.codex/hooks/posttool-secret-mask.sh'"},
      {"type":"command","command":"python3 '/Users/x/.codex/hooks/memory-monitor.py'"}
    ]}
  ],
  "SessionStart":[{"matcher":"startup","hooks":[
    {"type":"command","command":"SCRIPT=\"$HOME/.claude/skills/claude-zombie-kill/scripts/zombie-kill.sh\"; [[ -x \"$SCRIPT\" ]] && bash \"$SCRIPT\" --force --min-hours 48"}
  ]}],
  "Stop":[{"hooks":[{"type":"command","command":"other-tool codex-hook"}]}]
}}
JSON
bash "$STRIP" "$TMPROOT/hooks.json" >/dev/null
if ! grep -qE 'credential-guard|secret-mask|zombie-kill' "$TMPROOT/hooks.json" &&
  [[ "$(jq '.hooks | has("SessionStart")' "$TMPROOT/hooks.json")" == false ]] &&
  [[ "$(jq '[.hooks[][].hooks[]] | length' "$TMPROOT/hooks.json")" == 3 ]] &&
  [[ "$(jq '.hooks.PreToolUse | length' "$TMPROOT/hooks.json")" == 1 ]]; then
  pass "strip-managed-hooks removes only the guard and zombie-kill hooks and their empty groups"
else
  fail "strip-managed-hooks removes only the guard and zombie-kill hooks and their empty groups" "$(cat "$TMPROOT/hooks.json")"
fi
backups=$(find "$TMPROOT" -maxdepth 1 -name 'hooks.json.backup.*' | wc -l | tr -d ' ')
before="$(cat "$TMPROOT/hooks.json")"
bash "$STRIP" "$TMPROOT/hooks.json" >/dev/null
backups2=$(find "$TMPROOT" -maxdepth 1 -name 'hooks.json.backup.*' | wc -l | tr -d ' ')
if [[ $backups == 1 && $backups2 == 1 && "$(cat "$TMPROOT/hooks.json")" == "$before" ]]; then
  pass "strip-managed-hooks backs up once and leaves a clean file alone"
else
  fail "strip-managed-hooks backs up once and leaves a clean file alone" "backups=$backups,$backups2"
fi
bash "$STRIP" "$TMPROOT/missing.json"
pass "strip-managed-hooks ignores a missing hooks.json"

# dotfiles.rules が Claude の permissions.deny の Bash 規則を写している（glob が途中にある規則は prefix で書けないので除く）
RULES="$REPO_ROOT/codex/rules/dotfiles.rules"
jq -r '.permissions.deny[] | select(startswith("Bash("))' "$REPO_ROOT/claude-code/settings.json" >"$TMPROOT/claude-bash-deny"
missing_rules=()
while IFS= read -r entry; do
  cmd="${entry#Bash(}"
  cmd="${cmd%)}"
  cmd="${cmd% \*}"
  [[ $cmd == *'*'* ]] && continue
  read -r -a toks <<<"$cmd"
  found=0
  for ((n = ${#toks[@]}; n >= 1; n--)); do
    pattern=$(printf '"%s", ' "${toks[@]:0:n}")
    if grep -qF "prefix_rule(pattern=[${pattern%, }], decision=\"forbidden\")" "$RULES"; then
      found=1
      break
    fi
  done
  [[ $found -eq 1 ]] || missing_rules+=("$entry")
done <"$TMPROOT/claude-bash-deny"
if [[ ${#missing_rules[@]} -eq 0 ]]; then
  pass "dotfiles.rules forbids every Claude Bash deny entry"
else
  fail "dotfiles.rules forbids every Claude Bash deny entry" "missing: ${missing_rules[*]}"
fi

CODEX_HOME="$TMPROOT/codex" "$HOOK_DIR/permission-journal.sh" <<'JSON'
{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"git status"}}
JSON
if [[ -s "$TMPROOT/codex/log/permission-requests.jsonl" ]]; then
  pass "permission journal writes under CODEX_HOME"
else
  fail "permission journal writes under CODEX_HOME" "missing log"
fi

printf '{}' | "$HOOK_DIR/memory-monitor.py"
pass "memory monitor no-op exits cleanly"

for hook in pre-compact-dump.sh session-start-replay.sh stop-unfinished-guard.sh; do
  printf '{}' | "$HOOK_DIR/$hook"
  pass "$hook no-op exits cleanly"
done

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [[ $FAIL -gt 0 ]]; then
  echo "Failed tests:"
  for err in "${ERRORS[@]}"; do
    echo "  - ${err}"
  done
  exit 1
fi
