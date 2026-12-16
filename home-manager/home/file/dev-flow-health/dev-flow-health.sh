#!/usr/bin/env bash
# dev-flow-health.sh - launchd から claude-plugins の checkout の daily.sh を起動する（home-manager/programs/dev-flow-health.nix）
#
# Usage: dev-flow-health.sh daily|watch
#   daily  日次ジョブ。AGENT_WIKI_DIR が git checkout なら --wiki-dir を渡し、1 日分の数を wiki に push させる
#   watch  journal の即時トリガ。--journal-dir に CLAUDE_JOURNAL_DIR を渡す（wiki には書かない — 1 日 1 端末 1 ファイルなので日次だけで足りる）
#
# 入力の環境変数: DEV_FLOW_HEALTH_REPO（claude-plugins の checkout）、AGENT_WIKI_DIR、CLAUDE_JOURNAL_DIR
# checkout が無い端末では何もせず exit 0（dev-flow を回さない端末にも同じ設定が入るため）。
# daily.sh を checkout から起動するのは、候補 commit の列挙に git の checkout が要るため（plugin cache は git ではない）。
set -euo pipefail

mode="${1:-}"
repo="${DEV_FLOW_HEALTH_REPO:?DEV_FLOW_HEALTH_REPO is required}"
daily="$repo/plugins/dev-flow/dev-flow-health/scripts/daily.sh"

if [[ ! -f $daily ]]; then
  echo "dev-flow-health: $daily がありません — skip"
  exit 0
fi

args=(--repo "$repo")
case "$mode" in
daily)
  # --wiki-dir を知らない古い checkout（pull 前）では渡さない。渡すと daily.sh が unknown option で止まる
  if [[ -n ${AGENT_WIKI_DIR:-} ]] && git -C "$AGENT_WIKI_DIR" rev-parse --git-dir >/dev/null 2>&1 &&
    grep -q -- '--wiki-dir' "$daily"; then
    args+=(--wiki-dir "$AGENT_WIKI_DIR")
  fi
  ;;
watch)
  args+=(--journal-dir "${CLAUDE_JOURNAL_DIR:?CLAUDE_JOURNAL_DIR is required}")
  ;;
*)
  echo "usage: dev-flow-health.sh daily|watch" >&2
  exit 2
  ;;
esac

cd "$repo"
exec bash "$daily" "${args[@]}"
