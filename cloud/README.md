# cloud/

Claude Code のクラウドセッション（claude.ai/code）で、dotfiles の安全用の hook・全 repo に効く規則・`pg-broker` を使えるようにする setup。クラウドのコンテナは毎回まっさらなので、環境の setup スクリプトから dotfiles を clone して `cloud/setup.sh` を呼ぶ。

Mac 版の settings（`claude-code/settings.json`）は丸ごとは写さない。Mac 版の `permissions.deny` は `gh api -X POST` や `curl` を拒否するが、クラウドの gh は REST（`gh api`）しか通らず、PR / issue はその形で作るため。plugin の有効化などクラウドの環境が書いた値もそのまま残す。

## クラウド環境の setup スクリプトに書く内容

```bash
git clone --depth 1 https://github.com/it-all-playpark/dotfiles.git "$HOME/.dotfiles-cloud"
bash "$HOME/.dotfiles-cloud/cloud/setup.sh" \
  --denylist /home/user/dotfiles-private/public-guard/denylist \
  --checkout-root /home/user
```

- clone 先はどこでもよい（`setup.sh` は自分の場所から checkout のパスを決める）。セッションに付けた repo の checkout（`/home/user/<NAME>`）とは別の場所にする
- `--denylist` は public repo guard が読む固有語の一覧。dotfiles-private をセッションに付けていれば、そこにある。hook は実行のたびにファイルの有無を見るので、setup の時点で無くてもよい
- `--checkout-root` は repo の checkout が `<dir>/<NAME>` に並ぶ場所。`gh api repos/OWNER/NAME/…` の提出先の `.public-repo` をここで探す。共有 wiki（`<dir>/agent-wiki`）の場所もここから決める（環境に agent-wiki の repo を付けておく）

## 何が入るか

| ファイル | 役割 |
|---|---|
| `setup.sh` | jq が無ければ入れ、`CLOUD_HOOKS` の hook を `~/.claude/hooks/` に symlink し、`settings.jq` で今の `~/.claude/settings.json` にその hook を足す。再実行しても同じ結果になる |
| `../claude-code/rules/*.md` | 全 repo に効く規則（PR の本文の書き方）。`setup.sh` が `~/.claude/rules/` に symlink する。`RULES.md` は Mac の sandbox の規則が大半なので入れない |
| `settings.jq` | `claude-code/settings.json`（Mac 版）から `CLOUD_HOOKS` を参照する hook だけを、同じイベント・matcher・中身で今の settings に足す変換定義。hook が読む env も足す |
| `bin/pg-broker` | Mac 版と同じ契約の `pg-broker`（使い捨ての Postgres）。`setup.sh` が `~/.local/bin` に symlink する。本体は Mac 版の `pg_broker_client.py` で、`bin/lib/docker-vm` がコンテナ内の dockerd を必要なときに起動する。dev-flow の `local_verify`・`visual_snapshots` がクラウドでも動く |

## dev-flow の記録

`settings.jq` が `DEV_FLOW_TELEMETRY_TO_PR=1` を env に入れる。クラウドの journal はコンテナと一緒に消えるので、dev-flow plugin の Stop hook が run の結果（code と数だけ）を PR の終端サマリーの末尾に画面に出ない 1 行で残し、Mac の dev-flow-health の日次ジョブが取り込む。

## 効かせる hook

決定論で判定し、Mac の実体（Seatbelt・osascript・Jev の鍵）を前提にしないものだけ:

| hook | クラウドで止めるもの |
|---|---|
| `pretool-public-repo-guard.sh` | public repo（`.public-repo` がある repo）への git push・`gh api` での PR / issue / comment 作成に、個人情報・取引先名・secret らしき文字列があれば確認を求める |
| `pretool-bash-credential-guard.sh` | `$PROD_*` の参照・`.env.production` の読み込み・prod の aws profile（Jev を使う 2 段目は鍵が無いので動かない） |
| `pretool-gh-pr-self-approve-guard.sh` | `gh pr review --approve` |
| `session-start-wiki.sh` | 止めるものではない。共有 wiki の index.md を session の文脈に入れる（Mac の Claude Code・Codex と同じ wiki を読む） |

`posttool-injection-screen.sh` は判定が Jev（AI Gateway の鍵）だけなので入れない。
