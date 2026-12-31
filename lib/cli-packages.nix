# 開発マシン用 CLI tool 一覧
#
# 使用例:
#   home-manager/home/default.nix:
#     cliPackages = import ../../lib/cli-packages.nix { inherit pkgs; };
{
  pkgs,
}:

with pkgs;
[
  ast-grep # 構文認識の検索・一括書き換え (codemod)。AI agent がコンテキスト外で安全に一括変更するための道具
  bat
  bun
  coreutils
  curl
  difftastic # 構文木ベースの構造 diff。--exit-code で「構造変化あり/フォーマットのみ」を機械判定できる
  eza
  fd
  fzf
  gh
  ghq
  git
  gron # JSON を grep 可能な行形式に展開。構造が未知の JSON を全読みせず `gron | rg` で探索できる
  gws
  jq
  lazygit
  mise
  rip2
  ripgrep
  ripgrep-all
  sd
  starship
  stripe-cli
  tldr
  tokei # コードベースの言語構成・規模を1コマンドで把握。AI agent が全ファイルを読まずに概観を得る
  turso-cli
  vips
  which
  yq-go # YAML/TOML/XML から必要部分だけ抽出 (jq の YAML 版)。設定ファイル全読みを避ける
  zellij
  zoxide

  # host のみ (開発マシン専用)
  # NOTE: Node.js は host では mise ("node = lts") で管理。PATH 衝突を避けるためここには入れない。
  act
  agent-browser
  bats # bats-core。skills repo の tests/run-all-bats.sh 等スクリプト隣接テストの実行に必要
  dotenv-cli
  duckdb # CSV/Parquet/巨大 JSON を SQL で集計・抽出。AI agent がデータファイルを全読みせず必要行だけ取り出す
  fastfetch
  ffmpeg
  google-clasp # Google Apps Script の CLI（コマンド名は clasp）。nixpkgs の `clasp` は別物（ASP ソルバー、clingo に改名済み）
  google-cloud-sql-proxy # Cloud SQL Auth Proxy v2。Claude Code sandbox からは excludedCommands で非 sandbox 実行し、mysql/mysqldump は 127.0.0.1 経由で接続
  herdr
  heroku
  hyperfine # 統計的に妥当なベンチマーク CLI。性能主張を計測で裏付ける (Evidence > assumptions)
  mariadb
  marp-cli
  # netlify-cli # 未使用。依存の unix-dgram が Node 26 でビルドできない (NixOS/nixpkgs#607840)。使うときは merge 後に戻す
  opentofu
  postgresql_17
  procs
  python313Packages.deepl
  rclone
  tbls
  # Claude Code sandbox 内で立てられる使い捨ての Postgres（PGlite over TCP）。詳細は ./pglite-server/default.nix
  (callPackage ./pglite-server { })
]
++ lib.optionals stdenv.hostPlatform.isDarwin [
  # agent-browser 用の headless Chromium（claude-code/hooks/session-start-account-path.sh が AGENT_BROWSER_EXECUTABLE_PATH に入れる）。
  # Claude Code の sandbox（Seatbelt）は mach-register と $TMPDIR 外の Unix socket を塞ぐので、Google Chrome /
  # Chrome for Testing は crashpad・ProcessSingleton で起動できない。headless shell を --single-process で
  # 起動すると sandbox 内で動く（CDP の localhost 待ち受けも可）。nixpkgs 固定版なのでパスが Playwright の版に左右されない
  (writeShellScriptBin "agent-browser-chrome" ''
    exec ${playwright-driver.components.chromium-headless-shell}/chrome-headless-shell-mac-arm64/chrome-headless-shell \
      --single-process --no-zygote "$@"
  '')
]
