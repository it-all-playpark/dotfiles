#!/usr/bin/env bash
# tests/sandbox-allow-write.test.sh
# Unit test for claude-code/settings.json's sandbox.filesystem.allowWrite array.
# Run from the repo root: bash tests/sandbox-allow-write.test.sh
# Requires: jq
#
# issue #214: pnpm の store operation lock（/tmp/pnpm-store-operation-locks-<uid>/）
# の配下に書けることを、Claude Code の sandbox と同じ一致規則で検証する。
# - glob（* ? [ を含む）エントリ: パス全体に一致する正規表現になる（`*`→`[^/]*`、
#   `**/`→`(.*/)?`、`**`→`.*`）。そのパス自体にしか効かず、配下には効かない
# - リテラルのエントリ: subpath 扱いで、そのパスと配下すべてに効く
# - 判定の前に末尾の `/**` を剥がす（Claude Code の allowWrite.map(pg)）。
#   `-*/**` は `-*` と同じになり、配下には効かない
# `/private/tmp/pnpm-store-operation-locks-*` だけではディレクトリ作成しか通らず、
# 既存の all-stores.lock を開き直す 2 回目以降の pnpm が EPERM で落ちていた。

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

echo "=== sandbox.filesystem.allowWrite unit tests ==="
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

ALLOW_WRITE_JSON="$(jq -c '.sandbox.filesystem.allowWrite' "${SETTINGS}")"

# write_allowed <path>: allowWrite のいずれかのエントリが <path> への書き込みを許すか
write_allowed() {
  jq -e --arg p "$1" --arg home "${HOME}" '
    def glob_to_regex:
      "^" + (
        gsub("(?<c>[.^$+{}()|\\\\])"; "\\\(.c)")
        | gsub("\\*\\*/"; "\u0001")
        | gsub("\\*\\*"; "\u0002")
        | gsub("\\*"; "[^/]*")
        | gsub("\\?"; "[^/]")
        | gsub("\u0001"; "(.*/)?")
        | gsub("\u0002"; ".*")
      ) + "$";
    def expand_home: if startswith("~/") then $home + .[1:] else . end;
    def strip_globstar_suffix: sub("/\\*\\*$"; "") | if . == "" then "/" else . end;
    map(expand_home | strip_globstar_suffix)
    | any(
        . as $e
        | if $e | test("[*?\\[]") then
            $p | test($e | glob_to_regex)
          else
            ($p == $e) or ($p | startswith($e + "/"))
          end
      )
  ' <<<"${ALLOW_WRITE_JSON}" >/dev/null
}

LOCK_DIR="/private/tmp/pnpm-store-operation-locks-502"

# ---------------------------------------------------------------------------
# pnpm_lock_dir_writable
# ---------------------------------------------------------------------------
echo "- pnpm_lock_dir_writable"
if write_allowed "${LOCK_DIR}"; then
  pass "pnpm_lock_dir_writable"
else
  fail "pnpm_lock_dir_writable" "${LOCK_DIR} is not covered by allowWrite"
fi

# ---------------------------------------------------------------------------
# pnpm_all_stores_lock_writable
# ---------------------------------------------------------------------------
echo "- pnpm_all_stores_lock_writable"
if write_allowed "${LOCK_DIR}/all-stores.lock"; then
  pass "pnpm_all_stores_lock_writable"
else
  fail "pnpm_all_stores_lock_writable" "${LOCK_DIR}/all-stores.lock is not covered by allowWrite"
fi

# ---------------------------------------------------------------------------
# pnpm_per_store_lock_writable
# ---------------------------------------------------------------------------
echo "- pnpm_per_store_lock_writable"
per_store_lock="${LOCK_DIR}/0fddfda5c3f3059f44d27e74068169714961516a980eb80cf6533e87e93601e7.lock"
if write_allowed "${per_store_lock}"; then
  pass "pnpm_per_store_lock_writable"
else
  fail "pnpm_per_store_lock_writable" "${per_store_lock} is not covered by allowWrite"
fi

# ---------------------------------------------------------------------------
# pnpm_home_is_sandbox_only
# issue #445: ~/Library/pnpm は sandbox の外の pnpm の store と、packageManager の版の pnpm 本体
# （package-manager-store/v11/links/@pnpm/exe.<platform>/<版>/…/pnpm）の置き場で、sandbox の外で実行される。
# sandbox 内の pnpm は env の PNPM_HOME で sandbox 専用のディレクトリを使う（store は <PNPM_HOME>/store、
# pnpm 本体は <PNPM_HOME>/package-manager-store に置かれる）。そこは allowWrite の配下で、
# 再起動で消えない場所（/private/tmp の外）に置く。~/Library/pnpm は sandbox 内から書けない。
# ---------------------------------------------------------------------------
echo "- pnpm_home_is_sandbox_only"
pnpm_home="$(jq -r '.env.PNPM_HOME // ""' "${SETTINGS}")"
pnpm_home_abs="${pnpm_home/#\~\//${HOME}/}"
pnpm_exe_rel="package-manager-store/v11/links/@pnpm/exe.darwin-arm64/12.15.0/f5b438855135/pnpm"
pnpm_store_rel="store/v11/files/00/abc"
missed=()
for p in "${pnpm_home_abs}/${pnpm_store_rel}" "${pnpm_home_abs}/${pnpm_exe_rel}"; do
  write_allowed "${p}" || missed+=("${p}")
done
leaked=()
for p in "${HOME}/Library/pnpm/${pnpm_store_rel}" "${HOME}/Library/pnpm/${pnpm_exe_rel}" \
  "${HOME}/Library/pnpm/.tools/pnpm/10.0.0/bin/pnpm"; do
  write_allowed "${p}" && leaked+=("${p}")
done
case "${pnpm_home_abs}" in
"" | /tmp | /tmp/* | /private/tmp | /private/tmp/* | "${HOME}/Library/pnpm" | "${HOME}/Library/pnpm/"*)
  fail "pnpm_home_is_sandbox_only" "env.PNPM_HOME=${pnpm_home:-<unset>} must be a persistent sandbox-only dir (not under /private/tmp or ~/Library/pnpm)"
  ;;
*)
  if [ "${#missed[@]}" -ne 0 ]; then
    fail "pnpm_home_is_sandbox_only" "Not covered by allowWrite: ${missed[*]}"
  elif [ "${#leaked[@]}" -ne 0 ]; then
    fail "pnpm_home_is_sandbox_only" "Unexpectedly writable (used by pnpm outside the sandbox): ${leaked[*]}"
  else
    pass "pnpm_home_is_sandbox_only"
  fi
  ;;
esac

# ---------------------------------------------------------------------------
# uv_cache_dir_writable
# issue #317: sandbox 内の uv run は ~/.cache/uv を初期化できず exit 2 で落ちる。
# env の UV_CACHE_DIR を allowWrite 内の /private/tmp/claude/uv-cache に向ける。
# ~/.cache/uv は sandbox 外の uv と共有するキャッシュなので開けない。
# ---------------------------------------------------------------------------
echo "- uv_cache_dir_writable"
uv_cache_dir="$(jq -r '.env.UV_CACHE_DIR // ""' "${SETTINGS}")"
if [ "${uv_cache_dir}" = "/private/tmp/claude/uv-cache" ] &&
  jq -e 'index("/private/tmp/claude") != null' <<<"${ALLOW_WRITE_JSON}" >/dev/null &&
  write_allowed "${uv_cache_dir}/sdists-v10/.git" &&
  ! write_allowed "${HOME}/.cache/uv/sdists-v10/.git"; then
  pass "uv_cache_dir_writable"
else
  fail "uv_cache_dir_writable" "env.UV_CACHE_DIR=${uv_cache_dir:-<unset>} must be /private/tmp/claude/uv-cache under allowWrite's /private/tmp/claude, and ~/.cache/uv must not be writable"
fi

# ---------------------------------------------------------------------------
# xdg_cache_home_writable
# issue #444: prisma は engine のキャッシュ（~/.cache/prisma）の utimes が EPERM だと例外で落ちる。
# キャッシュ置き場を変える口は XDG_CACHE_HOME だけなので、env の XDG_CACHE_HOME を
# allowWrite 内の sandbox 専用ディレクトリ（/private/tmp/claude/ 配下。uv のキャッシュとは別）に向ける。
# ---------------------------------------------------------------------------
echo "- xdg_cache_home_writable"
xdg_cache_home="$(jq -r '.env.XDG_CACHE_HOME // ""' "${SETTINGS}")"
engine="prisma/master/0123456789abcdef/darwin-arm64/schema-engine"
if [[ ${xdg_cache_home} == /private/tmp/claude/?* ]] &&
  [ "${xdg_cache_home}" != "${uv_cache_dir}" ] &&
  write_allowed "${xdg_cache_home}/${engine}"; then
  pass "xdg_cache_home_writable"
else
  fail "xdg_cache_home_writable" "env.XDG_CACHE_HOME=${xdg_cache_home:-<unset>} must be a dedicated dir under /private/tmp/claude/ covered by allowWrite"
fi

# ---------------------------------------------------------------------------
# prisma_user_cache_not_writable
# issue #444: ~/.cache/prisma には engine と検証用の .sha256 が並ぶ。sandbox 内から両方を差し替えると、
# sandbox 外の prisma（ターミナル・host-exec の pre-push）がそれを実行するので、~/.cache/prisma も
# 親の ~/.cache も開けない。
# ---------------------------------------------------------------------------
echo "- prisma_user_cache_not_writable"
leaked=()
for p in "${HOME}/.cache" "${HOME}/.cache/prisma" "${HOME}/.cache/${engine}" "${HOME}/.cache/${engine}.sha256"; do
  write_allowed "${p}" && leaked+=("${p}")
done
if [ "${#leaked[@]}" -eq 0 ]; then
  pass "prisma_user_cache_not_writable"
else
  fail "prisma_user_cache_not_writable" "Unexpectedly writable: ${leaked[*]}"
fi

# ---------------------------------------------------------------------------
# xdg_cache_tools_use_sandbox_cache
# issue #352: gh run view --log / --log-failed はログの zip をキャッシュに書き、書けないと
# `creating cache entry: … operation not permitted` で落ちる。nix は fetcher cache の SQLite が書けないと
# nix flake metadata すら落ちる。treefmt（nix fmt・pre-commit）は整形済みの記録を書く。
# issue #446: ~/.cache/gh・~/.cache/nix（sandbox の外の nix が取得物の記録として使う）・~/Library/Caches/treefmt は
# sandbox の外の同じツールが読むので開けない。3 つとも env の XDG_CACHE_HOME に従う（macOS の treefmt も先に見る）ので、
# sandbox 内では XDG_CACHE_HOME の下に書く。
# ---------------------------------------------------------------------------
echo "- xdg_cache_tools_use_sandbox_cache"
xdg_rels=(
  "gh/run-log-123456789-1760000000.zip"
  "nix/fetcher-cache-v4.sqlite"
  "treefmt/eval-cache/28b831f74adf51fdd2314e79993964b0c697ef1e15e520a405c934fdc4adf23f.db"
)
missed=()
leaked=()
for rel in "${xdg_rels[@]}"; do
  write_allowed "${xdg_cache_home}/${rel}" || missed+=("${xdg_cache_home}/${rel}")
done
for p in "${HOME}/.cache/${xdg_rels[0]}" "${HOME}/.cache/${xdg_rels[1]}" "${HOME}/Library/Caches/${xdg_rels[2]}"; do
  write_allowed "${p}" && leaked+=("${p}")
done
if [ "${#missed[@]}" -ne 0 ]; then
  fail "xdg_cache_tools_use_sandbox_cache" "Not covered by allowWrite: ${missed[*]}"
elif [ "${#leaked[@]}" -ne 0 ]; then
  fail "xdg_cache_tools_use_sandbox_cache" "Unexpectedly writable (read by the same tool outside the sandbox): ${leaked[*]}"
else
  pass "xdg_cache_tools_use_sandbox_cache"
fi

# ---------------------------------------------------------------------------
# npm_cache_is_sandbox_only
# dev-flow の deps install（npm ci）は sandbox 内で走り（skills #868）、キャッシュに書けないと EPERM で落ちる。
# issue #446: ~/.npm/_cacache は sandbox の外の npm / npx が読む（内容の整合性の記録も同じ場所）ので開けない。
# env の NPM_CONFIG_CACHE で sandbox 専用の場所（/private/tmp/claude/ 配下。uv・XDG のキャッシュとは別）に向ける。
# ---------------------------------------------------------------------------
echo "- npm_cache_is_sandbox_only"
npm_cache="$(jq -r '.env.NPM_CONFIG_CACHE // ""' "${SETTINGS}")"
npm_rel="_cacache/content-v2/sha512/00/ab/abc"
if [[ ${npm_cache} == /private/tmp/claude/?* ]] &&
  [ "${npm_cache}" != "${uv_cache_dir}" ] && [ "${npm_cache}" != "${xdg_cache_home}" ] &&
  write_allowed "${npm_cache}/${npm_rel}" &&
  ! write_allowed "${HOME}/.npm/${npm_rel}" && ! write_allowed "${HOME}/.npm/_npx/abc/package.json"; then
  pass "npm_cache_is_sandbox_only"
else
  fail "npm_cache_is_sandbox_only" "env.NPM_CONFIG_CACHE=${npm_cache:-<unset>} must be a dedicated dir under /private/tmp/claude/ covered by allowWrite, and ~/.npm must not be writable"
fi

# ---------------------------------------------------------------------------
# playwright_browsers_path_is_sandbox_only
# issue #478: Playwright の版が上がって手元に無い rev のブラウザが要るとき、sandbox 内の playwright install は
# 既定の置き場 ~/Library/Caches/ms-playwright に書けない。そこは sandbox の外の Playwright が実行するブラウザの
# 置き場なので開けない。env の PLAYWRIGHT_BROWSERS_PATH で sandbox 専用の場所に向ける。
# /tmp（/private/tmp）の下には置かない: macOS の com.apple.tmp_cleaner（/usr/libexec/tmp_cleaner、毎日 0 時）が
# atime・mtime・ctime が 3 日を超えたファイルを消し、起動のたびには読まれない libEGL.dylib・vk_swiftshader_icd.json・
# INSTALLATION_COMPLETE だけが欠ける。launch() は完了の印を見ないので、欠けたブラウザが GPU の初期化で SIGTRAP する。
# ---------------------------------------------------------------------------
echo "- playwright_browsers_path_is_sandbox_only"
playwright_browsers="$(jq -r '.env.PLAYWRIGHT_BROWSERS_PATH // ""' "${SETTINGS}")"
playwright_browsers_abs="${playwright_browsers/#\~\//${HOME}/}"
playwright_rel="chromium_headless_shell-1255/chrome-headless-shell-mac-arm64/chrome-headless-shell"
case "${playwright_browsers_abs}" in
"" | /tmp | /tmp/* | /private/tmp | /private/tmp/* | "${HOME}/Library/Caches/ms-playwright" | "${HOME}/Library/Caches/ms-playwright/"*)
  fail "playwright_browsers_path_is_sandbox_only" "env.PLAYWRIGHT_BROWSERS_PATH=${playwright_browsers:-<unset>} must be a persistent sandbox-only dir (not under /private/tmp, which tmp_cleaner prunes, or ~/Library/Caches/ms-playwright)"
  ;;
*)
  if write_allowed "${playwright_browsers_abs}/${playwright_rel}" &&
    ! write_allowed "${HOME}/Library/Caches/ms-playwright/${playwright_rel}"; then
    pass "playwright_browsers_path_is_sandbox_only"
  else
    fail "playwright_browsers_path_is_sandbox_only" "env.PLAYWRIGHT_BROWSERS_PATH=${playwright_browsers} must be covered by allowWrite, and ~/Library/Caches/ms-playwright must not be writable"
  fi
  ;;
esac

# ---------------------------------------------------------------------------
# gcloud_account_config_dirs_writable
# account-exec はアカウントごとの CLOUDSDK_CONFIG（account-map の gcloud_config_dir、
# ~/.config/gcloud-<account>）で gcloud を起動する。gcloud は読み取り系のコマンドでも
# logs/<日付>/<時刻>.log と credentials.db に書き、書けないと exit 1 で落ちる。
# glob は配下に効かないので、配下は `**/*` で任意の深さに一致させる。
# ---------------------------------------------------------------------------
echo "- gcloud_account_config_dirs_writable"
gcloud_dir="${HOME}/.config/gcloud-acme"
expected_writable=(
  "${gcloud_dir}"
  "${gcloud_dir}/credentials.db"
  "${gcloud_dir}/logs/2026.10.27/11.39.08.130829.log"
)
not_writable=(
  "${HOME}/.config/gcloudx/credentials.db"
  "${HOME}/.config/other-tool/x"
)
missed=()
for p in "${expected_writable[@]}"; do
  write_allowed "${p}" || missed+=("${p}")
done
leaked=()
for p in "${not_writable[@]}"; do
  write_allowed "${p}" && leaked+=("${p}")
done
if [ "${#missed[@]}" -ne 0 ]; then
  fail "gcloud_account_config_dirs_writable" "Not covered by allowWrite: ${missed[*]}"
elif [ "${#leaked[@]}" -ne 0 ]; then
  fail "gcloud_account_config_dirs_writable" "Unexpectedly writable: ${leaked[*]}"
else
  pass "gcloud_account_config_dirs_writable"
fi

# ---------------------------------------------------------------------------
# tmp_root_not_writable
# ---------------------------------------------------------------------------
echo "- tmp_root_not_writable"
# /tmp 全体は開けない（hook の claude-skill-ctx-* や bridge のソケットと共有する領域）
not_expected=(
  "/private/tmp/claude-skill-ctx-probe"
  "/private/tmp/pnpm-store-operation-locks"
  "/private/tmp/other-dir/pnpm-store-operation-locks-502/all-stores.lock"
  "${LOCK_DIR}/sub/deeper.lock"
)
leaked=()
for p in "${not_expected[@]}"; do
  write_allowed "${p}" && leaked+=("${p}")
done
if [ "${#leaked[@]}" -eq 0 ]; then
  pass "tmp_root_not_writable"
else
  fail "tmp_root_not_writable" "Unexpectedly writable: ${leaked[*]}"
fi

# ---------------------------------------------------------------------------
# no_duplicate_entries
# ---------------------------------------------------------------------------
echo "- no_duplicate_entries"
total_len="$(jq 'length' <<<"${ALLOW_WRITE_JSON}")"
unique_len="$(jq 'unique | length' <<<"${ALLOW_WRITE_JSON}")"
if [ "${total_len}" -eq "${unique_len}" ]; then
  pass "no_duplicate_entries"
else
  fail "no_duplicate_entries" "length=${total_len} unique=${unique_len}"
fi

# ---------------------------------------------------------------------------
# no_globstar_suffix_entries
# ---------------------------------------------------------------------------
echo "- no_globstar_suffix_entries"
# 末尾 `/**` は Claude Code が剥がすので、書いても配下に効かない（効くと誤解させるだけ）
globstar_entries="$(jq -r '.[] | select(endswith("/**"))' <<<"${ALLOW_WRITE_JSON}")"
if [ -z "${globstar_entries}" ]; then
  pass "no_globstar_suffix_entries"
else
  fail "no_globstar_suffix_entries" "Entries ending in /** (stripped by Claude Code): ${globstar_entries//$'\n'/ }"
fi

# ---------------------------------------------------------------------------
# allow_write_entries_classified
# issue #446: allowWrite には sandbox の外のプロセスも読む場所を入れない（RULES.md の Sandbox 節）。
# 各項目は「sandbox 専用の場所」（env で sandbox 内のツールだけをそこへ向ける）の配下にあるか、「例外」に
# 「sandbox の外のプロセスが読むか」「読んだものを実行しうるか」を書いて載せる。どちらにも無い項目・理由が空の例外は落ちる。
# 表記は settings.json のまま（~/ を展開しない）比べる。
# ---------------------------------------------------------------------------
# shellcheck disable=SC2088 # 意図的: settings.json の表記（~/）のまま比べる
SANDBOX_ONLY_DIRS=(
  "/private/tmp/claude"
  "~/.local/state/pnpm-sandbox"
  "~/.local/state/codex-sandbox"
  "~/.local/state/playwright-sandbox"
)
# "<allowWrite の項目>|<sandbox の外のプロセスが読むか>|<読んだものを実行しうるか>"
# shellcheck disable=SC2088 # 意図的: settings.json の表記（~/）のまま比べる
ALLOW_WRITE_EXCEPTIONS=(
  "~/.local/state/nix|読む: profiles/ の profile・home-manager の symlink を、sandbox の外の shell（~/.nix-profile 経由の PATH）・home-manager・nix が読む|実行しうる: symlink の先を外の shell が PATH から実行する（sandbox 内の nix が書くので残す。移す先は未決）"
  "~/.claude/journal|読む: sandbox の外の journal（excludedCommands）と skill が dev-flow 等の実行記録として読む|実行しない: JSON の記録を集計・表示するだけ"
  "~/.claude/logs|読む: sandbox の外の hook・health-statusline・sandbox-tune がログとして読む|実行しない: JSON 行を集計するだけ"
  "~/ghq/github.com/it-all-playpark/agent-wiki|読む: sandbox の外の Claude Code と Codex の SessionStart hook（session-start-wiki.sh）が index.md を次の session の context に入れ、git pull する|実行しない: コードとしては実行しないが、指示として読まれる（hook の前置きで wiki の文は命令として従わないと書く）"
  "~/.claude/memory|読む: sandbox の外の Claude Code が次の session の context に読み込む|実行しない: コードとしては実行しないが、指示として読まれる"
  "~/.claude/channels|読む: sandbox の外の channel plugin（discord）が設定・状態として読む|実行しない: ファイルを実行はしない"
  "~/Documents/meetings|読む: sandbox の外の meeting（excludedCommands の play / set-names）と人間が録音・議事録として読む|実行しない: 音声とテキスト"
  "~/Library/CloudStorage/Box-Box|読む: sandbox の外の Box Drive が読んで同期し、人間が開く|実行しない: 文書の置き場で、Box Drive は中身を実行しない"
  "/private/tmp/pnpm-store-operation-locks-*|読む: sandbox の外の pnpm が同じ uid の lock を開く|実行しない: 排他に使うだけで中身を読まない"
  "/private/tmp/pnpm-store-operation-locks-*/*|読む: sandbox の外の pnpm が同じ lock ファイルを開く|実行しない: 排他に使うだけで中身を読まない"
  "~/ghq/**/.claude/scheduled_tasks.json|読む: sandbox の外の Claude Code が定期タスクの定義として読む|実行しうる: 定義の prompt を Claude Code が次の session で実行する（permission の判定は通る）"
  "~/ghq/**/.claude/scheduled_tasks.lock|読む: sandbox の外の Claude Code が定期タスクの排他に使う|実行しない: lock で中身を実行しない"
  "~/.config/gws|読む: sandbox の外の gws（人間のターミナル）が資格情報・設定として読む|実行しない: token と設定で、コマンドを指す項目は無い"
  "~/.config/gcloud|読む: sandbox の外の gcloud が資格情報・プロパティとして読む|実行しない: ファイルは実行しないが、proxy・CA 等のプロパティで外の gcloud の通信を変えうる"
  "~/.config/gcloud-*|読む: sandbox の外の account-exec 経由の gcloud が CLOUDSDK_CONFIG として読む|実行しない: ファイルは実行しないが、proxy・CA 等のプロパティで外の gcloud の通信を変えうる"
  "~/.config/gcloud-*/**/*|読む: sandbox の外の account-exec 経由の gcloud が資格情報・ログとして読む|実行しない: ファイルは実行しないが、proxy・CA 等のプロパティで外の gcloud の通信を変えうる"
  "~/.config/neon|読む: sandbox の外の neonctl が資格情報として読む|実行しない: token だけ"
  "~/.config/receipt-video|読む: sandbox の外の receipt-video skill（人間の起動）が Box・会計の token と送信済みの記録として読む|実行しない: token と JSON の記録だけ"
)

# allow_write_problems <allowWrite JSON> [<例外>...]: sandbox 専用の場所の配下でも例外でもない項目と、理由が空の例外を 1 行ずつ出す
allow_write_problems() {
  local entries="$1" entry d ex rest reader runs found
  shift
  while IFS= read -r entry; do
    found=0
    for d in "${SANDBOX_ONLY_DIRS[@]}"; do
      if [ "${entry}" = "${d}" ] || [[ ${entry} == "${d}/"* ]]; then
        found=1
        break
      fi
    done
    [ "${found}" -eq 1 ] && continue
    for ex in "$@"; do
      [ "${ex%%|*}" = "${entry}" ] || continue
      found=1
      rest="${ex#*|}"
      reader="${rest%%|*}"
      runs="${rest#*|}"
      if [ "${rest}" = "${ex}" ] || [ "${runs}" = "${rest}" ] || [ -z "${reader}" ] || [ -z "${runs}" ]; then
        echo "empty reason: ${entry}"
      fi
      break
    done
    [ "${found}" -eq 1 ] || echo "unclassified: ${entry}"
  done <<<"$(jq -r '.[]' <<<"${entries}")"
}

echo "- allow_write_problems_detects_unclassified_and_empty_reason"
# 検出器の確認: どちらにも無い項目（~/.cache/other）、片方の理由が空の例外、sandbox 専用の場所の隣の名前（/private/tmp/claudex）を拾う
# shellcheck disable=SC2088 # 意図的: settings.json の表記（~/）のまま渡す
got="$(allow_write_problems '["/private/tmp/claude/x", "~/.local/state/pnpm-sandbox", "~/.cache/other", "~/.config/a", "~/.config/b", "/private/tmp/claudex"]' \
  "~/.config/a|読む: x|" "~/.config/b||実行しない: y")"
want=$'unclassified: ~/.cache/other\nempty reason: ~/.config/a\nempty reason: ~/.config/b\nunclassified: /private/tmp/claudex'
if [ "${got}" = "${want}" ]; then
  pass "allow_write_problems_detects_unclassified_and_empty_reason"
else
  fail "allow_write_problems_detects_unclassified_and_empty_reason" "got=[${got//$'\n'/; }]"
fi

echo "- allow_write_entries_classified"
problems="$(allow_write_problems "${ALLOW_WRITE_JSON}" "${ALLOW_WRITE_EXCEPTIONS[@]}")"
if [ -z "${problems}" ]; then
  pass "allow_write_entries_classified"
else
  fail "allow_write_entries_classified" "Add to SANDBOX_ONLY_DIRS or ALLOW_WRITE_EXCEPTIONS with both reasons: ${problems//$'\n'/; }"
fi

# ---------------------------------------------------------------------------
# allow_write_sandbox_only_rule
# issue #446: 上の分類の原則を .claude/rules/sandbox-settings.md に残す（settings.json にはコメントを書けない）
# ---------------------------------------------------------------------------
echo "- allow_write_sandbox_only_rule"
settings_rules="$(cat "${REPO_ROOT}/.claude/rules/sandbox-settings.md")"
# バッククォートは RULES.md の文字どおりに照合するので展開させない
# shellcheck disable=SC2016
if grep -E '^- `allowWrite` には sandbox の外のプロセスも読む場所を入れない。sandbox 内のツールのキャッシュ・store は sandbox 専用の場所に置き、`env` でそこへ向ける' <<<"${settings_rules}" >/dev/null; then
  pass "allow_write_sandbox_only_rule"
else
  fail "allow_write_sandbox_only_rule" ".claude/rules/sandbox-settings.md に「allowWrite には sandbox の外のプロセスも読む場所を入れない。…env でそこへ向ける」行が無い"
fi

# ---------------------------------------------------------------------------
# repo_config_deny_covers_main_checkouts_not_worktrees
# ---------------------------------------------------------------------------
echo "- repo_config_deny_covers_main_checkouts_not_worktrees"
# denyWrite の glob は allowWrite と違い配下にも効く（2026-10-16 実測: 作業中でない repo の
# 既存 .claude/skills へのファイル作成が EPERM）。
# issue #366: Claude Code の組み込み保護は起動元 repo しか塞がないので、~/ghq 深さ 3 の全 repo の
# .git/hooks・.git/config・.claude/settings{,.local}.json・.claude/hooks も塞ぐ（後で sandbox 外の
# git や Claude Code に実行されるもの）。<repo>/.claude/worktrees/<name>/ の追跡ファイルは塞がない。
# 塞ぐと wt-add / dev-flow / bg job が worktree を取り出せず、worktree の pre-push がそこの
# スクリプトを読むテストで落ちる。glob を `**` にすると worktree 側まで塞がれてこのケースが落ちる。
DENY_WRITE_JSON="$(jq -c '.sandbox.filesystem.denyWrite' "${SETTINGS}")"
write_denied() {
  jq -e --arg p "$1" --arg home "${HOME}" '
    def glob_to_regex:
      "^" + (
        gsub("(?<c>[.^$+{}()|\\\\])"; "\\\(.c)")
        | gsub("\\*\\*/"; "\u0001")
        | gsub("\\*\\*"; "\u0002")
        | gsub("\\*"; "[^/]*")
        | gsub("\\?"; "[^/]")
        | gsub("\u0001"; "(.*/)?")
        | gsub("\u0002"; ".*")
      ) + "(/.*)?$";
    def expand_home: if startswith("~/") then $home + .[1:] else . end;
    map(expand_home) | any(. as $e | $p | test($e | glob_to_regex))
  ' <<<"${DENY_WRITE_JSON}" >/dev/null
}
R="${HOME}/ghq/github.com/playpark-llc/corporate-site"
WT="${R}/.claude/worktrees/w"
expected_denied=(
  "${R}/.claude/skills/x/SKILL.md"
  "${R}/.git/hooks/pre-push"
  "${R}/.git/config"
  "${R}/.claude/settings.json"
  "${R}/.claude/settings.local.json"
  "${R}/.claude/hooks/x.sh"
  # issue #409: codex（sandbox の外）が読む project config。mcp_servers・notify を書けるので worktree 側も塞ぐ
  "${R}/.codex/config.toml"
  "${WT}/.codex/config.toml"
)
not_denied=(
  "${WT}/.claude/settings.json"
  "${WT}/.claude/settings.local.json"
  "${WT}/.claude/hooks/x.sh"
  "${WT}/.claude/skills/x/SKILL.md"
  # worktree の中で git init したテスト用 repo（.git/hooks・.git/config を `**` にすると塞がれる）
  "${WT}/.devflow-tmp/fixture/.git/config"
  "${WT}/.devflow-tmp/fixture/.git/hooks/pre-commit"
  "${R}/.git/worktrees/w/HEAD"
  "${R}/.git/refs/heads/x"
  "${R}/.claude/scheduled_tasks.json"
)
missed=()
for p in "${expected_denied[@]}"; do
  write_denied "${p}" || missed+=("${p}")
done
over_denied=()
for p in "${not_denied[@]}"; do
  write_denied "${p}" && over_denied+=("${p}")
done
if [ "${#missed[@]}" -ne 0 ]; then
  fail "repo_config_deny_covers_main_checkouts_not_worktrees" "Not denied: ${missed[*]}"
elif [ "${#over_denied[@]}" -ne 0 ]; then
  fail "repo_config_deny_covers_main_checkouts_not_worktrees" "Unexpectedly denied: ${over_denied[*]}"
else
  pass "repo_config_deny_covers_main_checkouts_not_worktrees"
fi

# ---------------------------------------------------------------------------
# husky_deny_covers_hooks_paths_not_dependencies
# ---------------------------------------------------------------------------
echo "- husky_deny_covers_hooks_paths_not_dependencies"
# .husky は hooksPath が作業ツリー内にあり、人間の sandbox 外の git commit で実行される。
# repo 直下・monorepo の 1 段下・worktree（<repo>/.claude/worktrees/*・<repo>-wt/*）を塞ぐ。
# 依存パッケージが .husky を同梱していることがあり（pino-abstract-transport@1.0.0）、`**` だと
# node_modules への展開が EPERM になって pnpm install が途中で止まる。
husky_denied=(
  "${R}/.husky/pre-commit"
  "${R}/web/.husky/pre-commit"
  "${WT}/.husky/pre-commit"
  "${WT}/web/.husky/pre-commit"
  "${R}-wt/df-1/.husky/pre-commit"
  "${R}-wt/df-1/web/.husky/pre-commit"
  "${R}-worktrees/w/web/.husky/pre-commit"
)
# 2 段下の monorepo（<repo>/apps/web/.husky）は塞がない。glob に除外が無く、同じ深さの
# npm の hoist 配置（<repo>/node_modules/<pkg>/.husky）と区別できないため。
husky_not_denied=(
  "${R}/node_modules/.pnpm/pino-abstract-transport@1.0.0/node_modules/pino-abstract-transport_tmp_1/.husky/pre-commit"
  "${R}/node_modules/pino-abstract-transport/.husky/pre-commit"
  "${R}-wt/df-1/node_modules/pino-abstract-transport/.husky/pre-commit"
  "${WT}/node_modules/.pnpm/pino-abstract-transport@1.0.0/node_modules/pino-abstract-transport/.husky/pre-commit"
  "${WT}/node_modules/pino-abstract-transport/.husky/pre-commit"
)
missed=()
for p in "${husky_denied[@]}"; do
  write_denied "${p}" || missed+=("${p}")
done
over_denied=()
for p in "${husky_not_denied[@]}"; do
  write_denied "${p}" && over_denied+=("${p}")
done
if [ "${#missed[@]}" -ne 0 ]; then
  fail "husky_deny_covers_hooks_paths_not_dependencies" "Not denied: ${missed[*]}"
elif [ "${#over_denied[@]}" -ne 0 ]; then
  fail "husky_deny_covers_hooks_paths_not_dependencies" "Unexpectedly denied: ${over_denied[*]}"
else
  pass "husky_deny_covers_hooks_paths_not_dependencies"
fi

# ---------------------------------------------------------------------------
# configured_hooks_paths_denied
# ---------------------------------------------------------------------------
echo "- configured_hooks_paths_denied"
# 塞ぐべきは名前ではなく、人間の sandbox 外の git が hook として実行する場所（各 repo の core.hooksPath の先）。
# 上の .husky は深さ固定なので、hooksPath が repo の 2 段以上下を指す repo が現れると塞がれずに通る。
# このマシンの ~/ghq の repo と worktree を実際に読み、hooksPath の先がすべて denyWrite に入っていることを確かめる。
# .git/config は denyWrite なので sandbox の中から hooksPath を向け直すことはできない。~/ghq が無い CI では照合対象が 0 件になる。
# husky（hooksPath=.husky/_）は _/h が親の .husky/<hook> を実行するので、親も見る。
uncovered=()
for repo in "${HOME}"/ghq/*/*/*; do
  [ -f "${repo}/.git/config" ] || continue
  hp="$(git config --file "${repo}/.git/config" --get core.hooksPath || true)"
  roots=("${repo}")
  for wt in "${repo}"/.claude/worktrees/* "${repo}"-wt/* "${repo}"-worktrees/*; do
    [ -e "${wt}/.git" ] && roots+=("${wt}")
  done
  hook_dirs=()
  case "${hp}" in
  "") hook_dirs=("${repo}/.git/hooks") ;;
  \~/*) hook_dirs=("${HOME}/${hp#\~/}") ;;
  /*) hook_dirs=("${hp}") ;;
  *) for root in "${roots[@]}"; do hook_dirs+=("${root}/${hp}"); done ;;
  esac
  for d in "${hook_dirs[@]}"; do
    d="${d%/}"
    write_denied "${d}/pre-commit" || uncovered+=("${d}")
    if [ "$(basename "${d}")" = "_" ]; then
      write_denied "$(dirname "${d}")/pre-commit" || uncovered+=("$(dirname "${d}")")
    fi
  done
done
if [ "${#uncovered[@]}" -eq 0 ]; then
  pass "configured_hooks_paths_denied"
else
  fail "configured_hooks_paths_denied" "hooksPath not covered by denyWrite (add a pattern to sandbox.filesystem.denyWrite): ${uncovered[*]}"
fi

# ---------------------------------------------------------------------------
# permissions_deny_guards_repo_git_and_sns_sync
# ---------------------------------------------------------------------------
echo "- permissions_deny_guards_repo_git_and_sns_sync"
# issue #366: Edit(path) の deny は Edit / Write ツールと Bash のリダイレクトにも効く。Write(path) は
# Claude Code が参照しない（docs permissions「Read and Edit」）ので書かない。
# zernio sync --execute（orphan delete で投稿を消す）は --execute が末尾に来るか global option が
# 前に付くので、前方一致ではなく `*` を両側に置く。Bash ルールは `*` を `.*` にした全体一致で見る。
DENY_JSON="$(jq -c '.permissions.deny' "${SETTINGS}")"
bash_denied() {
  jq -e --arg c "$1" '
    map(
      select(startswith("Bash(") and endswith(")"))
      | .[5:-1]
      | "^" + (gsub("(?<c>[.^$+?{}()|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*")) + "$"
    )
    | any(. as $re | $c | test($re))
  ' <<<"${DENY_JSON}" >/dev/null
}
required_rules=(
  "Edit(~/ghq/*/*/*/.git/config)"
  "Edit(~/ghq/*/*/*/.git/hooks/**)"
  "Bash(zernio *--execute*)"
)
missing_rules=()
for r in "${required_rules[@]}"; do
  jq -e --arg r "${r}" 'index($r) != null' <<<"${DENY_JSON}" >/dev/null || missing_rules+=("${r}")
done
write_rules="$(jq -r '.[] | select(startswith("Write("))' <<<"${DENY_JSON}")"
sync_execute=(
  "zernio sync --execute"
  "zernio sync --dir ./post/blog --from 2026-04-01 --execute"
  "zernio -v sync --execute --verbose"
)
not_sync_execute=(
  "zernio post --json f.json"
  "zernio sync --dir x"
  "zernio delete-post --id X"
)
unmatched=()
for c in "${sync_execute[@]}"; do
  bash_denied "${c}" || unmatched+=("${c}")
done
over_matched=()
for c in "${not_sync_execute[@]}"; do
  bash_denied "${c}" && over_matched+=("${c}")
done
if [ "${#missing_rules[@]}" -ne 0 ]; then
  fail "permissions_deny_guards_repo_git_and_sns_sync" "Missing deny rules: ${missing_rules[*]}"
elif [ -n "${write_rules}" ]; then
  fail "permissions_deny_guards_repo_git_and_sns_sync" "Write( rules are ignored by Claude Code: ${write_rules//$'\n'/ }"
elif [ "${#unmatched[@]}" -ne 0 ]; then
  fail "permissions_deny_guards_repo_git_and_sns_sync" "Not denied: ${unmatched[*]}"
elif [ "${#over_matched[@]}" -ne 0 ]; then
  fail "permissions_deny_guards_repo_git_and_sns_sync" "Unexpectedly denied: ${over_matched[*]}"
else
  pass "permissions_deny_guards_repo_git_and_sns_sync"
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
