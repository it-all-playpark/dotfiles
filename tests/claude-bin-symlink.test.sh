#!/usr/bin/env bash
# tests/claude-bin-symlink.test.sh
# activation.setupClaudeCode の symlink 処理のうち、home-manager/lib/claude-code-symlinks.sh の
# `# bin-symlink: begin` / `: end` と、home-manager/home/default.nix の
# `# private-config-symlink: begin` / `: end` で囲まれたブロックを抽出し、~/.claude/bin と、
# private repo（dotfiles-private）から張る ~/.claude/account-map.json・~/.config/skills/config.json・~/.config/agent-vault-gh/<account>/ の
# symlink 管理ロジックを単体で検証する。
#
# 検証項目:
#   1. marker_blocks_found               - 両マーカーブロックが見つかる
#   2. links_account_exec_and_tool_links  - account-exec と repo 内 symlink (gh, gcloud) が
#                                           ~/.claude/bin に symlink される（gh は
#                                           dotfiles 側 bin/gh を指す 2 段構成）
#   3. skips_test_sh                      - *.test.sh / *.bats は symlink されない
#   4. removes_dangling_dotfiles_symlink  - dotfiles/claude-code/bin を指す dangling
#                                           symlink は削除される
#   5. keeps_dangling_foreign_symlink     - dotfiles 以外を指す dangling symlink は残る
#   6. keeps_real_file                    - dotfiles に無い名前の実ファイルは残る
#   7. links_private_config               - private repo の account-map.json・skill-config.json と
#                                           agent-vault-gh/<account>/hosts.yml が symlink される
#   7b. links_ssh_config_with_backup      - private repo の ssh/config が ~/.ssh/config に symlink され、
#                                           既存の実ファイルは config.bak.<日時> に退避される
#   8. skips_private_config_when_absent   - private repo が無ければ何も張らない（エラーなし）
#   9. box_excludes_bins                  - box 構成（home-manager/grokbot-linux/default.nix）の除外指定では
#                                           docker / dotfiles-apply / dotfiles-sync が張られず、他の bin は張られる
#  10. default_links_all_bins             - 除外を指定しない処理（既存構成）では上の 3 本も張られる

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-bin-symlink-test.XXXXXX")"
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

# ---------------------------------------------------------------------------
# ブロック抽出
# ---------------------------------------------------------------------------
DEFAULT_NIX="$REPO_ROOT/home-manager/home/default.nix"
SYMLINKS_SH="$REPO_ROOT/home-manager/lib/claude-code-symlinks.sh"
BIN_BLOCK="$(sed -n '/# bin-symlink: begin/,/# bin-symlink: end/p' "$SYMLINKS_SH")"
MAP_BLOCK="$(sed -n '/# private-config-symlink: begin/,/# private-config-symlink: end/p' "$DEFAULT_NIX")"

if [ -z "$BIN_BLOCK" ] || [ -z "$MAP_BLOCK" ]; then
  fail "marker_blocks_found" "$SYMLINKS_SH の # bin-symlink か $DEFAULT_NIX の # private-config-symlink の begin/end が揃っていない"
  echo ""
  echo "Results: ${PASS} passed, ${FAIL} failed"
  echo "Failed tests:"
  for err in "${ERRORS[@]}"; do
    echo "  - ${err}"
  done
  exit 1
else
  pass "marker_blocks_found"
fi

{
  echo "$MAP_BLOCK"
  echo "$BIN_BLOCK"
} >"$TMPROOT/block.sh"

run_block() {
  local dotfiles_claude="$1"
  local claude_dir="$2"
  local root
  root="$(dirname "$(dirname "$dotfiles_claude")")"
  # 3 つ目の引数があるときだけ bin の除外（CLAUDE_BIN_EXCLUDE）を渡す。無ければ既存構成と同じく未設定で走らせる
  local exclude_env=()
  if [ "$#" -ge 3 ]; then
    exclude_env=("CLAUDE_BIN_EXCLUDE=$3")
  fi
  # $1 は bash -c の中で展開させる（外側で展開しない）ので single quote のままにする
  # shellcheck disable=SC2016
  env -u CLAUDE_BIN_EXCLUDE ${exclude_env[@]+"${exclude_env[@]}"} \
    DOTFILES_CLAUDE="$dotfiles_claude" CLAUDE_DIR="$claude_dir" \
    DOTFILES_PRIVATE="$root/dotfiles-private" VAULT_GH_DIR="$root/home/.config/agent-vault-gh" \
    SKILLS_CONFIG_DIR="$root/home/.config/skills" SSH_DIR="$root/home/.ssh" \
    bash -c 'set -eu; source "$1"' _ "$TMPROOT/block.sh"
}

# ---------------------------------------------------------------------------
# シナリオ 2 & 3 & 7: links_account_exec_and_tool_links / skips_test_sh / links_private_config
# ---------------------------------------------------------------------------
DOTFILES_CLAUDE="$TMPROOT/s1/dotfiles/claude-code"
DOTFILES_PRIVATE="$TMPROOT/s1/dotfiles-private"
CLAUDE_DIR="$TMPROOT/s1/home/.claude"
VAULT_GH_DIR="$TMPROOT/s1/home/.config/agent-vault-gh"
mkdir -p "$DOTFILES_CLAUDE/bin" "$CLAUDE_DIR" "$DOTFILES_PRIVATE/agent-vault-gh/client"
printf '#!/bin/sh\necho account-exec\n' >"$DOTFILES_CLAUDE/bin/account-exec"
chmod +x "$DOTFILES_CLAUDE/bin/account-exec"
ln -s account-exec "$DOTFILES_CLAUDE/bin/gh"
ln -s account-exec "$DOTFILES_CLAUDE/bin/gcloud"
echo "# test" >"$DOTFILES_CLAUDE/bin/account-exec.test.sh"
echo "# test" >"$DOTFILES_CLAUDE/bin/account-exec.bats"
echo '{"orgs":{}}' >"$DOTFILES_PRIVATE/account-map.json"
echo '{"dev-flow":{"repos":{}}}' >"$DOTFILES_PRIVATE/skill-config.json"
# 以前の置き場所（~/.claude/skill-config.json）に張った symlink は外れる
ln -s "$DOTFILES_PRIVATE/skill-config.json" "$CLAUDE_DIR/skill-config.json"
echo 'github.com: {}' >"$DOTFILES_PRIVATE/agent-vault-gh/client/hosts.yml"
mkdir -p "$DOTFILES_PRIVATE/ssh" "$TMPROOT/s1/home/.ssh"
echo 'Host private' >"$DOTFILES_PRIVATE/ssh/config"
echo 'Host original' >"$TMPROOT/s1/home/.ssh/config"
run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" >"$TMPROOT/s1.out" 2>&1 || true

if [ -L "$CLAUDE_DIR/bin/account-exec" ] && [ "$(readlink "$CLAUDE_DIR/bin/account-exec")" = "$DOTFILES_CLAUDE/bin/account-exec" ] &&
  [ -L "$CLAUDE_DIR/bin/gh" ] && [ "$(readlink "$CLAUDE_DIR/bin/gh")" = "$DOTFILES_CLAUDE/bin/gh" ] &&
  [ -L "$CLAUDE_DIR/bin/gcloud" ] && [ "$(readlink "$CLAUDE_DIR/bin/gcloud")" = "$DOTFILES_CLAUDE/bin/gcloud" ] &&
  [ -x "$CLAUDE_DIR/bin/gh" ] && [ "$("$CLAUDE_DIR/bin/gh")" = "account-exec" ]; then
  pass "links_account_exec_and_tool_links"
else
  fail "links_account_exec_and_tool_links" "bin/* の symlink が期待通りでない (out=$(cat "$TMPROOT/s1.out"); ls=$(ls -l "$CLAUDE_DIR/bin" 2>&1))"
fi

if [ ! -e "$CLAUDE_DIR/bin/account-exec.test.sh" ] && [ ! -L "$CLAUDE_DIR/bin/account-exec.test.sh" ] &&
  [ ! -e "$CLAUDE_DIR/bin/account-exec.bats" ] && [ ! -L "$CLAUDE_DIR/bin/account-exec.bats" ]; then
  pass "skips_test_sh"
else
  fail "skips_test_sh" "account-exec.test.sh / account-exec.bats が symlink されてしまっている"
fi

if [ -L "$CLAUDE_DIR/account-map.json" ] && [ "$(readlink "$CLAUDE_DIR/account-map.json")" = "$DOTFILES_PRIVATE/account-map.json" ] &&
  [ -L "$TMPROOT/s1/home/.config/skills/config.json" ] &&
  [ "$(readlink "$TMPROOT/s1/home/.config/skills/config.json")" = "$DOTFILES_PRIVATE/skill-config.json" ] &&
  [ ! -e "$CLAUDE_DIR/skill-config.json" ] && [ ! -L "$CLAUDE_DIR/skill-config.json" ] &&
  [ -L "$VAULT_GH_DIR/client/hosts.yml" ] &&
  [ "$(readlink "$VAULT_GH_DIR/client/hosts.yml")" = "$DOTFILES_PRIVATE/agent-vault-gh/client/hosts.yml" ]; then
  pass "links_private_config"
else
  fail "links_private_config" "private repo からの symlink が期待通りでない (out=$(cat "$TMPROOT/s1.out"); ls=$(ls -lR "$TMPROOT/s1/home" 2>&1))"
fi

SSH_T="$TMPROOT/s1/home/.ssh"
ssh_backups=("$SSH_T"/config.bak.*)
if [ -L "$SSH_T/config" ] && [ "$(readlink "$SSH_T/config")" = "$DOTFILES_PRIVATE/ssh/config" ] &&
  [ "${#ssh_backups[@]}" -eq 1 ] && [ -f "${ssh_backups[0]}" ] && [ "$(cat "${ssh_backups[0]}")" = "Host original" ] &&
  [ -n "$(find "$SSH_T" -maxdepth 0 -perm 700)" ]; then
  pass "links_ssh_config_with_backup"
else
  fail "links_ssh_config_with_backup" ".ssh/config の symlink か既存ファイルの退避が期待通りでない (out=$(cat "$TMPROOT/s1.out"); ls=$(ls -la "$SSH_T" 2>&1))"
fi

# ---------------------------------------------------------------------------
# シナリオ 4: removes_dangling_dotfiles_symlink
# ---------------------------------------------------------------------------
DOTFILES_CLAUDE="$TMPROOT/s2/dotfiles/claude-code"
CLAUDE_DIR="$TMPROOT/s2/home/.claude"
mkdir -p "$DOTFILES_CLAUDE/bin" "$CLAUDE_DIR/bin"
ln -sfn "$DOTFILES_CLAUDE/bin/gone" "$CLAUDE_DIR/bin/gone"
run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" >"$TMPROOT/s2.out" 2>&1 || true

if [ ! -e "$CLAUDE_DIR/bin/gone" ] && [ ! -L "$CLAUDE_DIR/bin/gone" ]; then
  pass "removes_dangling_dotfiles_symlink"
else
  fail "removes_dangling_dotfiles_symlink" "gone の dangling symlink が削除されていない"
fi

# ---------------------------------------------------------------------------
# シナリオ 5: keeps_dangling_foreign_symlink
# ---------------------------------------------------------------------------
DOTFILES_CLAUDE="$TMPROOT/s3/dotfiles/claude-code"
CLAUDE_DIR="$TMPROOT/s3/home/.claude"
mkdir -p "$DOTFILES_CLAUDE/bin" "$CLAUDE_DIR/bin" "$TMPROOT/s3/elsewhere"
ln -sfn "$TMPROOT/s3/elsewhere/other" "$CLAUDE_DIR/bin/other"
run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" >"$TMPROOT/s3.out" 2>&1 || true

if [ -L "$CLAUDE_DIR/bin/other" ] && [ ! -e "$CLAUDE_DIR/bin/other" ] &&
  [ "$(readlink "$CLAUDE_DIR/bin/other")" = "$TMPROOT/s3/elsewhere/other" ]; then
  pass "keeps_dangling_foreign_symlink"
else
  fail "keeps_dangling_foreign_symlink" "他所を指す dangling symlink が誤って削除された、または状態が期待通りでない"
fi

# ---------------------------------------------------------------------------
# シナリオ 6 & 8: keeps_real_file / skips_private_config_when_absent
# ---------------------------------------------------------------------------
DOTFILES_CLAUDE="$TMPROOT/s4/dotfiles/claude-code"
CLAUDE_DIR="$TMPROOT/s4/home/.claude"
mkdir -p "$DOTFILES_CLAUDE/bin" "$CLAUDE_DIR/bin"
echo "#!/bin/sh" >"$CLAUDE_DIR/bin/local-tool"
if run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" >"$TMPROOT/s4.out" 2>&1; then
  s4_rc=0
else
  s4_rc=$?
fi

if [ -f "$CLAUDE_DIR/bin/local-tool" ] && [ ! -L "$CLAUDE_DIR/bin/local-tool" ]; then
  pass "keeps_real_file"
else
  fail "keeps_real_file" "実ファイル local-tool が変更・削除されてしまった"
fi

if [ "$s4_rc" -eq 0 ] && [ ! -e "$CLAUDE_DIR/account-map.json" ] && [ ! -L "$CLAUDE_DIR/account-map.json" ] &&
  [ ! -e "$TMPROOT/s4/home/.config/skills" ] &&
  [ ! -e "$TMPROOT/s4/home/.config/agent-vault-gh" ] && [ ! -e "$TMPROOT/s4/home/.ssh" ]; then
  pass "skips_private_config_when_absent"
else
  fail "skips_private_config_when_absent" "private repo 不在時にエラー終了 (rc=$s4_rc) または symlink が作られた (out=$(cat "$TMPROOT/s4.out"))"
fi

# ---------------------------------------------------------------------------
# シナリオ 9 & 10: box_excludes_bins / default_links_all_bins
# ---------------------------------------------------------------------------
# 除外する名前は box 構成が activation に渡す値をそのまま使う
BOX_EXCLUDE="$(sed -n 's/^ *CLAUDE_BIN_EXCLUDE="\([^"]*\)"$/\1/p' "$REPO_ROOT/home-manager/grokbot-linux/default.nix")"

make_bin_fixture() {
  local bin_dir="$1"
  local name
  mkdir -p "$bin_dir"
  for name in account-exec wt-add docker dotfiles-apply dotfiles-sync; do
    printf '#!/bin/sh\n' >"$bin_dir/$name"
  done
}

# 引数: <~/.claude/bin> <dotfiles の bin> <名前...>。全部が dotfiles の bin への symlink なら 0
all_linked() {
  local claude_bin="$1" dotfiles_bin="$2" name
  shift 2
  for name in "$@"; do
    if [ ! -L "$claude_bin/$name" ] || [ "$(readlink "$claude_bin/$name")" != "$dotfiles_bin/$name" ]; then
      return 1
    fi
  done
}

DOTFILES_CLAUDE="$TMPROOT/s5/dotfiles/claude-code"
CLAUDE_DIR="$TMPROOT/s5/home/.claude"
make_bin_fixture "$DOTFILES_CLAUDE/bin"
mkdir -p "$CLAUDE_DIR"
run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" "$BOX_EXCLUDE" >"$TMPROOT/s5.out" 2>&1 || true

if all_linked "$CLAUDE_DIR/bin" "$DOTFILES_CLAUDE/bin" account-exec wt-add &&
  [ ! -e "$CLAUDE_DIR/bin/docker" ] && [ ! -L "$CLAUDE_DIR/bin/docker" ] &&
  [ ! -e "$CLAUDE_DIR/bin/dotfiles-apply" ] && [ ! -L "$CLAUDE_DIR/bin/dotfiles-apply" ] &&
  [ ! -e "$CLAUDE_DIR/bin/dotfiles-sync" ] && [ ! -L "$CLAUDE_DIR/bin/dotfiles-sync" ]; then
  pass "box_excludes_bins"
else
  fail "box_excludes_bins" "box 構成の除外 (CLAUDE_BIN_EXCLUDE='$BOX_EXCLUDE') で bin の symlink が期待通りでない (out=$(cat "$TMPROOT/s5.out"); ls=$(ls -l "$CLAUDE_DIR/bin" 2>&1))"
fi

DOTFILES_CLAUDE="$TMPROOT/s6/dotfiles/claude-code"
CLAUDE_DIR="$TMPROOT/s6/home/.claude"
make_bin_fixture "$DOTFILES_CLAUDE/bin"
mkdir -p "$CLAUDE_DIR"
run_block "$DOTFILES_CLAUDE" "$CLAUDE_DIR" >"$TMPROOT/s6.out" 2>&1 || true

if all_linked "$CLAUDE_DIR/bin" "$DOTFILES_CLAUDE/bin" account-exec wt-add docker dotfiles-apply dotfiles-sync; then
  pass "default_links_all_bins"
else
  fail "default_links_all_bins" "除外を指定しない処理で bin が全部張られていない (out=$(cat "$TMPROOT/s6.out"); ls=$(ls -l "$CLAUDE_DIR/bin" 2>&1))"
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

echo "PASS: claude-bin-symlink"
