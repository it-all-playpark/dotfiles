#!/usr/bin/env bash
# tests/sandbox-excluded-commands.test.sh
# Unit test for claude-code/settings.json's sandbox.excludedCommands array.
# Run from the repo root: bash tests/sandbox-excluded-commands.test.sh
# Requires: jq
#
# Verifies that the bin/ bare command names that must run outside the sandbox
# (resolved via PATH once skills#582 (dev-flow/playpark-core) and skills#585
# (playpark-skills)'s bin/ wrappers are installed) are registered in both their argument-less
# form (`<name>`) and argument-taking form (`<name> *`), that every bin in
# the skills checkout's plugins/*/bin/ is registered or listed in
# UNREGISTERED_BINS with a reason (issue #238), and that the
# pre-existing entries (zernio, etc.) are preserved
# unchanged. The .claude/skills 系 9 件は issue #179 で削除済み
# （skills#584 の 3 plugin 化に追従）。
# gh / git は issue #249 で削除済み（sandbox 内で agent-vault 経由で認証する）。
# skills の checkout 配下の glob と bats 系ランナーは脱出口になるので登録しない（無いことを確かめる）。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETTINGS="${REPO_ROOT}/claude-code/settings.json"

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

if ! command -v jq >/dev/null 2>&1; then
  echo "jq required" >&2
  exit 1
fi

echo "=== sandbox.excludedCommands unit tests ==="
echo ""

# ---------------------------------------------------------------------------
# settings_is_valid_json
# ---------------------------------------------------------------------------
echo "- settings_is_valid_json"
if jq empty "${SETTINGS}" >/dev/null 2>&1; then
  pass "settings_is_valid_json"
else
  fail "settings_is_valid_json" "${SETTINGS} is not valid JSON"
fi

EXCLUDED_JSON="$(jq -c '.sandbox.excludedCommands' "${SETTINGS}")"

has_entry() {
  jq -e --arg e "$1" 'index($e) != null' <<<"${EXCLUDED_JSON}" >/dev/null
}

count_entry() {
  jq --arg e "$1" 'map(select(. == $e)) | length' <<<"${EXCLUDED_JSON}"
}

BARE_NAMES=(
  "journal"
)

# ---------------------------------------------------------------------------
# bare_name_entries_present
# ---------------------------------------------------------------------------
echo "- bare_name_entries_present"
missing=()
for n in "${BARE_NAMES[@]}"; do
  has_entry "${n}" || missing+=("${n}")
  has_entry "${n} *" || missing+=("${n} *")
done
if [ "${#missing[@]}" -eq 0 ]; then
  pass "bare_name_entries_present"
else
  fail "bare_name_entries_present" "Missing entries: ${missing[*]}"
fi

# ---------------------------------------------------------------------------
# bare_name_entries_not_duplicated
# ---------------------------------------------------------------------------
echo "- bare_name_entries_not_duplicated"
dupes=()
for n in "${BARE_NAMES[@]}"; do
  c1="$(count_entry "${n}")"
  c2="$(count_entry "${n} *")"
  [ "${c1}" -eq 1 ] || dupes+=("${n} (count=${c1})")
  [ "${c2}" -eq 1 ] || dupes+=("${n} * (count=${c2})")
done
if [ "${#dupes[@]}" -eq 0 ]; then
  pass "bare_name_entries_not_duplicated"
else
  fail "bare_name_entries_not_duplicated" "Unexpected counts: ${dupes[*]}"
fi

# ---------------------------------------------------------------------------
# skills_bins_registered / skills_bins_check_detects_unregistered
# skills の plugins/*/bin/ にある bare 名は、sandbox 外で動かす必要があるものだけ
# excludedCommands に登録する。登録しない bin は理由つきでここに書く（"<name>|<reason>"）。
# どちらにも無い bin は分類漏れとして落とす（issue #238）。
# ---------------------------------------------------------------------------
UNREGISTERED_BINS=(
  "workspace-prebuild|repo の pnpm build を実行する。sandbox 外に出すと脱出口になる"
  "run-tests|repo の tests/run-*.sh や pnpm test を実行する。sandbox 外に出すと脱出口になる"
  "detect-and-install|repo の依存を install する（postinstall は repo の任意コード）。sandbox 外に出すと脱出口になる（skills #868）"
  "ensure-worktree-deps|detect-and-install を呼ぶ。sandbox 外に出すと脱出口になる（skills #868）"
  "redgreen-verify|repo のテストを実行する。sandbox 外に出すと脱出口になる（skills #868）"
  "pre-commit-hook|repo の pre-commit hook（repo の任意コード）を git hook run で実行する。sandbox 外に出すと脱出口になる（claude-plugins #1188）"
  "pre-push-hook|repo の pre-push hook（repo の任意コード）を git hook run で実行する。sandbox 外に出すと脱出口になる（claude-plugins #1435）"
  "local-verify|repo が宣言した検証コマンドを worktree で bash -c 実行する。sandbox 外に出すと脱出口になる（skills #863）"
  "verify-snapshot|clone に detect-and-install（postinstall は repo の任意コード）を走らせる。sandbox 外に出すと脱出口になる（claude-plugins #1457）"
  "devflow-stage|worktree で git add -A と reset を行い index だけを書く。gh も .git/config の書き込みも無い（claude-plugins #1459）"
  "ci-wait|gh も git 書き込みも呼ばない"
  "ac-lint|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "analyze-issue|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "check-ci|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "cross-repo-artifacts|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "detect-stack|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "dev-flow-prerun|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "dev-flow-ready-set|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "diff-risk-classify|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "diff-triage|worktree の git status / git diff --numstat を読むだけで、push / fetch / gh を呼ばず .git/config を書かない"
  "merge-tier-facts|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "pr-iterate-prerun|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "pr-push|push と pre-push hook（repo の任意コード）を sandbox 内で走らせる（skills #871）"
  "conflict-autoresolve|worktree 内のローカル merge だけで push / fetch / gh を呼ばない"
  "secfloor-classify|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "security-review-scope|worktree の git diff を node で判定するだけで、.git/config を書かず ssh / Keychain / ソケットも使わない"
  "security-review-codex-prep|保存先（TMPDIR の配下）に prompt.md・schema.json・cwd/ を node で書くだけで、git / gh・ssh・Keychain を使わない"
  "security-review-codex-result|保存先の result.json を node で読んで判定するだけで、git / gh・ssh・Keychain を使わない"
  "structural-classify|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "veridelta-archive|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "worktree-diff-hash|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "worktree-teardown|git / gh は sandbox 内で認証され、.git/config を書かない（skills #871）"
  "porcelain-verdict|node で porcelain 行を判定するだけで、git / gh を呼ばない（claude-plugins #1284）"
  "pr-closes-check|読み取りの gh pr view だけで、gh は sandbox 内で認証され .git/config を書かない（claude-plugins #1311）"
  "test-commands-prepare|git show / ls-tree で origin/<base> を読み TMPDIR の配下にだけ書く。.git/config を書かない（claude-plugins #1278）"
  "gmail-cleanup|gws の資格情報（~/.config/gws）は sandbox 内で読める"
  "gmail-receipts|gws の資格情報（~/.config/gws）は sandbox 内で読める"
  "ga-analyzer-fetch|GA4 API（*.googleapis.com）は sandbox 内から届く"
  "repo-dashboard|読み取りの gh（repo view / issue list / pr list / api）と jq だけで、gh は sandbox 内で認証され .git/config を書かない"
  "generate-thumbnail|codex を shell なし read-only で sandbox 用の CODEX_HOME から起動し、画像の書き込みは script だけが行う（claude-plugins #1115）"
  "skill-creator-init|gh も git 書き込みも呼ばない"
  "sns-announce-check-length|gh も git 書き込みも呼ばない"
  "sns-announce-extract-metadata|gh も git 書き込みも呼ばない"
  "sns-announce-get-posting-time|gh も git 書き込みも呼ばない"
  "sns-announce-load-config|gh も git 書き込みも呼ばない"
  "meeting|launchctl / osascript / claude -p を呼ぶので sandbox 外に出さない。setup / install は人間がターミナルで実行する"
  "security-review-isolated|claude -p を起動するので sandbox 外に出さない。人間がターミナルで実行する CLI（claude-plugins #1083）"
)
SKILLS_PLUGINS_DIR="${SKILLS_PLUGINS_DIR:-${HOME}/ghq/github.com/it-all-playpark/claude-plugins/plugins}"

is_intentionally_unregistered() {
  local entry
  for entry in "${UNREGISTERED_BINS[@]}"; do
    [ "${entry%%|*}" = "$1" ] && return 0
  done
  return 1
}

# plugins dir の bin のうち、bare 形・` *` 形のどちらかが未登録で、許可リストにも無いものを出す
unregistered_skills_bins() {
  local bin name
  for bin in "$1"/*/bin/*; do
    [ -f "${bin}" ] || continue
    name="$(basename "${bin}")"
    is_intentionally_unregistered "${name}" && continue
    if ! has_entry "${name}" || ! has_entry "${name} *"; then
      echo "${name}"
    fi
  done
}

echo "- skills_bins_registered"
if [ -d "${SKILLS_PLUGINS_DIR}" ]; then
  unregistered="$(unregistered_skills_bins "${SKILLS_PLUGINS_DIR}" | tr '\n' ' ')"
  if [ -z "${unregistered}" ]; then
    pass "skills_bins_registered"
  else
    fail "skills_bins_registered" "Not in excludedCommands nor UNREGISTERED_BINS: ${unregistered}"
  fi
else
  echo "  SKIP: skills_bins_registered (${SKILLS_PLUGINS_DIR} not found)"
fi

# UNREGISTERED_BINS に書いた bin は excludedCommands に入れない（両方にあると理由が嘘になる）
echo "- unregistered_bins_not_excluded"
excluded_unregistered=()
for entry in "${UNREGISTERED_BINS[@]}"; do
  name="${entry%%|*}"
  if has_entry "${name}"; then excluded_unregistered+=("${name}"); fi
  if has_entry "${name} *"; then excluded_unregistered+=("${name} *"); fi
done
if [ "${#excluded_unregistered[@]}" -eq 0 ]; then
  pass "unregistered_bins_not_excluded"
else
  fail "unregistered_bins_not_excluded" "Listed in UNREGISTERED_BINS but present in excludedCommands: ${excluded_unregistered[*]}"
fi

# 突き合わせ自体が未登録の bin を検出できることを fixture で確かめる（checkout 無しでも走る）
echo "- skills_bins_check_detects_unregistered"
FIXTURE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sandbox-excluded-fixture.XXXXXX")"
trap 'rm -rf "${FIXTURE_DIR}"' EXIT
mkdir -p "${FIXTURE_DIR}/dev-flow/bin" "${FIXTURE_DIR}/playpark-core/bin"
touch "${FIXTURE_DIR}/dev-flow/bin/ci-wait" \
  "${FIXTURE_DIR}/dev-flow/bin/unregistered-fixture-bin" \
  "${FIXTURE_DIR}/playpark-core/bin/journal"
detected="$(unregistered_skills_bins "${FIXTURE_DIR}")"
if [ "${detected}" = "unregistered-fixture-bin" ]; then
  pass "skills_bins_check_detects_unregistered"
else
  fail "skills_bins_check_detects_unregistered" "Expected only unregistered-fixture-bin, got: ${detected:-<none>}"
fi

# ---------------------------------------------------------------------------
# skills_checkout_globs_not_excluded
# skills の checkout（skills / skills-dev / skills-wt）は sandbox から書ける場所なので、
# そこのスクリプトを sandbox 外で実行させると脱出口になる。skills の実行物は
# plugin cache（sandbox から書けない）のパスか bin/ の bare 名で登録する。
# ---------------------------------------------------------------------------
echo "- skills_checkout_globs_not_excluded"
skills_checkout_left="$(jq -r '[.[] | select(test("it-all-playpark/(skills|claude-plugins)(-dev|-wt)?/"))] | join(", ")' <<<"${EXCLUDED_JSON}")"
if [ -z "${skills_checkout_left}" ]; then
  pass "skills_checkout_globs_not_excluded"
else
  fail "skills_checkout_globs_not_excluded" "Writable from sandbox but excluded: ${skills_checkout_left}"
fi

# ---------------------------------------------------------------------------
# test_runners_not_excluded
# bats や `bash tests/...` は任意のファイルを実行するランナーなので、sandbox 外に
# 出すと書き換えて脱出できる（05fe69a で削除）。
# ---------------------------------------------------------------------------
echo "- test_runners_not_excluded"
runners_left="$(jq -r '[.[] | select(test("^(bats|bash tests/)"))] | join(", ")' <<<"${EXCLUDED_JSON}")"
if [ -z "${runners_left}" ]; then
  pass "test_runners_not_excluded"
else
  fail "test_runners_not_excluded" "Should be removed but present: ${runners_left}"
fi

# ---------------------------------------------------------------------------
# dot_claude_skills_globs_removed
# ---------------------------------------------------------------------------
echo "- dot_claude_skills_globs_removed"
# shellcheck disable=SC2016,SC2088 # 意図的に非展開: settings.json に格納された literal string と照合する
REMOVED_GLOBS=(
  '~/.claude/skills/*'
  'bash ~/.claude/skills/*'
  'node ~/.claude/skills/*'
  'python3 ~/.claude/skills/*'
  'bash $HOME/.claude/skills/*'
  'python3 $HOME/.claude/skills/*'
)
still_present=()
for g in "${REMOVED_GLOBS[@]}"; do
  has_entry "${g}" && still_present+=("${g}")
done
if [ "${#still_present[@]}" -eq 0 ]; then
  pass "dot_claude_skills_globs_removed"
else
  fail "dot_claude_skills_globs_removed" "Should be removed but present: ${still_present[*]}"
fi

# ---------------------------------------------------------------------------
# ui_verify_server_removed
# ui-verify-server は repo が宣言した dev コマンド（repo の任意コード）を実行するので、
# sandbox 外に出すと脱出口になる。dev-flow の ui_verify は sandbox 内で回す（skills #766）。
# ---------------------------------------------------------------------------
echo "- ui_verify_server_removed"
if has_entry "ui-verify-server" || has_entry "ui-verify-server *"; then
  fail "ui_verify_server_removed" "ui-verify-server must not be in excludedCommands"
else
  pass "ui_verify_server_removed"
fi

# ---------------------------------------------------------------------------
# other_existing_entries_preserved
# ---------------------------------------------------------------------------
echo "- other_existing_entries_preserved"
OTHER_ENTRIES=(
  "zernio:*"
  "meeting play *"
  "meeting set-names *"
)
missing_other=()
for e in "${OTHER_ENTRIES[@]}"; do
  has_entry "${e}" || missing_other+=("${e}")
done
if [ "${#missing_other[@]}" -eq 0 ]; then
  pass "other_existing_entries_preserved"
else
  fail "other_existing_entries_preserved" "Missing entries: ${missing_other[*]}"
fi

# ---------------------------------------------------------------------------
# process_tools_by_sip_path
# top は setuid、pgrep は sysmond、lsof は他プロセスに届かず sandbox 内では
# 動かない。SIP 保護下の絶対パスで登録し、PATH で別物に解決されうる bare 名では
# 登録しない。見るだけに留め、kill / pkill は登録しない（止めるのは人間）。
# ---------------------------------------------------------------------------
echo "- process_tools_by_sip_path"
PROCESS_TOOLS=(
  "/usr/bin/top"
  "/usr/bin/pgrep"
  "/usr/sbin/lsof"
)
bad_process=()
for p in "${PROCESS_TOOLS[@]}"; do
  has_entry "${p} *" || bad_process+=("missing ${p} *")
  n="$(basename "${p}")"
  if has_entry "${n}" || has_entry "${n} *"; then bad_process+=("bare ${n}"); fi
done
if [ "${#bad_process[@]}" -eq 0 ]; then
  pass "process_tools_by_sip_path"
else
  fail "process_tools_by_sip_path" "${bad_process[*]}"
fi

# ---------------------------------------------------------------------------
# ps_not_excluded
# ps は `e` / `-E` で他プロセスの環境変数（wrapper が渡す agent-vault の
# HTTPS_PROXY）を出す。excludedCommands は前方一致なので option を絞っても
# 後ろに -E を足せる。bare 名・絶対パス・`ps:*` のどの形でも登録しない（issue #274）。
# ---------------------------------------------------------------------------
echo "- ps_not_excluded"
ps_left="$(jq -r '[.[] | select(test("^([^[:space:]]*/)?ps([[:space:]:*]|$)"))] | join(", ")' <<<"${EXCLUDED_JSON}")"
if [ -z "${ps_left}" ]; then
  pass "ps_not_excluded"
else
  fail "ps_not_excluded" "ps must not run outside the sandbox: ${ps_left}"
fi

# ---------------------------------------------------------------------------
# no_duplicate_entries
# ---------------------------------------------------------------------------
echo "- no_duplicate_entries"
total_len="$(jq 'length' <<<"${EXCLUDED_JSON}")"
unique_len="$(jq 'unique | length' <<<"${EXCLUDED_JSON}")"
if [ "${total_len}" -eq "${unique_len}" ]; then
  pass "no_duplicate_entries"
else
  fail "no_duplicate_entries" "length=${total_len} unique=${unique_len}"
fi

# ---------------------------------------------------------------------------
# total_entry_count
# ---------------------------------------------------------------------------
echo "- total_entry_count"
if [ "${total_len}" -eq 10 ]; then
  pass "total_entry_count"
else
  fail "total_entry_count" "Expected 10 entries, got ${total_len}"
fi

# ---------------------------------------------------------------------------
# no_path_glob: パス中の * は .. にも一致し、<dir>/../../<書ける場所>/x.sh が sandbox 外で走る
# （引数側の " *" は可）
# ---------------------------------------------------------------------------
echo "- no_path_glob"
path_globs="$(jq -r '.[] | select(test("/[^ ]*\\*"))' <<<"${EXCLUDED_JSON}")"
if [ -z "${path_globs}" ]; then
  pass "no_path_glob"
else
  fail "no_path_glob" "path globs in excludedCommands: ${path_globs}"
fi

# ---------------------------------------------------------------------------
# uv_cache_dir_rule_near_excluded_commands
# issue #317: env の UV_CACHE_DIR（sandbox 内から書ける場所）は excludedCommands の
# sandbox 外の起動にも渡る。settings.json にはコメントを書けないので、uv を使うものを
# excludedCommands に足すときは UV_CACHE_DIR を外す旨を .claude/rules/sandbox-settings.md に残す。
# ---------------------------------------------------------------------------
echo "- uv_cache_dir_rule_near_excluded_commands"
RULES="${REPO_ROOT}/claude-code/RULES.md"
sandbox_section="$(awk '/^## Sandbox$/ { in_s = 1; next } /^## / { in_s = 0 } in_s' "${RULES}")"
# settings を変えるときの制約は settings.json を開いたときだけ読み込む path-scoped rule に置く
settings_rules="$(cat "${REPO_ROOT}/.claude/rules/sandbox-settings.md")"
# バッククォートは RULES.md の文字どおりに照合するので展開させない
# shellcheck disable=SC2016
if grep -E '^- .*uv.*`excludedCommands`.*`UV_CACHE_DIR` を外す' <<<"${settings_rules}" >/dev/null; then
  pass "uv_cache_dir_rule_near_excluded_commands"
else
  fail "uv_cache_dir_rule_near_excluded_commands" ".claude/rules/sandbox-settings.md に「uv を使うものを excludedCommands に足すときは UV_CACHE_DIR を外す」行が無い"
fi

# ---------------------------------------------------------------------------
# sandbox_writable_env_host_exec_rule_after_uv_rule
# issue #443: env は host-exec の起動にも渡る。sandbox 内から書ける場所を指す変数を HOST_EXEC_ENV で外す旨を、
# 上の uv の行の直後に残す（settings.json との突き合わせは tests/agent-vault-managed-env.test.sh）
# ---------------------------------------------------------------------------
echo "- sandbox_writable_env_host_exec_rule_after_uv_rule"
# shellcheck disable=SC2016
if grep -A1 -E '^- .*uv.*`excludedCommands`.*`UV_CACHE_DIR` を外す' <<<"${settings_rules}" | tail -n +2 |
  grep -E '^- settings\.json の `env` で sandbox 内から書ける場所.*`HOST_EXEC_ENV`.*host-exec の起動から外す' >/dev/null; then
  pass "sandbox_writable_env_host_exec_rule_after_uv_rule"
else
  fail "sandbox_writable_env_host_exec_rule_after_uv_rule" ".claude/rules/sandbox-settings.md の uv の行の直後に「settings.json の env で sandbox 内から書ける場所を指す変数は、HOST_EXEC_ENV で host-exec の起動から外す」行が無い"
fi

# ---------------------------------------------------------------------------
# xdg_cache_home_rules
# issue #444: env の XDG_CACHE_HOME（sandbox 内から書ける場所）も excludedCommands の sandbox 外の起動に渡る。
# XDG_CACHE_HOME のキャッシュを使うものを excludedCommands に足すときは外す旨と、postinstall の EPERM の行で
# 手で向け直さずに env の XDG_CACHE_HOME で済む旨を RULES.md の Sandbox 節に残す。
# ---------------------------------------------------------------------------
echo "- xdg_cache_home_rules"
# shellcheck disable=SC2016
if ! grep -E '^- `XDG_CACHE_HOME` のキャッシュを使うもの.*`excludedCommands`.*`XDG_CACHE_HOME` を外す' <<<"${settings_rules}" >/dev/null; then
  fail "xdg_cache_home_rules" ".claude/rules/sandbox-settings.md に「XDG_CACHE_HOME のキャッシュを使うものを excludedCommands に足すときは XDG_CACHE_HOME を外す」行が無い"
elif ! grep -E '^- 依存の install が postinstall.*EPERM.*settings\.json の `env` の `XDG_CACHE_HOME`' <<<"${sandbox_section}" >/dev/null; then
  fail "xdg_cache_home_rules" "RULES.md の Sandbox 節の postinstall の EPERM の行が settings.json の env の XDG_CACHE_HOME を案内していない"
else
  pass "xdg_cache_home_rules"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  echo "Failed tests:"
  for err in "${ERRORS[@]}"; do
    echo "  - ${err}"
  done
  exit 1
fi
