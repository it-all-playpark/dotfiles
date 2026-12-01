{ pkgs, username, ... }:
{
  # ログインシェルを fish にする。users.users.<name>.shell だけでは変わらない: nix-darwin がシェルを書き換えるのは
  # users.knownUsers のユーザーだけで（modules/users の UserShell は createdUsers にしか走らない）、admin user は
  # knownUsers に入れない（入れると作成・削除まで nix-darwin の管理になる）。activation は root で走るので dscl で直接書く。
  # 書き換えに失敗しても（AD / MDM 管理のアカウント等）activation は止めず、警告だけ出す。
  # nix-darwin は決まった名前の activation script しか実行しないので postActivation に入れる。

  # /etc/shells に入れる（programs.fish.enable も users.users.<name>.shell も入れない）。無いと chsh が
  # non-standard shell で拒否し、/etc/shells を見るプログラムが fish をログインシェルと認めない
  environment.shells = [ pkgs.fish ];

  system.activationScripts.postActivation.text = ''
    # login-shell: begin
    LOGIN_SHELL_USER=${username}
    LOGIN_SHELL_PATH=/run/current-system/sw${pkgs.fish.shellPath}
    current_shell="$(/usr/bin/dscl . -read "/Users/$LOGIN_SHELL_USER" UserShell 2>/dev/null | /usr/bin/awk '{print $2}')"
    if [ "$current_shell" != "$LOGIN_SHELL_PATH" ]; then
      echo "login-shell: $LOGIN_SHELL_USER: ''${current_shell:-unset} -> $LOGIN_SHELL_PATH"
      /usr/bin/dscl . -create "/Users/$LOGIN_SHELL_USER" UserShell "$LOGIN_SHELL_PATH" ||
        echo "login-shell: warning: failed to set UserShell for $LOGIN_SHELL_USER" >&2
    fi
    # login-shell: end
  '';
}
