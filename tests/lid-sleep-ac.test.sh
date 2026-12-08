#!/usr/bin/env bash
# tests/lid-sleep-ac.test.sh
# darwin/lid-sleep-ac.sh が電源の状態に合わせて pmset disablesleep を切り替えることを、偽の pmset で確かめる。
# Run from the repo root: bash tests/lid-sleep-ac.test.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/darwin/lid-sleep-ac.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/lid-sleep-ac-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat >"$WORK/bin/pmset" <<'EOF'
#!/usr/bin/env bash
case "$*" in
"-g ps") cat "$FAKE_DIR/ps" ;;
"-g") printf ' SleepDisabled\t\t%s\n sleep                0\n' "$(cat "$FAKE_DIR/disabled")" ;;
"-a disablesleep "*) echo "$*" >>"$FAKE_DIR/calls" ;;
*) echo "unexpected pmset $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$WORK/bin/pmset"

AC_BATTERY="Now drawing from 'AC Power'
 -InternalBattery-0 (id=1234)	80%; charged; 0:00 remaining present: true"
BATTERY="Now drawing from 'Battery Power'
 -InternalBattery-0 (id=1234)	80%; discharging; 5:00 remaining present: true"
AC_DESKTOP="Now drawing from 'AC Power'"

fail=0
# check <name> <pmset -g ps の出力> <今の SleepDisabled> <期待する pmset の呼び出し（無ければ空）>
check() {
  local name="$1" ps="$2" disabled="$3" want="$4" got
  printf '%s\n' "$ps" >"$WORK/ps"
  printf '%s' "$disabled" >"$WORK/disabled"
  : >"$WORK/calls"
  PATH="$WORK/bin:$PATH" FAKE_DIR="$WORK" bash "$SCRIPT" --once >/dev/null
  got="$(cat "$WORK/calls")"
  if [ "$got" = "$want" ]; then
    echo "  PASS: $name"
  else
    echo "  FAIL: $name: want [$want] got [$got]"
    fail=1
  fi
}

echo "=== lid-sleep-ac ==="
check "AC の MacBook は disablesleep 1 にする" "$AC_BATTERY" 0 "-a disablesleep 1"
check "バッテリーの MacBook は disablesleep 0 に戻す" "$BATTERY" 1 "-a disablesleep 0"
check "すでに合っていれば書き換えない" "$AC_BATTERY" 1 ""
check "バッテリーの無い Mac は disablesleep 0 にする" "$AC_DESKTOP" 1 "-a disablesleep 0"
exit "$fail"
