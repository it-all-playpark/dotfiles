#!/usr/bin/env bash
# scripts/flake-lock-pr.sh: `nix run .#update` が更新した flake.lock を PR にして main に入れる
#
# update / update-all が switch まで通ったあとに repo の root で呼ぶ。dotfiles-apply は origin/main の flake.lock で
# 反映するので、更新した lock を未 commit のまま残すと、次の apply で入力が古い rev に戻る。
#
# 作業ツリーと HEAD には触らず、origin/main の tree の flake.lock だけを差し替えた commit を作って
# chore/flake-lock-<日時> に push し、PR を作って auto-merge（CI が通ったら merge commit で merge）を予約する。
#
# flake.lock の PR は同時に 1 本だけにする。HEAD は PR が merge されて取り込むまで古い lock のままなので、
# その間に update をもう一度走らせると同じ lock がまた作られる（2026-12-08 に同じ内容の PR が 4 分で 3 本立った）。
#   - 作った lock が origin/main か未 merge の chore/flake-lock-* と同じなら、push も PR もせず作業ツリーの lock を戻す
#   - 未 merge の chore/flake-lock-* があって lock が違うなら、新しい branch は作らず最新のその branch に
#     押し直す（同じ行を変える PR が 2 本あると、後の方は先の merge で conflict して auto-merge が止まる）
# main へは直接 push しない（保護ブランチ）。push する commit は作業ツリーと中身が違うので pre-push の検査は
# 走らせず（--no-verify）、PR の CI を merge の関門にする。
# PR を作れたら作業ツリーの flake.lock を HEAD に戻す。新しい入力は PR が main に運び、残すと dotfiles-sync が
# 取り込みと重なったファイルとして止まる。
#
# 終了コード: 0 = PR を作った・押し直した / lock が変わっていない / 同じ lock が main か PR にある。1 = PR を作れなかった（作業ツリーの flake.lock は残す）
#   - flake.nix か更新前の flake.lock が origin/main と違う（main と別の入力で作った lock は main に入れない）
#   - fetch / push / PR 作成に失敗した
# auto-merge を予約できなかったとき（repo で auto-merge が無効等）は警告だけ出して 0 で終わる。
set -uo pipefail

if git diff --quiet HEAD -- flake.lock; then
  echo "flake-lock-pr: flake.lock は変わっていない。PR は作らない"
  exit 0
fi

if ! git fetch --quiet origin main; then
  echo "flake-lock-pr: origin/main を fetch できない。flake.lock は作業ツリーに残した" >&2
  exit 1
fi
base="$(git rev-parse --verify refs/remotes/origin/main)" || exit 1

blob="$(git hash-object -w flake.lock)" || exit 1

# done <理由>: 同じ lock がもう main か PR にあるので、作業ツリーの lock を戻して終わる
done_already() {
  echo "flake-lock-pr: $1。PR は作らない"
  git checkout --quiet HEAD -- flake.lock
  exit 0
}

if [ "$(git rev-parse --verify --quiet "$base:flake.lock")" = "$blob" ]; then
  done_already "同じ flake.lock が origin/main に入っている（git pull で取り込む）"
fi

# 未 merge の flake.lock PR の branch（merge 時に --delete-branch で消えるので、残っているものが未 merge）
if ! remote="$(git ls-remote --refs origin 'refs/heads/chore/flake-lock-*')"; then
  echo "flake-lock-pr: origin の chore/flake-lock-* を一覧できない。flake.lock は作業ツリーに残した" >&2
  exit 1
fi
# 中身を比べるため commit を取ってくる（remote-tracking の ref は作らない）
# shellcheck disable=SC2046 # ref 名は空白を含まない
if [ -n "$remote" ] && ! git fetch --quiet origin $(cut -f2 <<<"$remote"); then
  echo "flake-lock-pr: origin の chore/flake-lock-* を fetch できない。flake.lock は作業ツリーに残した" >&2
  exit 1
fi
existing=""
existing_sha=""
while read -r sha ref; do
  [ -n "$sha" ] || continue
  name="${ref#refs/heads/}"
  if [ "$(git rev-parse --verify --quiet "$sha:flake.lock")" = "$blob" ]; then
    done_already "同じ flake.lock の PR が $name にある"
  fi
  # branch 名の日時が一番新しいものを押し直す先にする
  if [[ $name > $existing ]]; then
    existing="$name"
    existing_sha="$sha"
  fi
done <<<"$remote"

if ! git diff --quiet HEAD "$base" -- flake.nix flake.lock; then
  echo "flake-lock-pr: flake.nix か更新前の flake.lock が origin/main と違うので PR にしない。flake.lock は作業ツリーに残した" >&2
  echo "  main を取り込んでから nix run .#update をやり直すか、flake.lock を手で PR にする" >&2
  exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/flake-lock-pr.XXXXXX")" || exit 1
trap 'rm -rf "$tmp"' EXIT

GIT_INDEX_FILE="$tmp/index" git read-tree "$base" || exit 1
GIT_INDEX_FILE="$tmp/index" git update-index --cacheinfo "100644,$blob,flake.lock" || exit 1
tree="$(GIT_INDEX_FILE="$tmp/index" git write-tree)" || exit 1

stamp="$(date +%Y%m%d-%H%M%S)"
title="chore(flake): flake.lock の入力を更新する ($stamp)"
commit="$(git commit-tree "$tree" -p "$base" -m "$title")" || exit 1

if [ -n "$existing" ]; then
  # 未 merge の PR の branch を、見たときの commit のままなら押し直す（その間に誰かが押していたら止まる）
  branch="$existing"
  push=(git push --no-verify --quiet --force-with-lease="refs/heads/$branch:$existing_sha" origin "$commit:refs/heads/$branch")
else
  branch="chore/flake-lock-$stamp"
  push=(git push --no-verify --quiet origin "$commit:refs/heads/$branch")
fi
if ! "${push[@]}"; then
  echo "flake-lock-pr: $branch に push できない。flake.lock は作業ツリーに残した" >&2
  exit 1
fi

# shellcheck disable=SC2016 # 本文の `nix run .#update` は展開しない文字列
body='`nix run .#update` が更新し、ビルドと switch が通った flake.lock。CI が通ったら auto-merge する。'
# 押し直した branch に開いた PR があればそれを使う（PR を閉じて branch だけ残っていたときは作り直す）
url=""
if [ -n "$existing" ]; then
  url="$(gh pr view "$branch" --json state,url --jq 'select(.state == "OPEN") | .url' 2>/dev/null)" || url=""
  [ -z "$url" ] || echo "flake-lock-pr: 開いている PR の $branch を新しい flake.lock で押し直した"
fi
if [ -z "$url" ] && ! url="$(gh pr create --base main --head "$branch" --title "$title" --body "$body")"; then
  echo "flake-lock-pr: PR を作れない（$branch は push 済み）。flake.lock は作業ツリーに残した" >&2
  exit 1
fi
echo "flake-lock-pr: $url"

if ! gh pr merge "$url" --auto --merge --delete-branch; then
  echo "flake-lock-pr: WARNING: auto-merge を予約できない。$url は手で merge する" >&2
fi

git checkout --quiet HEAD -- flake.lock
