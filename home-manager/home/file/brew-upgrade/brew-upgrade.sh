#!/bin/sh
# Homebrew の formula / cask を無人で更新する（launchd agent com.playpark.brew-upgrade が毎日呼ぶ）。
#
# sudo を使う cask は無人ではパスワード / Touch ID を通せず、旧版を消した後で失敗して半端に消えたまま残る:
#   - google-japanese-ime (.pkg): launchctl の job が外れ、再ログインまでかな変換が効かなくなった
#   - orbstack: /usr/local/bin/docker の削除で sudo に失敗し、OrbStack.app ごと消えた
# そのため次のどれかに当たる cask は触らず SKIPPED とだけ記録し、`nix run .#update -- --full` に回す。
#   - pkg を持つ
#   - sudo が true / "if_needed" の step を持つ（zap は upgrade では走らないので見ない）
#   - uninstall に delete を持つ（brew は delete を常に sudo で実行する）
# uninstall の launchctl も sudo を試すが、失敗しても brew は続行するので対象にしない。
# 残りの cask は 1 つずつ timeout 付きで回し、止まったものだけ諦めて残りを続ける。

needs_sudo='
  def needs_sudo:
    any(.artifacts[];
      has("pkg")
      or any(del(.zap) | .. | objects; .sudo == true or .sudo == "if_needed")
      or any(.uninstall[]?; has("delete")));
'

rc=0
echo "=== brew-upgrade $(date) ==="
timeout 600 brew update || rc=1
timeout 1800 brew upgrade --formula || rc=1
outdated=$(brew outdated --cask --quiet) || rc=1
if [ -n "$outdated" ]; then
  # shellcheck disable=SC2086 # 1 行 1 cask の一覧を引数に分ける
  info=$(brew info --cask --json=v2 $outdated) || rc=1
  for cask in $(printf '%s\n' "$info" | jq -r "$needs_sudo"'.casks[] | select(needs_sudo) | .full_token'); do
    echo "SKIPPED (needs sudo, run nix run .#update -- --full): $cask"
  done
  for cask in $(printf '%s\n' "$info" | jq -r "$needs_sudo"'.casks[] | select(needs_sudo | not) | .full_token'); do
    timeout 900 brew upgrade --cask "$cask" </dev/null || {
      echo "FAILED: $cask"
      rc=1
    }
  done
fi
exit $rc
