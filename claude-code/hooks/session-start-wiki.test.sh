#!/usr/bin/env bash
# Test suite for session-start-wiki.sh
#
# Usage: bash session-start-wiki.test.sh
#
# 共有 wiki の index.md を SessionStart の additionalContext で返す hook のテスト。
# wiki が無いとき・jq が無いときは何も出さずに exit 0、あるときは index を含む JSON を返す、
# index が 200 行を超えたら切る、pull は上流の新しい commit を取り込み、上流が無くても止まらないことを確かめる。
#
# Exit 0 on all pass, non-zero otherwise.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="${SCRIPT_DIR}/session-start-wiki.sh"

if [[ ! -x ${HOOK} ]]; then
  echo "FAIL: hook not executable: ${HOOK}" >&2
  exit 1
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/session-start-wiki-test.XXXXXX")"
trap 'rm -rf "$TMPROOT"' EXIT

PASS=0
FAIL=0
FAILURES=()
pass() {
  PASS=$((PASS + 1))
  echo "  ok: $1"
}
fail() {
  FAIL=$((FAIL + 1))
  FAILURES+=("$1: $2")
  echo "  FAIL: $1 — $2"
}

run_hook() { echo '{"hook_event_name":"SessionStart","source":"startup"}' | env "$@" bash "$HOOK"; }

gitc() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@"; }

echo "=== session-start-wiki.sh ==="

# missing_wiki_is_silent
out="$(run_hook AGENT_WIKI_DIR="$TMPROOT/none" AGENT_WIKI_PULL=0)" && rc=0 || rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass missing_wiki_is_silent; else fail missing_wiki_is_silent "rc=$rc out=$out"; fi

# default_dir_under_home
mkdir -p "$TMPROOT/home/ghq/github.com/it-all-playpark/agent-wiki"
echo "- [a](pages/a.md) — home の wiki" >"$TMPROOT/home/ghq/github.com/it-all-playpark/agent-wiki/index.md"
out="$(run_hook HOME="$TMPROOT/home" AGENT_WIKI_PULL=0)"
if jq -e '.hookSpecificOutput.additionalContext | contains("home の wiki")' >/dev/null <<<"$out"; then
  pass default_dir_under_home
else
  fail default_dir_under_home "out=$out"
fi

# emits_index_as_additional_context
W="$TMPROOT/wiki"
mkdir -p "$W"
printf '# idx\n- [x](pages/x.md) — 例のページ\n' >"$W/index.md"
out="$(run_hook AGENT_WIKI_DIR="$W" AGENT_WIKI_PULL=0)"
if jq -e --arg w "$W" '.hookSpecificOutput.hookEventName == "SessionStart"
    and (.hookSpecificOutput.additionalContext | contains("例のページ") and contains($w + "/AGENTS.md"))' >/dev/null <<<"$out"; then
  pass emits_index_as_additional_context
else
  fail emits_index_as_additional_context "out=$out"
fi

# no_jq_is_silent（jq だけ PATH から外す）
NOJQ="$TMPROOT/nojq"
mkdir -p "$NOJQ"
for t in bash head wc tr cat seq sleep git timeout; do
  p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$NOJQ/$t"
done
out="$(run_hook PATH="$NOJQ" AGENT_WIKI_DIR="$W" AGENT_WIKI_PULL=0)" && rc=0 || rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass no_jq_is_silent; else fail no_jq_is_silent "rc=$rc out=$out"; fi

# long_index_is_cut_at_200_lines
seq 1 250 | sed 's/^/- line /' >"$W/index.md"
out="$(run_hook AGENT_WIKI_DIR="$W" AGENT_WIKI_PULL=0)"
ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
if grep -qx -- '- line 200' <<<"$ctx" && ! grep -qx -- '- line 201' <<<"$ctx" && grep -q '250 行' <<<"$ctx"; then
  pass long_index_is_cut_at_200_lines
else
  fail long_index_is_cut_at_200_lines "context did not stop at line 200"
fi

# pull_brings_upstream_commit
UP="$TMPROOT/up.git"
gitc init -q --bare "$UP"
SEED="$TMPROOT/seed"
gitc clone -q "$UP" "$SEED" 2>/dev/null
echo "- 古い行" >"$SEED/index.md"
gitc -C "$SEED" add index.md && gitc -C "$SEED" commit -qm one && gitc -C "$SEED" push -q origin HEAD:main 2>/dev/null
CL="$TMPROOT/clone"
gitc clone -q -b main "$UP" "$CL"
echo "- 新しい行" >"$SEED/index.md"
gitc -C "$SEED" commit -qam two && gitc -C "$SEED" push -q origin HEAD:main 2>/dev/null
out="$(run_hook AGENT_WIKI_DIR="$CL")"
if jq -e '.hookSpecificOutput.additionalContext | contains("新しい行")' >/dev/null <<<"$out"; then
  pass pull_brings_upstream_commit
else
  fail pull_brings_upstream_commit "out=$out"
fi

# broken_upstream_keeps_local
gitc -C "$CL" remote set-url origin "$TMPROOT/missing.git"
out="$(run_hook AGENT_WIKI_DIR="$CL")" && rc=0 || rc=$?
if [ "$rc" -eq 0 ] && jq -e '.hookSpecificOutput.additionalContext | contains("新しい行")' >/dev/null <<<"$out"; then
  pass broken_upstream_keeps_local
else
  fail broken_upstream_keeps_local "rc=$rc out=$out"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "$FAIL" -gt 0 ]; then
  printf '  - %s\n' "${FAILURES[@]}"
  exit 1
fi
