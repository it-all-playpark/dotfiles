---
description: sandbox の設定（settings.json の excludedCommands・allowWrite・env・allowUnixSockets 等と VM の外向き通信の許可リスト）を変えるときの制約
paths:
  - "claude-code/settings.json"
  - "claude-code/container.settings.json"
  - "claude-code/bin/**"
  - "home-manager/home/file/vm-egress-proxy/**"
  - "tests/sandbox-*.test.sh"
---

# sandbox の設定を変えるとき

`claude-code/RULES.md` の「sandbox に塞がれたら」の続き。毎セッションの context から外し、settings を触るときだけ読み込む。

- `excludedCommands` に足してよいのは、sandbox 内から書けない場所にある実体だけ（mise / nix / plugin の `bin/` の CLI）。書ける場所（repo の作業ツリー・worktree・`$TMPDIR`）のスクリプトや、任意のファイルを実行するランナー（`bats`、`bash <相対パス>`）を足すと、書き換えて sandbox 外で実行できる脱出口になる。そうしないと動かない作業は、sandbox 内で動くように作業場所か手順を変える
- `XDG_CACHE_HOME` のキャッシュを使うもの（prisma 等）を `excludedCommands` に足すときは、その起動で `XDG_CACHE_HOME` を外す（settings.json の `env` は sandbox 外の起動にも渡り、sandbox 内から書けるキャッシュ `/private/tmp/claude/xdg-cache` の engine 等を sandbox 外で実行させることになる）
- uv を使うものを `excludedCommands` に足すときは、その起動で `UV_CACHE_DIR` を外す（settings.json の `env` は sandbox 外の起動にも渡り、sandbox 内から書けるキャッシュ `/private/tmp/claude/uv-cache` を sandbox 外で読ませることになる）
- settings.json の `env` で sandbox 内から書ける場所（`allowWrite` の配下）を指す変数は、`HOST_EXEC_ENV`（`claude-code/bin/claude` と `agent-vault-managed-env.sh` の両方）で host-exec の起動から外す（`env` は host-exec の子プロセスにも渡り、sandbox 内で書き換えられたキャッシュ・設定を sandbox の外で使うことになる）
- `allowWrite` には sandbox の外のプロセスも読む場所を入れない。sandbox 内のツールのキャッシュ・store は sandbox 専用の場所に置き、`env` でそこへ向ける（`XDG_CACHE_HOME`・`NPM_CONFIG_CACHE` 等）。外せない許可は `tests/sandbox-allow-write.test.sh` の例外の一覧に「sandbox の外のプロセスが読むか」「読んだものを実行しうるか」を書いて足す
- plugin のスクリプトは bare 名（plugin の `bin/` 経由）か絶対パスの 1 本だけで足す。`<dir>/*` のようなパスの glob は `*` が `..` にも一致し、`<dir>/../../<書ける場所>/x.sh` で任意のスクリプトが sandbox 外で走る
- sandbox を広げる変更（`allowMachLookup`・`allowUnixSockets`・`allowedDomains`・`excludedCommands` 等）は、広げた口の悪用を防ぐ手当てまで dotfiles（`nix run .#update`）で完結するものだけにする。手当てに dotfiles の外（システム拡張・GUI での許可・MDM）が要るものは入れず、repo 側か手順で直す。設定が分散すると、片方だけ外れても気付けない
- Unix ソケットへの接続は `filesystem.allowWrite` では開かない。`sandbox.network.allowUnixSockets` にパスを足す（`allowAllUnixSockets` は使わない）
- `~/.claude/skills` を repo への symlink にしない（skill は playpark marketplace の plugin で読み込む）。Claude Code の組み込み保護は `~/.claude/skills` の symlink 先にも掛かり、repo ルートを指すと `.git` ごと書けなくなって commit・worktree が sandbox 内で動かない
- pnpm や docker を `excludedCommands` で sandbox 外に出さない（postinstall が `~/.ssh` や gh の資格情報を読める / `PNPM_HOME` が渡り、sandbox 内から差し替えられる pnpm 本体と store を sandbox の外で使う / docker socket はホスト権限相当）。sandbox 内の pnpm は `PNPM_HOME`（`~/.local/state/pnpm-sandbox`）で、sandbox の外の pnpm が使う `~/Library/pnpm` には書けない

## docker-vm

- docker-vm: sandbox 内から書き込み系も含めて使う docker。sandbox-docker VM の rootless docker に繋がる。sandbox 内では素の `docker` も docker-vm に回る（`~/.claude/bin/docker` が OrbStack の socket が見えないときに振り分ける）ので、テストやスクリプトには CI と同じ素の `docker` を書き、`DOCKER` のような sandbox 用の差し替え変数を repo に持ち込まない。VM に mount しているのは `/private/tmp/claude` だけなので、repo のファイルは build context か `docker cp` で渡す。BuildKit はレジストリを問わず Mac 側の docker CLI でトークンを取る（証明書の検証が sandbox から閉じた trustd に回って落ちる）ので、手元に無いイメージは VM 側で pull しておく必要がある。build（`build` / `buildx build` / `image build`）では `docker-vm` が Dockerfile の参照イメージ（`# syntax=`・`FROM`・`COPY --from`・`RUN --mount` の `from`）のうち VM に無いものを自動で pull する。compose の build（`compose build` / `up --build`）と `--pull` は自動では拾えないので、手で `docker-vm pull` しておく（`--pull` は外す）。VM の外向き通信は許可リスト（settings.json の `allowedDomains` と VM 専用の追加分 `home-manager/home/file/vm-egress-proxy/vm-domains.txt` の和）に一致するホストにだけ、ホスト側のプロキシ（VM からは `http://192.168.5.2:3128`）を通して出られ、VM の DNS は外の名前を引かない。VM の dockerd・apt と、`docker-vm run` / `docker-vm build` のコンテナ（build の RUN を含む）には `HTTPS_PROXY` / `HTTP_PROXY` が自動で入る（CONNECT を使わない busybox の `wget` は HTTPS が 400 になるので curl 等を使う）。取れないホストは `~/.local/state/vm-egress-proxy.err.log` の `denied` の行で確かめ、sandbox にも要るものは settings.json の `allowedDomains` に、VM だけに要るものは `vm-domains.txt` に足す
