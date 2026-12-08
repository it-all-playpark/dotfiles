#!/usr/bin/env bash
# darwin/lid-sleep-ac.sh
# 電源 (AC) に繋いでいる MacBook は、蓋を閉じてもスリープしないようにする。
# 蓋を閉じたときのスリープを止める pmset disablesleep は電源ごと（-c / -b）に分けられない全体の設定なので、
# 電源の状態が変わるたびに切り替える: AC なら 1、バッテリーなら 0。
# バッテリーの無い Mac（Mac Studio 等）には蓋が無く、disablesleep は手動のスリープまで止めるだけなので 0 にする。
# launchd.daemons.lid-sleep-ac（darwin/remote-access.nix）が root で常駐させる。
#   引数なし: 起動時に 1 回合わせ、pmset -g pslog（電源の状態が変わるたびに行を出す）を読んで合わせ直す
#   --once:   1 回合わせて終わる（テスト用）
set -euo pipefail

log() {
  printf '%s %s\n' "$(/bin/date '+%Y-%m-%dT%H:%M:%S%z')" "$*"
}

apply() {
  local ps first want current
  ps="$(pmset -g ps)"
  first="${ps%%$'\n'*}"
  want=0
  case "$ps" in
  *InternalBattery*)
    case "$first" in
    *"'AC Power'"*) want=1 ;;
    esac
    ;;
  esac

  current="$(pmset -g | awk '$1 == "SleepDisabled" { print $2 }')"
  if [ "${current:-0}" != "$want" ]; then
    pmset -a disablesleep "$want"
    log "disablesleep ${current:-0} -> $want (${first})"
  fi
}

apply
if [ "${1:-}" = "--once" ]; then
  exit 0
fi

pmset -g pslog | while IFS= read -r _; do
  apply
done
