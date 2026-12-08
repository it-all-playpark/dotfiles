#!/usr/bin/env bash
# bootstrap.sh の、dotfiles-private のデータから動きを決める関数の検証（BOOTSTRAP_LIB=1 で source し、main は走らせない）。
# git / security / op は引数を記録する stub。
# Run from the repo root: bash tests/bootstrap.test.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/bootstrap-test.XXXXXX")"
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

export HOME="$TMPROOT/home"
export GHQ_ROOT="$TMPROOT/ghq"
mkdir -p "$HOME" "$GHQ_ROOT" "$TMPROOT/bin"
export STUB_LOG="$TMPROOT/stub.log"

for cmd in git security op; do
  cat >"$TMPROOT/bin/$cmd" <<'EOF'
#!/usr/bin/env bash
name="$(basename "$0")"
printf '%s' "$name" >>"$STUB_LOG"
printf ' [%s]' "$@" >>"$STUB_LOG"
echo >>"$STUB_LOG"
case "$name $1" in
  "security find-generic-password") [ "$5" = present ] || grep -qxF "$3/$5" "$STUB_LOG.added" 2>/dev/null ;;
  "security add-generic-password") echo "$3/$5" >>"$STUB_LOG.added" ;;
  "op read") [ "$2" = "op://v/missing/f" ] && exit 1; echo "secret-of-$2" ;;
  "git -c") exit 0 ;;
esac
EOF
  chmod +x "$TMPROOT/bin/$cmd"
done
export PATH="$TMPROOT/bin:$PATH"

cat >"$TMPROOT/account-map.json" <<'EOF'
{
  "default": {"gh_vault_config_dir": "~/.config/vault-main"},
  "orgs": {
    "acme-corp": {"gh_config_dir": "~/.config/gh-client", "gcloud_config_dir": "~/.config/gcloud-client"},
    "mine": {"gh_config_dir": "~/.config/gh", "gcloud_config_dir": "~/.config/gcloud"},
    "other": {"gh_config_dir": "~/.config/gh", "gcloud_config_dir": "~/.config/gcloud"}
  }
}
EOF

# shellcheck source=bootstrap.sh
BOOTSTRAP_LIB=1 source "$REPO_ROOT/bootstrap.sh"
set +u

echo "=== bootstrap tests ==="

echo "- config_dirs_unique_and_expanded"
actual="$(config_dirs "$TMPROOT/account-map.json" gh_config_dir)"
expected="$HOME/.config/gh
$HOME/.config/gh-client"
if [ "$actual" = "$expected" ]; then
  pass "config_dirs_unique_and_expanded"
else
  fail "config_dirs_unique_and_expanded" "got: $actual"
fi

echo "- restore_home_user_first_keeps_existing"
src="$TMPROOT/src"
mkdir -p "$src/home/.config/git" "$src/home/.config/fish" "$src/home/.config/misc" \
  "$src/home-alice/.config/git" "$src/home-bob/.config/misc" "$HOME/.config/fish"
echo common >"$src/home/.config/git/config.local"
echo common >"$src/home/.config/fish/config.fish.local"
echo common >"$src/home/.config/misc/file"
echo alice >"$src/home-alice/.config/git/config.local"
echo bob >"$src/home-bob/.config/misc/file"
echo old >"$HOME/.config/fish/config.fish.local"
restore_home "$src" alice "$HOME" >/dev/null
if [ "$(cat "$HOME/.config/git/config.local")" = alice ] && [ "$(cat "$HOME/.config/misc/file")" = common ] &&
  [ "$(cat "$HOME/.config/fish/config.fish.local")" = old ]; then
  pass "restore_home_user_first_keeps_existing"
else
  fail "restore_home_user_first_keeps_existing" "git=$(cat "$HOME/.config/git/config.local" 2>/dev/null) misc=$(cat "$HOME/.config/misc/file" 2>/dev/null) fish=$(cat "$HOME/.config/fish/config.fish.local")"
fi

echo "- install_keychain_adds_only_missing_from_op"
printf '%s\n' '# service	account	ref' \
  "svc-a	present	op://v/a/f" \
  "svc-b	absent	op://v/b/f" \
  "svc-c	noref	" >"$TMPROOT/keychain.tsv"
: >"$STUB_LOG"
install_keychain "$TMPROOT/keychain.tsv" >/dev/null 2>&1
log="$(cat "$STUB_LOG")"
if grep -qxF 'security [add-generic-password] [-s] [svc-b] [-a] [absent] [-w] [secret-of-op://v/b/f]' <<<"$log" &&
  ! grep -q 'op \[read\] \[op://v/a/f\]' <<<"$log" && ! grep -q 'add-generic-password\] \[-s\] \[svc-a\]' <<<"$log" &&
  [ "$(grep -c '^op' <<<"$log")" = 1 ]; then
  pass "install_keychain_adds_only_missing_from_op"
else
  fail "install_keychain_adds_only_missing_from_op" "calls were: $log"
fi

echo "- install_keychain_for_user_file_first"
kc="$TMPROOT/kc"
mkdir -p "$kc"
printf '%s\n' "svc-x	acct	" "svc-z	acct	op://v/z/f" >"$kc/keychain.tsv"
printf '%s\n' "svc-x	acct	op://v/x/f" >"$kc/keychain-alice.tsv"
printf '%s\n' "svc-w	acct	op://v/w/f" >"$kc/keychain-bob.tsv"
: >"$STUB_LOG"
rm -f "$STUB_LOG.added"
install_keychain_for "$kc" alice >/dev/null 2>&1
log="$(cat "$STUB_LOG")"
if grep -qxF 'security [add-generic-password] [-s] [svc-x] [-a] [acct] [-w] [secret-of-op://v/x/f]' <<<"$log" &&
  [ "$(grep -c 'add-generic-password\] \[-s\] \[svc-x\]' <<<"$log")" = 1 ] &&
  grep -qxF 'security [add-generic-password] [-s] [svc-z] [-a] [acct] [-w] [secret-of-op://v/z/f]' <<<"$log" &&
  ! grep -q 'svc-w' <<<"$log"; then
  pass "install_keychain_for_user_file_first"
else
  fail "install_keychain_for_user_file_first" "calls were: $log"
fi

echo "- prepare_etc_moves_only_plain_files"
mkdir -p "$TMPROOT/etc"
echo installer >"$TMPROOT/etc/bashrc"
ln -s /dev/null "$TMPROOT/etc/linked"
echo installer >"$TMPROOT/etc/done"
echo old >"$TMPROOT/etc/done.before-nix-darwin"
cat >"$TMPROOT/bin/sudo" <<'EOF'
#!/usr/bin/env bash
"$@"
EOF
chmod +x "$TMPROOT/bin/sudo"
prepare_etc "$TMPROOT/etc/bashrc" "$TMPROOT/etc/linked" "$TMPROOT/etc/done" "$TMPROOT/etc/absent"
if [ ! -e "$TMPROOT/etc/bashrc" ] && [ "$(cat "$TMPROOT/etc/bashrc.before-nix-darwin")" = installer ] &&
  [ -L "$TMPROOT/etc/linked" ] && [ ! -e "$TMPROOT/etc/linked.before-nix-darwin" ] &&
  [ "$(cat "$TMPROOT/etc/done.before-nix-darwin")" = old ] && [ -e "$TMPROOT/etc/done" ]; then
  pass "prepare_etc_moves_only_plain_files"
else
  fail "prepare_etc_moves_only_plain_files" "$(ls -la "$TMPROOT/etc")"
fi

echo "- no_bare_var_before_non_ascii"
# macOS の /bin/bash 3.2 は UTF-8 ロケールで $VAR の直後の全角文字の先頭バイトを変数名に含め、
# set -u で "VAR?: unbound variable" になる。bootstrap.sh は /bin/bash で動くので ${VAR} で区切る
hits="$(LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^ -~[:space:]]' "$REPO_ROOT/bootstrap.sh" || true)"
if [ -z "$hits" ]; then
  pass "no_bare_var_before_non_ascii"
else
  fail "no_bare_var_before_non_ascii" "$hits"
fi

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"
if [ "${FAIL}" -gt 0 ]; then
  printf '  - %s\n' "${ERRORS[@]}"
  exit 1
fi
