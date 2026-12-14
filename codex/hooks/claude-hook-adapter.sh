#!/usr/bin/env bash
# PreToolUse(Bash) hook for Codex: run a Claude Code PreToolUse hook and translate its decision.
#
# Usage (config.toml [[hooks.PreToolUse]]): claude-hook-adapter.sh <path to a Claude Code PreToolUse hook>
#
# Codex の PreToolUse は deny（reason 必須）だけを受け付け、ask と updatedInput の無い allow は未対応として
# 素通しする（openai/codex codex-rs/hooks/src/engine/output_parser.rs）。Claude 用の guard をそのまま
# 使うと ask で止めていたもの（public repo への公開・宛先が判定できない push）が全部通るので、ここで変換する:
#   deny        → そのまま deny
#   ask         → deny（Codex は人間の確認を挟めない。reason に人間に実行を頼むよう足す）
#   allow       → 何も返さない（Codex の通常の判定に任せる。allow を返すと未対応のエラーになる）
#   exit 2      → deny（stderr を reason にする。Claude の exit 2 は block）
# guard が見つからない・JSON でない出力を返したときは deny（security の guard なので fail-closed）。
#
# Codex は hook をセッションの cwd で起動するが、Claude の guard は cwd の repo を対象にする
# （public repo guard は cwd の `.public-repo` を見る）。payload の cwd（コマンドを実行する場所）に移ってから呼ぶ。

set -uo pipefail

deny() {
  jq -n --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

GUARD="${1:-}"
INPUT=$(cat || true)
[[ -n $INPUT ]] || exit 0

if [[ -z $GUARD || ! -f $GUARD ]]; then
  deny "Codex の guard（${GUARD:-未指定}）が見つからないので止めた。dotfiles の反映（nix run .#update）を確かめる"
fi

CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null || true)
if [[ -n $CWD && -d $CWD ]]; then
  cd "$CWD" || true
fi

STDERR_FILE=$(mktemp "${TMPDIR:-/tmp}/codex-claude-hook.XXXXXX")
trap 'rm -f "$STDERR_FILE"' EXIT
OUT=$(printf '%s' "$INPUT" | bash "$GUARD" 2>"$STDERR_FILE")
RC=$?

if [[ $RC -eq 2 ]]; then
  deny "$(head -c 2000 "$STDERR_FILE")"
fi
if [[ $RC -ne 0 ]]; then
  deny "Codex の guard（$(basename "$GUARD")）が exit $RC で失敗したので止めた: $(head -c 500 "$STDERR_FILE")"
fi
[[ -n $OUT ]] || exit 0

if ! DECISION=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null); then
  deny "Codex の guard（$(basename "$GUARD")）の出力を読めないので止めた"
fi
REASON=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null || true)

case "$DECISION" in
deny) deny "${REASON:-$(basename "$GUARD") が拒否した}" ;;
ask) deny "${REASON:-$(basename "$GUARD") が確認を求めた}。Codex は確認を挟めないので止めた。必要なら人間に、自分のターミナルで実行するよう頼む" ;;
*) exit 0 ;;
esac
