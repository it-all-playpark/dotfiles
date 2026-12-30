#!/usr/bin/env bash
# tests/dev-flow-health.test.sh
# dev-flow-health の launchd agent の launcher（home-manager/home/file/dev-flow-health/dev-flow-health.sh）を確かめる。
# Run from anywhere: bash tests/dev-flow-health.test.sh
# Requires: git
#
# 偽の claude-plugins（origin と checkout）に、受け取った引数を記録する daily.sh を置き、launcher が動かす版と渡す引数を見る。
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

export GIT_CONFIG_GLOBAL="${TMPROOT}/gitconfig"
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main

UPSTREAM="${TMPROOT}/upstream"
REPO="${TMPROOT}/claude-plugins"
DAILY="plugins/dev-flow/dev-flow-health/scripts/daily.sh"
WIKI="${TMPROOT}/agent-wiki"
JOURNAL="${TMPROOT}/journal"
mkdir -p "${JOURNAL}"
git init --quiet "${WIKI}"
git init --quiet "${UPSTREAM}"
mkdir -p "$(dirname "${UPSTREAM}/${DAILY}")"

# release <version>: 版・cwd・commit・クラウドの run を取り込むか・引数を ARGS_FILE に書く daily.sh を upstream の main に commit する
release() {
  {
    echo '#!/usr/bin/env bash'
    # shellcheck disable=SC2016,SC2028 # daily.sh に書く本文なので展開しない
    echo 'printf "%s\n" '"$1"' "$(pwd -P)" "${DEV_FLOW_HEALTH_COMMIT}" "remote=${DEV_FLOW_HEALTH_REMOTE_RUNS:-0}" "$@" >"${ARGS_FILE}"; exit "${DAILY_EXIT:-0}"'
  } >"${UPSTREAM}/${DAILY}"
  git -C "${UPSTREAM}" add -A
  git -C "${UPSTREAM}" commit --quiet -m "$1"
}

# launch <mode> [env...]: launcher を走らせ、daily.sh が受けた引数を 1 行にして出す（走らなければ <none>）
ARGS="${TMPROOT}/args"
launch() {
  local mode="$1"
  shift
  rm -f "${ARGS}"
  mkdir -p "${TMPROOT}/tmp"
  env TMPDIR="${TMPROOT}/tmp" ARGS_FILE="${ARGS}" DEV_FLOW_HEALTH_REPO="${REPO}" CLAUDE_JOURNAL_DIR="${JOURNAL}" "$@" \
    bash "${LAUNCHER}" "${mode}" >/dev/null 2>&1 || echo "exit=$?"
  if [ -f "${ARGS}" ]; then
    tail -n +5 "${ARGS}" | tr '\n' ' '
  else
    echo "<none>"
  fi
}

# check <name> <got> <want>
check() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1" "got=$2 want=$3"
  fi
}

release v1
git clone --quiet "${UPSTREAM}" "${REPO}"

check "daily_passes_wiki_dir_when_wiki_is_a_checkout" \
  "$(launch daily AGENT_WIKI_DIR="${WIKI}")" "--repo ${REPO} --wiki-dir ${WIKI} "
check "daily_runs_in_the_checkout" "$(sed -n 2p "${ARGS}")" "$(cd "${REPO}" && pwd -P)"
check "daily_collects_remote_runs" "$(sed -n 4p "${ARGS}")" "remote=1"
check "daily_omits_wiki_dir_without_wiki_checkout" \
  "$(launch daily AGENT_WIKI_DIR="${TMPROOT}/no-wiki")" "--repo ${REPO} "
check "watch_passes_journal_dir_and_no_wiki" \
  "$(launch watch AGENT_WIKI_DIR="${WIKI}")" "--repo ${REPO} --journal-dir ${JOURNAL} "
check "watch_does_not_collect_remote_runs" "$(sed -n 4p "${ARGS}")" "remote=0"

# 作業中の branch と未 commit の変更がある checkout でも、origin/main の版を動かし、作業ツリーは変えない
git -C "${REPO}" checkout --quiet -b work
echo 'echo local' >"${REPO}/${DAILY}"
before="$(git -C "${REPO}" rev-parse HEAD) $(git -C "${REPO}" status --porcelain --branch)"
release v2
launch watch >/dev/null
check "watch_does_not_fetch" "$(sed -n 1p "${ARGS}")" "v1"
launch daily >/dev/null
check "daily_runs_latest_origin_main" "$(sed -n 1p "${ARGS}")" "v2"
check "daily_exports_the_commit_it_runs" "$(sed -n 3p "${ARGS}")" "$(git -C "${UPSTREAM}" rev-parse HEAD)"
launch watch >/dev/null
check "watch_uses_what_daily_fetched" "$(sed -n 1p "${ARGS}")" "v2"
check "working_tree_is_untouched" \
  "$(git -C "${REPO}" rev-parse HEAD) $(git -C "${REPO}" status --porcelain --branch)" "${before}"

check "exit_code_is_passed_through" "$(launch daily DAILY_EXIT=3 | head -n 1)" "exit=3"
check "extracted_scripts_are_removed" "$(ls -A "${TMPROOT}/tmp")" ""

mv "${UPSTREAM}" "${UPSTREAM}.gone"
launch daily >/dev/null
check "fetch_failure_uses_the_last_fetched_version" "$(sed -n 1p "${ARGS}")" "v2"
mv "${UPSTREAM}.gone" "${UPSTREAM}"

out="$(env DEV_FLOW_HEALTH_REPO="${TMPROOT}/no-repo" bash "${LAUNCHER}" daily 2>&1)" && rc=0 || rc=$?
if [ "${rc}" -eq 0 ] && [[ ${out} == *"skip"* ]]; then
  pass "missing_checkout_is_a_no_op"
else
  fail "missing_checkout_is_a_no_op" "rc=${rc} out=${out}"
fi

check "unknown_mode_exits_2" "$(launch bogus | tr '\n' ' ')" "exit=2 <none> "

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
