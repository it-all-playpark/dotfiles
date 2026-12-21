#!/usr/bin/env bash
# tests/sandbox-excluded-commands.test.sh
# Unit test for claude-code/settings.json's sandbox.excludedCommands array.
# Run from the repo root: bash tests/sandbox-excluded-commands.test.sh
# Requires: jq
#
# claude-plugins の plugin は実行物を libexec/ に置き、skill は `<plugin の場所>/libexec/<name>` の絶対パスで呼ぶ
# （top-level bin/ は claude.ai の plugin 配布に載らない）。plugin の場所は auto-update のたびに版の
# ディレクトリが変わるので、excludedCommands に固定の形では登録できない。sandbox 外が要るもの（outside）は
# 使うときに host-exec で動かす。ここでは、plugin の実行物の名前も libexec の絶対パスも登録されていないこと、
# libexec の全実行物が plugin の bin-sandbox.tsv で分類されていること（issue #238）、
# 残す entry（zernio 等）がそのままであることを確かめる。 The .claude/skills 系 9 件は issue #179 で削除済み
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

# ---------------------------------------------------------------------------
# retired_plugin_bare_names_removed
# plugin の bin/ を PATH に載せていた頃の bare 名。skill は libexec の絶対パスで呼ぶので一致せず、
# 残すと同じ名前の別物（PATH の先頭に置かれたもの）だけが sandbox 外で走る。
# ---------------------------------------------------------------------------
echo "- retired_plugin_bare_names_removed"
RETIRED=("journal" "journal *" "mem-triage" "mem-triage *" "meeting play *" "meeting set-names *")
retired_left=()
for e in "${RETIRED[@]}"; do
  has_entry "${e}" && retired_left+=("${e}")
done
if [ "${#retired_left[@]}" -eq 0 ]; then
  pass "retired_plugin_bare_names_removed"
else
  fail "retired_plugin_bare_names_removed" "Should be removed but present: ${retired_left[*]}"
fi

# ---------------------------------------------------------------------------
# skills_bins_match_classification / skills_bins_check_detects_mismatch
# plugins/<plugin>/libexec/ の実行物は、plugin 側の plugins/<plugin>/bin-sandbox.tsv が
# inside（sandbox 内で動かす）/ outside（sandbox 外が要る）に分類する（理由もそこに書く）。
# どちらも excludedCommands には入れない（名前・`*/libexec/<name>` のどの形でも）:
#   inside  → 外に出すと repo のコードを実行するものが脱出口になる
#   outside → plugin の場所が更新で変わるので固定で書けない。使うときに host-exec で動かす
#   分類が無いもの（tsv の行が無い・tsv が無い）は判断できないので落とす（issue #238）
# ---------------------------------------------------------------------------
SKILLS_PLUGINS_DIR="${SKILLS_PLUGINS_DIR:-${HOME}/ghq/github.com/it-all-playpark/claude-plugins/plugins}"

# plugins dir の libexec のうち分類が無いもの・excludedCommands に入っているものを "<理由>: <name>" の形で出す
mismatched_skills_bins() {
  local bin name plugin_dir tsv where
  for bin in "$1"/*/libexec/*; do
    [ -f "${bin}" ] || continue
    name="$(basename "${bin}")"
    plugin_dir="$(dirname "$(dirname "${bin}")")"
    tsv="${plugin_dir}/bin-sandbox.tsv"
    where=""
    [ -f "${tsv}" ] && where="$(awk -F'\t' -v n="${name}" '$1 == n { print $2; exit }' "${tsv}")"
    case "${where}" in
    inside | outside)
      if has_entry "${name}" || has_entry "${name} *" ||
        jq -e --arg n "${name}" 'any(.[]; test("/libexec/" + $n + "( |$)"))' <<<"${EXCLUDED_JSON}" >/dev/null; then
        echo "${where} but excluded: ${name}"
      fi
      ;;
    *) echo "unclassified: ${name}" ;;
    esac
  done
}

echo "- skills_bins_match_classification"
if [ -d "${SKILLS_PLUGINS_DIR}" ]; then
  mismatched="$(mismatched_skills_bins "${SKILLS_PLUGINS_DIR}" | paste -sd ',' -)"
  if [ -z "${mismatched}" ]; then
    pass "skills_bins_match_classification"
  else
    fail "skills_bins_match_classification" "excludedCommands does not match bin-sandbox.tsv: ${mismatched}"
  fi
else
  echo "  SKIP: skills_bins_match_classification (${SKILLS_PLUGINS_DIR} not found)"
fi

# 突き合わせ自体が分類漏れ・分類との食い違いを検出できることを fixture で確かめる（checkout 無しでも走る）
echo "- skills_bins_check_detects_mismatch"
FIXTURE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sandbox-excluded-fixture.XXXXXX")"
trap 'rm -rf "${FIXTURE_DIR}"' EXIT
mkdir -p "${FIXTURE_DIR}/dev-flow/libexec" "${FIXTURE_DIR}/playpark-core/libexec" "${FIXTURE_DIR}/no-tsv/libexec"
touch "${FIXTURE_DIR}/dev-flow/libexec/ci-wait" \
  "${FIXTURE_DIR}/dev-flow/libexec/unclassified-fixture-bin" \
  "${FIXTURE_DIR}/dev-flow/libexec/top" \
  "${FIXTURE_DIR}/playpark-core/libexec/journal" \
  "${FIXTURE_DIR}/no-tsv/libexec/no-tsv-fixture-bin"
# top は "/usr/bin/top *" の名前と同じだが、/libexec/top ではないので一致しない（検出されない）
printf '# header\nci-wait\tinside\tr\ntop\toutside\tr\n' >"${FIXTURE_DIR}/dev-flow/bin-sandbox.tsv"
printf 'journal\tinside\tr\n' >"${FIXTURE_DIR}/playpark-core/bin-sandbox.tsv"
EXCLUDED_JSON_SAVED="${EXCLUDED_JSON}"
EXCLUDED_JSON="$(jq -c '. + ["/x/dev-flow/libexec/ci-wait *"]' <<<"${EXCLUDED_JSON}")"
detected="$(mismatched_skills_bins "${FIXTURE_DIR}" | sort | paste -sd ',' -)"
EXCLUDED_JSON="${EXCLUDED_JSON_SAVED}"
expected="inside but excluded: ci-wait,unclassified: no-tsv-fixture-bin,unclassified: unclassified-fixture-bin"
if [ "${detected}" = "${expected}" ]; then
  pass "skills_bins_check_detects_mismatch"
else
  fail "skills_bins_check_detects_mismatch" "Expected ${expected}, got: ${detected:-<none>}"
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
if [ "${total_len}" -eq 4 ]; then
  pass "total_entry_count"
else
  fail "total_entry_count" "Expected 4 entries, got ${total_len}"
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
