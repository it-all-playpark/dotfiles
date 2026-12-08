# dotfiles – Nix Managed Dotfiles for macOS

このリポジトリは、macOS向けの開発環境を構築するためのdotfilesを**Nix (Flakes)** を利用した管理方式へ移行したものです。  
nix-darwin（システム設定）とhome-manager（ユーザー設定）をFlake経由で一元管理することで、再現性のある環境構築を実現します。

## 特徴

- **Nix/Flakes管理**  
  `flake.nix`および`flake.lock`でnix-darwinとhome-managerの設定を統合。  
  システム全体とユーザー環境の構成をコードとして管理できます。

- **macOS専用最適化**  
  macOS向けに、Homebrewやシェルの設定など、必要なコンポーネントを含んでいます。  
  ※ Vimのキーバインドは「大西配列」向けに設定されています（必要に応じて変更してください）。

- **再現性のあるセットアップ**  
  Nixの仕組みを利用することで、常に最新かつ安定した環境を提供します。

## 前提条件

- **macOS**  
  本リポジトリはmacOS上での利用を前提としています。

- **Nixのインストール**  
  まだNixがインストールされていない場合、`setup.sh`実行時に自動インストールが試みられます。  
  または、[Nix公式サイト](https://nixos.org/download.html)のガイドを参照してください。

## ディレクトリ構成

```text
dotfiles/
├── README.md
├── flake.nix              # nix-darwin / home-manager 設定を統合した Flake 定義
├── flake.lock             # Flake 依存関係のロックファイル
├── treefmt.nix            # treefmt-nix フォーマッター設定
├── setup.sh               # 環境セットアップ用スクリプト（Nix インストール & 更新）
├── darwin/                # nix-darwin（システム設定）: default.nix / homebrew.nix / nix.nix /
│                          # agent-vault.nix / remote-access.nix
├── home-manager/
│   ├── default.nix        # home-manager 全体の設定
│   ├── home/              # ユーザー固有の dotfiles 設定（nvim, zellij, git など）
│   └── programs/          # 各プログラム（fish, zsh, git, neovim など）の設定
├── common/                # 全ユーザー共通の Nix モジュール（packages.nix など）
├── lib/                   # Flake 内ヘルパー（cli-packages.nix など）
├── claude-code/           # Claude Code 設定（settings.json / hooks / RULES.md）
├── codex/                 # Codex CLI 設定（config / policy / hooks / rules）
├── scripts/               # setup-skills.sh（Agent Skills）、install-git-hooks.sh など
├── tests/                 # tests/run-all.sh が拾うテスト
└── .githooks/             # pre-commit / pre-push
```

## サブシステム

各サブディレクトリは個別の README を持つ。詳細はそちらを参照。

| ディレクトリ | 概要 | ドキュメント |
|------------|------|------------|
| `claude-code/` | Claude Code 用の `settings.json`（permissions / hooks）・guardrail hooks・`RULES.md` | [claude-code/README.md](claude-code/README.md) |
| `codex/` | Codex CLI の base config・policy・hooks・rules を dotfiles で管理し、`~/.codex/` へ展開 | [codex/README.md](codex/README.md) |

hermes-agent (全社横断 ChatOps 基盤) は個人PC設定とは性質が異なるため、
[playpark-llc/hermes](https://github.com/playpark-llc/hermes) として独立リポジトリで管理する。
本リポジトリの `home-manager/home/default.nix` の `activation.setupHermes` が、
その `hermes` リポジトリの checkout から `~/.hermes/` へ symlink を張る。

gateway の launchd agent は dotfiles では定義せず、hermes 標準の
`hermes gateway install` (label `ai.hermes.gateway`) に委ねる。`activation.setupHermes`
が opt-in marker `~/.hermes/.gateway-primary` の有無を見て install / uninstall を
出し分けるため、marker のある primary 機でだけ gateway が起動する。運用コマンドは
`hermes gateway {status,start,stop,restart}`。

marker のチェックは `nix run .#update` の activation 実行時のみで、launchd job 自体は
一度 install されると KeepAlive で起動し続け、marker を消しても uninstall を実行するまで
止まらない (fail-open)。そのため primary を切り替える際は **必ず旧機を先に止め終えてから**
新機で marker を立てること。順序を誤ると新旧 2 台が同時に gateway を起動し、同じ App Token
で multi-connect して二重応答になる (このリポジトリが防ごうとしている状態そのもの)。

**primary 切替手順:**

1. 旧機で `hermes gateway uninstall` を実行するか、`~/.hermes/.gateway-primary` を削除
   してから `nix run .#update` を実行し、gateway が停止したことを確認する
   （`hermes gateway status` で non-running を確認）。
2. 旧機の停止を確認できてから、新機で `touch ~/.hermes/.gateway-primary` を実行し、
   `nix run .#update` を実行する。

## セットアップ手順

1. **新しい Mac の初回セットアップ（bootstrap）**

  macOS のユーザー名は `flake.nix` の `usernames` のどれかにしておく（無い名前だと bootstrap が止まる）。
  初期状態の Mac のターミナル（zsh）で次を実行する。

  ```bash
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/it-all-playpark/dotfiles/main/bootstrap.sh)"
  ```

  `bootstrap.sh` は次を順に行う。途中で止まっても、直して流し直せば済んだ手順を飛ばして続きから進む。

  - Xcode Command Line Tools・Homebrew 本体・Nix を入れる
  - gh でログインし、dotfiles / dotfiles-private を `~/ghq/github.com/` に clone する
  - dotfiles-private の `account-map.json` にある gh アカウントにもログインする
  - dotfiles-private の `bootstrap/home-<ユーザー名>/` と `bootstrap/home/` のファイル（`~/.config/git/config.local` など）を、無いものだけ `$HOME` に置く（同じパスはユーザー別のものを使う）
  - `./setup.sh <ログイン中のユーザー>`（nix-darwin・home-manager の適用）と `mise install`
  - `bootstrap/keychain-<user>.tsv`（その Mac だけの項目）→ `bootstrap/keychain.tsv` の順に、Keychain 項目を 1Password（`op read`）から入れる。読めない項目は入力を求める
  - gcloud のアカウント別ログイン、agent-vault の初回セットアップ、Claude Code plugin の install（`scripts/install-claude-plugins.sh`）

  最後に残りの手作業（アプリのログイン・プライバシー設定の許可など）を表示する。

2. **既存の Mac で設定を当て直す**

  ```bash
  ./setup.sh <username>
  ```

  ローカル設定は `~/.config/git/config.local` と `~/.config/fish/config.fish.local` に置く
  （同じ場所に配られる `*.template` が雛形）。

3. **環境の更新**

dotfilesや設定に変更を加えた場合、以下のコマンドで一括更新が可能です。

```bash
nix run .#update
```

flake.nix内のアップデートスクリプトが、home-managerとnix-darwinの両方の設定を切り替えます。

switch 時の Homebrew は Brewfile との差分（追加・削除）だけを反映し、既存パッケージの更新はしません。
Homebrew のパッケージも更新したいときは `--full` を付けます（App Store アプリは macOS の自動アップデートに任せます）。

```bash
nix run .#update -- --full
```

普段の更新は launchd agent `com.playpark.brew-upgrade` が毎日 04:00 に行います（ログ: `~/Library/Logs/brew-upgrade.log`）。
sudo が必要な `.pkg` 系 cask は無人では更新せずログに `SKIPPED (.pkg, ...)` と残すので、`--full` で拾ってください。

## Grok Bot の box（Linux）

Grok Bot の box（使い捨ての隔離 Linux コンテナ。x86_64、ユーザー `box`、home `/home/box`、作業領域 `/workspace`）には、
フル構成ではなく最小構成 `grokbot-linux`（`home-manager/grokbot-linux/`）を流します。switch 1 回で、`claude-code/` の
指示書（`CLAUDE.md`・`RULES.md`・`README.md`）・`hooks/`・`bin/` の symlink、Linux 版の Claude Code settings
（`claude-code/settings.json` から `home-manager/grokbot-linux/settings.jq` で生成）、パッケージ
（`socat`・`tmux`・`postgresql_17`・`gh`）が揃います。Claude Code 本体はこの構成では入れません。

1. **nix を入れる**（box には入っていないので、最初に 1 回。flakes を有効にする）

   ```bash
   sh <(curl -L https://nixos.org/nix/install) --no-daemon
   . ~/.nix-profile/etc/profile.d/nix.sh
   mkdir -p ~/.config/nix
   echo "experimental-features = nix-command flakes" >> ~/.config/nix/nix.conf
   ```

2. **dotfiles を checkout する**（既定の場所は `/workspace/dotfiles`）

   ```bash
   git clone https://github.com/it-all-playpark/dotfiles.git /workspace/dotfiles
   cd /workspace/dotfiles
   ```

3. **switch する**

   ```bash
   nix run home-manager -- switch --flake github:it-all-playpark/dotfiles#grokbot-linux
   ```

   2 回目以降は `home-manager switch --flake github:it-all-playpark/dotfiles#grokbot-linux` で流せます（この構成が `home-manager` コマンドを入れます）。
   `--flake` には checkout の `.` ではなく GitHub の main の flake ref を渡します。checkout は sandbox から書けるので、
   checkout の `.` から switch すると、sandbox 内から書き換えた nix（settings の生成・activation）が sandbox の外で
   実行されてしまいます。GitHub の main から流せば、merge 済みの内容だけが switch に入ります。
   Linux 版 settings と box 用モジュールは flake 自身のソースだけを入力にして build し、checkout のパスは
   activation が張る symlink の元としてだけ使います。
   `claude-code/` の指示書・hooks・bin は checkout への symlink なので、checkout を更新すればそのまま反映されます。
   `claude-code/settings.json` を変えたときは、main に merge したあと、Linux 版を作り直すためにもう一度 switch します
   （flake ref が古い内容を使うときは `--refresh` を付けます）。

   checkout を `/workspace/dotfiles` 以外に置くときは、そのパスを環境変数 `GROKBOT_DOTFILES_CHECKOUT` で渡し、
   `--impure` を付けて switch します（symlink 元と、settings の `sandbox.filesystem.denyWrite` がそのパスになります）。

   ```bash
   GROKBOT_DOTFILES_CHECKOUT=/workspace/other/dotfiles home-manager switch --flake github:it-all-playpark/dotfiles#grokbot-linux --impure
   ```

4. **認証情報は repo に置かない**

   この repo は public です。`CLAUDE_CODE_OAUTH_TOKEN` と GitHub の token（`GH_TOKEN`）は repo にも生成物にも入れず、
   box 側の環境変数（コンテナ起動時に渡す）か、box 上のファイル（repo の外。例: `~/.config/gh/hosts.yml`）で渡します。

   - **環境変数で渡した token は、sandbox 内の Bash から読めます。** sandbox は環境変数を隠さないので、agent が実行する
     コマンドは `GH_TOKEN` 等をそのまま参照できます。token は読まれてよい権限に絞って渡します。
   - **GitHub の token は、bot が作業する repo だけに絞った fine-grained token にします。** dotfiles（この repo）には
     権限を与えません（push も merge もできない状態にします）。classic token や、組織・アカウント全体に効く token は使いません。
   - **ファイルで渡すときの置き場所は、`sandbox.filesystem.denyRead` に入っている場所にします**（`~/.config/gh` 等。
     一覧は `claude-code/settings.json`）。そこに置いたファイルは sandbox 内の Bash から読めません。
   - **`CLAUDE_CODE_OAUTH_TOKEN` は repo にも flake にも書かず、box 側の環境で渡します。**

戻すときは box を作り直します（既存ファイルの退避はしません。`~/.claude/` の同名の通常ファイルは置き換えます）。

## Agent Skills

本リポジトリは [Agent Skills](https://agentskills.io) をサポートしており、複数のAIエージェントツール間でスキルを共有できます。

### サポートされるエージェント

| ツール | Symlink パス |
|--------|-------------|
| Codex | `~/.codex/skills` |
| Antigravity | `~/.gemini/antigravity/skills` |

Claude Code は playpark marketplace の plugin で読み込むので `~/.claude/skills` は貼らない（[claude-code/README.md](claude-code/README.md) の導入手順）。

### セットアップ

`setup.sh` 実行時に自動でセットアップされます。手動でセットアップする場合：

```bash
./scripts/setup-skills.sh
```

カスタムパスを指定する場合：

```bash
./scripts/setup-skills.sh --skills-repo /path/to/your/skills
```

Skills の詳細は [it-all-playpark/claude-plugins](https://github.com/it-all-playpark/claude-plugins) を参照してください。

## Codex 設定管理

Codex の設定は `codex/` ディレクトリで管理し、`nix run .#update` の Home Manager activation で `~/.codex/` へ展開されます。
詳細（managed files / migration behavior / approval prompts チューニング等）は [codex/README.md](codex/README.md) を参照してください。

機密情報（MCP キー等）は `~/.codex/config.local.toml` にのみ記載してください。

## コード品質（Format / Lint）

[treefmt-nix](https://github.com/numtide/treefmt-nix) を利用したフォーマット・リント基盤を導入しています。

### 対応ツール

| 言語 | フォーマッター | リンター |
|------|--------------|---------|
| Nix | nixfmt | - |
| Python | ruff format | ruff check |
| Lua | stylua | - |
| Shell | shfmt | -（shellcheck は pre-commit が別に実行） |
| JSON | json-sort-cli（キーをソート） | - |

### 使い方

```bash
# 全ファイルをフォーマット
nix fmt

# フォーマット違反がないかチェック（CI向け）
nix flake check

# 全テストを並列実行（依存は devShell が揃える）
nix develop --command tests/run-all.sh

# devShell に入る（shellcheck 等のリンターが使える）
nix develop
```

### CI と Git Hooks

PR と main への push で GitHub Actions（`.github/workflows/ci.yml`、macOS）が
`nix flake check`・darwin / home-manager 設定の評価・`tests/run-all.sh` を走らせます。

ローカルでは追跡している `.githooks/` の hook が動きます。

- pre-commit: staged ファイルを treefmt で整形して add し直し、`.sh` を shellcheck
- pre-push: `nix flake check` + `tests/run-all.sh`（CI から darwin / home-manager 設定の評価を除いたもの。飛ばすなら `git push --no-verify`）

`nix run .#update` か `nix develop` を一度実行すると、`scripts/install-git-hooks.sh` が
git の hooks ディレクトリに `.githooks/` を呼ぶ shim を置きます（worktree でも各ブランチの `.githooks` が効く）。
devShell の外で commit しても、hook が devShell に入り直して treefmt を実行します。

Claude Code のセッション（`CLAUDECODE=1`）でも、git が sandbox 内で動いていれば hook が走ります。
git が sandbox 外で動いたとき（`excludedCommands` 経由など）は、作業ツリーのスクリプトを hook から実行すると
sandbox の脱出口になるので、shim が何もせずに抜けます。どちらの場合も push は CI が検査します。

テストは `*.test.sh` / `*_test.sh` / `test-*.sh` / `*.bats`（`tests/`・`claude-code/`・`scripts/` 配下）の命名にすれば自動で拾われます。

## 注意事項

- バックアップの推奨
既存の設定ファイルが上書き・削除される可能性があるため、事前にバックアップを取ることをおすすめします。
- カスタマイズ
各種設定（シェル、Git、Neovimなど）は、home-manager内のテンプレートファイルを編集することで柔軟にカスタマイズ可能です。
- Nix Flakesの利用
本リポジトリはNix Flakesを前提としています。詳細な使い方やトラブルシューティングについては、Nix公式ドキュメントを参照してください。

## ライセンス

このリポジトリは MIT License の下で公開されています。詳細はLICENSEファイルをご確認ください。
