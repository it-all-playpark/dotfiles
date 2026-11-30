{ lib, username, ... }:
let
  # yuji_naramoto の MacBook では App Store のアプリを使わないので入れない
  installMasApps = username != "yuji_naramoto";
  # yuji_naramoto の MacBook ではこれらの cask を入れない (brew bundle でインストールに失敗するため)
  excludedCasks = lib.optionals (username == "yuji_naramoto") [
    "box-drive"
    "google-chrome"
    "onedrive"
    "zoom"
  ];
in
{
  # Homebrewの統合設定
  homebrew = {
    enable = true; # Homebrewを有効化
    onActivation = {
      # Homebrew有効化時の挙動設定
      # switch では Brewfile との差分 (追加・削除) だけを反映する。
      # brew update / upgrade を毎回走らせると switch が大幅に遅くなるため、
      # 更新は `nix run .#update -- --full` と launchd の brew-upgrade (毎日 04:00) に分離している。
      autoUpdate = false;
      upgrade = false;
      # Brewfileにないものをアンインストール。
      # nix-darwin が `--force-cleanup` を自動で付けるので extraFlags での指定は不要
      cleanup = "uninstall";
    };
    taps = [
      "rjyo/moshi" # moshi-hook 配布用 tap (formula は moshi-hook のみで、完全修飾名により trust 済み)
    ];
    brews = [
      {
        # コーディングエージェント(Claude Code等)のイベントを iOS アプリ Moshi に中継する常駐デーモン
        # brew の tap trust は完全修飾名の formula にしか効かない (非修飾名だと
        # trusted: true が無視され、bundle cleanup が trust store を Brewfile 由来で
        # 全置換するため手動 `brew trust` も activation の度に消される)。
        name = "rjyo/moshi/moshi-hook";
        start_service = true;
        restart_service = "changed";
      }
    ];
    casks = lib.subtractLists excludedCasks (
      [
        # インストールするCaskアプリケーションのリスト
        # Antigravity 2.0 のデスクトップアプリ（旧エディタは別 cask の antigravity-ide）
        "antigravity"
        "box-drive"
        "box-tools"
        "chatgpt"
        "claude"
        "deepl"
        "font-hack-nerd-font"
        "google-chrome"
        "google-drive"
        "google-japanese-ime"
        "ghostty"
        "hhkb"
        "jump-desktop-connect"
        "monitorcontrol"
        "microsoft-teams"
        "obsidian"
        "onedrive"
        "orbstack"
        "postman"
        "raycast"
        "sequel-ace"
        "setapp"
        "slack"
        "zoom"
        "1password"
        "1password-cli"
      ]
      # 個人機（naramotoyuuji の MacBook と、同じユーザー名の Mac Studio）にだけ入れる
      ++ lib.optional (username == "naramotoyuuji") "grok-bot"
    );
    masApps = lib.optionalAttrs installMasApps {
      # Mac App Storeからインストールするアプリケーションのリスト
      "1Password for Safari" = 1569813296;
      # 接続側(viewer)。ホスト側の jump-desktop-connect は casks にある
      "Jump Desktop" = 524141863;
      LINE = 539883307;
      Xcode = 497799835;
    };
  };
}
