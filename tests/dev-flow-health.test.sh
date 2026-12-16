#!/usr/bin/env bash
# tests/dev-flow-health.test.sh
# dev-flow-health の launchd agent の launcher（home-manager/home/file/dev-flow-health/dev-flow-health.sh）を確かめる。
# Run from anywhere: bash tests/dev-flow-health.test.sh
# Requires: git
#
# 偽の claude-plugins checkout に、受け取った引数を記録する daily.sh を置き、launcher が渡す引数を見る。
# launchd agent の定義そのもの（home-manager/programs/dev-flow-health.nix）は CI の darwin config 評価が確かめる。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAUNCHER="${REPO_ROOT}/home-manager/home/file/dev-flow-health/dev-flow-health.sh"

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

tmpbase="${TMPDIR:-/tmp}"
TMPROOT="$(mktemp -d "${tmpbase%/}/dev-flow-health-test.XXXXXX")"
trap 'rm -rf "${TMPROOT}"' EXIT

echo "=== dev-flow-health launcher tests ==="

REPO="${TMPROOT}/claude-plugins"
SCRIPTS="${REPO}/plugins/dev-flow/dev-flow-health/scripts"
WIKI="${TMPROOT}/agent-wiki"
JOURNAL="${TMPROOT}/journal"
mkdir -p "${SCRIPTS}" "${JOURNAL}"
git init --quiet "${WIKI}"

# write_daily <supports --wiki-dir: yes|no>: 引数と cwd を ARGS_FILE に書く daily.sh を置く
write_daily() {
  {
    echo '#!/usr/bin/env bash'
    if [ "$1" = yes ]; then
      echo '# daily.sh [--wiki-dir DIR]'
    fi
    # shellcheck disable=SC2016,SC2028 # daily.sh に書く本文なので展開しない
    echo 'printf "%s\n" "$(pwd -P)" "$@" >"${ARGS_FILE}"'
  } >"${SCRIPTS}/daily.sh"
}

# launch <mode> [env...]: launcher を走らせ、daily.sh が受けた引数を 1 行にして出す（走らなければ <none>）
launch() {
  local mode="$1"
  shift
  local args="${TMPROOT}/args"
  rm -f "${args}"
  env ARGS_FILE="${args}" DEV_FLOW_HEALTH_REPO="${REPO}" CLAUDE_JOURNAL_DIR="${JOURNAL}" "$@" \
    bash "${LAUNCHER}" "${mode}" >/dev/null 2>&1 || echo "exit=$?"
  if [ -f "${args}" ]; then
    tail -n +2 "${args}" | tr '\n' ' '
  else
    echo "<none>"
  fi
}

write_daily yes
got="$(launch daily AGENT_WIKI_DIR="${WIKI}")"
if [ "${got}" = "--repo ${REPO} --wiki-dir ${WIKI} " ]; then
  pass "daily_passes_wiki_dir_when_wiki_is_a_checkout"
else
  fail "daily_passes_wiki_dir_when_wiki_is_a_checkout" "got=${got}"
fi

cwd="$(head -n 1 "${TMPROOT}/args")"
if [ "${cwd}" = "$(cd "${REPO}" && pwd -P)" ]; then
  pass "daily_runs_in_the_checkout"
else
  fail "daily_runs_in_the_checkout" "cwd=${cwd}"
fi

got="$(launch daily AGENT_WIKI_DIR="${TMPROOT}/no-wiki")"
if [ "${got}" = "--repo ${REPO} " ]; then
  pass "daily_omits_wiki_dir_without_wiki_checkout"
else
  fail "daily_omits_wiki_dir_without_wiki_checkout" "got=${got}"
fi

write_daily no
got="$(launch daily AGENT_WIKI_DIR="${WIKI}")"
if [ "${got}" = "--repo ${REPO} " ]; then
  pass "daily_omits_wiki_dir_for_old_checkout"
else
  fail "daily_omits_wiki_dir_for_old_checkout" "got=${got}"
fi

write_daily yes
got="$(launch watch AGENT_WIKI_DIR="${WIKI}")"
if [ "${got}" = "--repo ${REPO} --journal-dir ${JOURNAL} " ]; then
  pass "watch_passes_journal_dir_and_no_wiki"
else
  fail "watch_passes_journal_dir_and_no_wiki" "got=${got}"
fi

rm -f "${SCRIPTS}/daily.sh"
out="$(env DEV_FLOW_HEALTH_REPO="${REPO}" bash "${LAUNCHER}" daily 2>&1)" && rc=0 || rc=$?
if [ "${rc}" -eq 0 ] && [[ ${out} == *"skip"* ]]; then
  pass "missing_checkout_is_a_no_op"
else
  fail "missing_checkout_is_a_no_op" "rc=${rc} out=${out}"
fi

write_daily yes
got="$(launch bogus)"
if [ "${got}" = "exit=2<none>" ] || [ "${got}" = $'exit=2\n<none>' ]; then
  pass "unknown_mode_exits_2"
else
  fail "unknown_mode_exits_2" "got=${got}"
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
echo "PASS: dev-flow-health"
