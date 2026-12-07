#!/usr/bin/env bash
# 新しい Mac を 1 コマンドで dotfiles の環境にする。何度流してもよい（済んだ手順は飛ばす）。
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/it-all-playpark/dotfiles/main/bootstrap.sh)"
#
# （curl | bash だと stdin がパイプになり、gh auth login などの対話が動かないので bash -c で渡す）
#
# 順序: Xcode CLT → Homebrew → Nix → gh ログイン → dotfiles / dotfiles-private / claude-plugins の clone
#   → 非公開の repo 一覧の clone → 非公開のファイルの復元 → ./setup.sh <user> → mise install
#   → Keychain（1Password から）→ gh / gcloud の追加アカウントのログイン → agent-vault → Claude Code plugin
#
# 固有の値（org・repo・アカウント・1Password の参照）は dotfiles-private の bootstrap/ と account-map.json にだけ置く:
#   bootstrap/repos.txt     1 行 1 つ owner/repo。~/ghq/github.com/<owner>/<repo> に clone する
#   bootstrap/home/         $HOME からの相対パスで置いたファイル。無いものだけ $HOME に複製する
#   bootstrap/keychain.tsv  <service>\t<account>\t<op:// 参照>。無い項目を op read で入れる（読めなければ入力を求める）
set -uo pipefail

GHQ_ROOT="${GHQ_ROOT:-$HOME/ghq/github.com}"
DOTFILES="$GHQ_ROOT/it-all-playpark/dotfiles"
PRIVATE="$GHQ_ROOT/it-all-playpark/dotfiles-private"
NIX=(nix --extra-experimental-features "nix-command flakes")
GH="${GH:-gh}"
WARNINGS=()

log() { printf '\n==> %s\n' "$*"; }
warn() {
  echo "WARNING: $*" >&2
  WARNINGS+=("$*")
}
die() {
  echo "ERROR: $*" >&2
  exit 1
}
pause() { read -r -p "$* [Enter で続ける] " _ </dev/tty; }

# expand_home <path>: 先頭の ~ を $HOME にする
expand_home() { printf '%s\n' "${1/#\~/$HOME}"; }

# config_dirs <account-map.json> <field>: default と orgs の <field> を重複なしで（~ 展開済み）出す
config_dirs() {
  jq -r --arg f "$2" '[.default[$f], (.orgs[]?[$f])] | map(select(. != null)) | unique[]' "$1" |
    while IFS= read -r d; do expand_home "$d"; done
}

# gh_dir_for_owner <account-map.json> <owner>: owner の repo に使う gh の config dir（無ければ ~/.config/gh）
gh_dir_for_owner() {
  expand_home "$(jq -r --arg o "$2" '.orgs[$o].gh_config_dir // "~/.config/gh"' "$1")"
}

# clone_repo <owner/repo> <gh config dir>: その gh のアカウントで https clone する（既にあれば飛ばす）
clone_repo() {
  local dest="$GHQ_ROOT/$1"
  [ -d "$dest/.git" ] && return 0
  mkdir -p "$(dirname "$dest")"
  git -c credential.helper= -c "credential.helper=!GH_CONFIG_DIR='$2' '$GH' auth git-credential" \
    clone "https://github.com/$1.git" "$dest"
}

# clone_listed <repos.txt> <account-map.json>: 一覧の repo を owner ごとのアカウントで clone する
clone_listed() {
  local repo
  while IFS= read -r repo; do
    repo="${repo%%#*}"
    repo="${repo//[[:space:]]/}"
    [ -n "$repo" ] || continue
    clone_repo "$repo" "$(gh_dir_for_owner "$2" "${repo%%/*}")" || warn "$repo を clone できなかった"
  done <"$1"
}

# restore_files <src dir> <dest dir>: src のファイルを dest の同じ相対パスへ複製する。既にあるものは触らない
restore_files() {
  local src="$1" dest="$2" f rel files
  [ -d "$src" ] || return 0
  files="$(find "$src" -type f ! -name '.DS_Store')"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rel="${f#"$src"/}"
    [ -e "$dest/$rel" ] && continue
    mkdir -p "$(dirname "$dest/$rel")"
    cp -p "$f" "$dest/$rel"
    echo "restored: $dest/$rel"
  done <<<"$files"
}

# for_each_dir <account-map.json> <field> <command>: config_dirs の各 dir で <command> <dir> を実行する
for_each_dir() {
  local dirs d
  dirs="$(config_dirs "$1" "$2")"
  while IFS= read -r d; do
    [ -n "$d" ] && "$3" "$d"
  done <<<"$dirs"
}

# install_keychain <keychain.tsv>: Keychain に無い項目を 1Password から入れる。op で読めなければ対話で入力させる
install_keychain() {
  local service account ref value
  while IFS=$'\t' read -r service account ref; do
    case "$service" in '' | \#*) continue ;; esac
    if security find-generic-password -s "$service" -a "$account" >/dev/null 2>&1; then
      continue
    fi
    if value="$(op read "$ref" 2>/dev/null)" && [ -n "$value" ]; then
      security add-generic-password -s "$service" -a "$account" -w "$value" || warn "Keychain $service/$account を入れられなかった"
    else
      echo "1Password の $ref を読めない。Keychain $service/$account の値を入力する:"
      security add-generic-password -s "$service" -a "$account" -w </dev/tty || warn "Keychain $service/$account を入れられなかった"
    fi
  done <"$1"
}

# prepare_etc <file>...: nix-darwin は自分が置いていない /etc のファイルがあると初回 switch を止めるので、
# 実ファイルのものを <file>.before-nix-darwin に退避する（nix-darwin のリンク・退避済みのものは触らない）
prepare_etc() {
  local f
  for f in "$@"; do
    if [ -e "$f" ] && [ ! -L "$f" ] && [ ! -e "$f.before-nix-darwin" ]; then
      sudo mv "$f" "$f.before-nix-darwin" || warn "$f を退避できなかった"
    fi
  done
}

install_clt() {
  [ -x /Library/Developer/CommandLineTools/usr/bin/git ] && return 0
  log "Xcode Command Line Tools"
  xcode-select --install || true
  echo "ダイアログでインストールを進める。終わるまで待つ..."
  until [ -x /Library/Developer/CommandLineTools/usr/bin/git ]; do sleep 10; done
}

install_homebrew() {
  if [ ! -x /opt/homebrew/bin/brew ]; then
    log "Homebrew"
    sudo -v || die "sudo が要る"
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" ||
      die "Homebrew を入れられなかった"
  fi
  eval "$(/opt/homebrew/bin/brew shellenv)"
}

install_nix() {
  if ! command -v nix >/dev/null 2>&1; then
    if [ ! -e /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]; then
      log "Nix"
      local installer
      installer="$(mktemp)"
      curl -fsSL https://nixos.org/nix/install -o "$installer" || die "Nix のインストーラを取れなかった"
      sh "$installer" --daemon --yes || die "Nix を入れられなかった"
    fi
    # shellcheck disable=SC1091
    . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
  fi
}

# switch 前は gh（と古い macOS では jq）が無いので nixpkgs から取る
ensure_tools() {
  local out
  if ! command -v jq >/dev/null 2>&1; then
    out="$("${NIX[@]}" build nixpkgs#jq.bin --no-link --print-out-paths)" || die "jq を用意できなかった"
    export PATH="$out/bin:$PATH"
  fi
  command -v "$GH" >/dev/null 2>&1 && return 0
  out="$("${NIX[@]}" build nixpkgs#gh --no-link --print-out-paths)" || die "gh を用意できなかった"
  GH="$out/bin/gh"
}

gh_login() {
  local dir="$1"
  GH_CONFIG_DIR="$dir" "$GH" auth status >/dev/null 2>&1 && return 0
  log "gh login ($dir)"
  mkdir -p "$dir"
  GH_CONFIG_DIR="$dir" "$GH" auth login --web --git-protocol https --hostname github.com </dev/tty ||
    warn "gh login ($dir) に失敗"
}

gcloud_login() {
  local dir="$1"
  command -v gcloud >/dev/null 2>&1 || {
    warn "gcloud が無いので $dir のログインを飛ばした"
    return 0
  }
  if [ -z "$(CLOUDSDK_CONFIG="$dir" gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null)" ]; then
    log "gcloud login ($dir)"
    CLOUDSDK_CONFIG="$dir" gcloud auth login </dev/tty || warn "gcloud auth login ($dir) に失敗"
  fi
  if [ ! -f "$dir/application_default_credentials.json" ]; then
    CLOUDSDK_CONFIG="$dir" gcloud auth application-default login </dev/tty || warn "gcloud ADC ($dir) に失敗"
  fi
}

check_username() {
  local ok
  ok="$("${NIX[@]}" eval --raw "$DOTFILES#darwinConfigurations" --apply "c: if c ? \"MyMBP-$USER\" then \"yes\" else \"no\"")" ||
    die "flake を評価できなかった"
  [ "$ok" = yes ] || die "ユーザー名 $USER の構成が flake.nix の usernames に無い。usernames に足して push してから流し直す"
}

setup_agent_vault() {
  command -v agent-vault >/dev/null 2>&1 || {
    warn "agent-vault が無いので初回セットアップを飛ばした"
    return 0
  }
  [ -s "$HOME/.agent-vault/proxy-token" ] && return 0
  log "agent-vault"
  launchctl kickstart -k "gui/$(id -u)/com.playpark.agent-vault" || warn "agent-vault を起動できなかった"
  sleep 5
  echo "owner アカウントを作る（マスターパスワードとは別の値にして 1Password に保存する）"
  agent-vault auth register </dev/tty || {
    warn "agent-vault auth register に失敗"
    return 0
  }
  agent-vault owner config set --invite-only || warn "agent-vault の invite-only 化に失敗"
  agent-vault-sync-gh || warn "agent-vault-sync-gh に失敗"
  agent-vault vault service set -f "$PRIVATE/agent-vault/services.yaml" || warn "agent-vault の services 適用に失敗"
  (umask 077 && agent-vault agent create claude-code --vault default:proxy --token-only >"$HOME/.agent-vault/proxy-token") ||
    warn "agent-vault の proxy token を作れなかった"
}

main() {
  [ "$(uname)" = Darwin ] || die "macOS 専用"
  [ "$(uname -m)" = arm64 ] || die "Apple Silicon 専用（flake は aarch64-darwin だけ）"

  install_clt
  install_homebrew
  install_nix
  ensure_tools

  gh_login "$HOME/.config/gh"
  log "clone"
  clone_repo it-all-playpark/dotfiles "$HOME/.config/gh" || die "dotfiles を clone できなかった"
  clone_repo it-all-playpark/dotfiles-private "$HOME/.config/gh" || die "dotfiles-private を clone できなかった"
  clone_repo it-all-playpark/claude-plugins "$HOME/.config/gh" || warn "claude-plugins を clone できなかった"

  local map="$PRIVATE/account-map.json"
  for_each_dir "$map" gh_config_dir gh_login
  [ -f "$PRIVATE/bootstrap/repos.txt" ] && clone_listed "$PRIVATE/bootstrap/repos.txt" "$map"

  log "非公開のファイルを復元"
  restore_files "$PRIVATE/bootstrap/home" "$HOME"

  check_username
  # Nix のインストーラが書く /etc/bashrc と /etc/nix/nix.conf（/etc/zshrc は nix-darwin が扱わないので残す）
  prepare_etc /etc/bashrc /etc/nix/nix.conf
  log "setup.sh $USER（sudo は Touch ID / パスワード）"
  (cd "$DOTFILES" && ./setup.sh "$USER") || warn "setup.sh が失敗した（流し直せば続きから進む）"

  export PATH="$HOME/.claude/bin:/etc/profiles/per-user/$USER/bin:$HOME/.nix-profile/bin:/run/current-system/sw/bin:$PATH"
  if command -v mise >/dev/null 2>&1; then
    log "mise install"
    (cd "$HOME" && mise install) || warn "mise install に失敗"
  fi

  if [ -f "$PRIVATE/bootstrap/keychain.tsv" ]; then
    log "Keychain（1Password から）"
    if command -v op >/dev/null 2>&1 && ! op whoami >/dev/null 2>&1; then
      pause "1Password アプリにサインインし、設定 > 開発者 > 「1Password CLI と連携」を有効にする"
    fi
    install_keychain "$PRIVATE/bootstrap/keychain.tsv"
    launchctl kickstart -k "gui/$(id -u)/com.playpark.jev-broker" 2>/dev/null || true
  fi

  for_each_dir "$map" gcloud_config_dir gcloud_login

  setup_agent_vault

  log "Claude Code plugin"
  "$DOTFILES/scripts/install-claude-plugins.sh" || warn "plugin の install に失敗したものがある"

  log "残りの手作業"
  cat <<'EOF'
- codex login / tailscale up
- OrbStack・1Password・Raycast・Slack などを一度起動してログインする（Raycast の設定は Import）
- システム設定 > プライバシーとセキュリティ で必要なアプリに権限を出す
- 新しいターミナルを開き、which claude が ~/.claude/bin/claude を指すことを確かめる
EOF
  if [ "${#WARNINGS[@]}" -gt 0 ]; then
    echo ""
    echo "警告（直してから流し直せば、済んだ手順は飛ばして続きから進む）:"
    printf '  - %s\n' "${WARNINGS[@]}"
    exit 1
  fi
}

if [ "${BOOTSTRAP_LIB:-}" != 1 ]; then
  main "$@"
fi
