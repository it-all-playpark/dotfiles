#!/usr/bin/env bash
# dev-flow-health.sh - launchd から claude-plugins の origin/main の daily.sh を起動する（home-manager/programs/dev-flow-health.nix）
#
# Usage: dev-flow-health.sh daily|watch
#   daily  日次ジョブ。先に origin/main を fetch する。AGENT_WIKI_DIR が git checkout なら --wiki-dir を渡し、1 日分の数を wiki に push させる。
#          クラウドで回した dev-flow の run も PR のコメントから取り込ませる（DEV_FLOW_HEALTH_REMOTE_RUNS=1。cloud/settings.jq の
#          DEV_FLOW_TELEMETRY_TO_PR が残した分。知らない版の daily.sh は無視する）
#   watch  journal の即時トリガ。--journal-dir に CLAUDE_JOURNAL_DIR を渡す。journal に書かれるたびに起動するので fetch せず、
#          日次ジョブが取り込んだ origin/main を使う。wiki にも書かない — 1 日 1 端末 1 ファイルなので日次だけで足りる
#
# 入力の環境変数: DEV_FLOW_HEALTH_REPO（claude-plugins の checkout）、AGENT_WIKI_DIR、CLAUDE_JOURNAL_DIR
# checkout が無い端末では何もせず exit 0（dev-flow を回さない端末にも同じ設定が入るため）。
#
# 作業ツリーの daily.sh は使わない — 人が pull するまで古いままで、merge した修正が効かない。pull もしない — 作業中の
# branch や変更に触れるため。origin/main の script を一時ディレクトリに取り出して動かし、checkout は候補 commit を引く
# git の履歴として --repo で渡す（fetch 済みの commit は作業ツリーの branch に関係なく引ける）。
# 動かした commit は DEV_FLOW_HEALTH_COMMIT で daily.sh に渡す。
set -euo pipefail

mode="${1:-}"
repo="${DEV_FLOW_HEALTH_REPO:?DEV_FLOW_HEALTH_REPO is required}"
plugin="plugins/dev-flow" # dev-flow-health の script は plugin の _shared も使うので、plugin ごと取り出す

case "$mode" in
daily | watch) ;;
*)
  echo "usage: dev-flow-health.sh daily|watch" >&2
  exit 2
  ;;
esac

if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  echo "dev-flow-health: $repo は git の checkout ではありません — skip"
  exit 0
fi

args=(--repo "$repo")
if [[ $mode == daily ]]; then
  # 取れなくても（オフラインなど）前回までに取り込んだ origin/main で続ける
  GIT_TERMINAL_PROMPT=0 git -C "$repo" fetch --quiet origin main ||
    echo "dev-flow-health: origin/main を fetch できません — 手元にある origin/main で続けます" >&2
  export DEV_FLOW_HEALTH_REMOTE_RUNS=1
  if [[ -n ${AGENT_WIKI_DIR:-} ]] && git -C "$AGENT_WIKI_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    args+=(--wiki-dir "$AGENT_WIKI_DIR")
  fi
else
  args+=(--journal-dir "${CLAUDE_JOURNAL_DIR:?CLAUDE_JOURNAL_DIR is required}")
fi

DEV_FLOW_HEALTH_COMMIT="$(git -C "$repo" rev-parse --verify 'refs/remotes/origin/main^{commit}')"
export DEV_FLOW_HEALTH_COMMIT
scripts="$(mktemp -d "${TMPDIR:-/tmp}/dev-flow-health.XXXXXX")"
trap 'rm -rf "$scripts"' EXIT
git -C "$repo" archive "$DEV_FLOW_HEALTH_COMMIT" "$plugin" | tar -x -C "$scripts" -f -

cd "$repo"
bash "$scripts/$plugin/dev-flow-health/scripts/daily.sh" "${args[@]}"
