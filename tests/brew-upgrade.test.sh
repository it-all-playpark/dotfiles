#!/usr/bin/env bash
# tests/brew-upgrade.test.sh
# 無人の brew 更新（home-manager/home/file/brew-upgrade/brew-upgrade.sh）が、sudo を使う cask だけを飛ばし、
# 残りを更新することを確かめる。brew と timeout はスタブで、本物の brew は呼ばない。
# Run from anywhere: bash tests/brew-upgrade.test.sh
# Requires: jq

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${REPO_ROOT}/home-manager/home/file/brew-upgrade/brew-upgrade.sh"

tmpbase="${TMPDIR:-/tmp}"
TMPROOT="$(mktemp -d "${tmpbase%/}/brew-upgrade-test.XXXXXX")"
trap 'rm -rf "${TMPROOT}"' EXIT
mkdir -p "${TMPROOT}/bin"

# artifacts の形は Homebrew の INSTALL_RECEIPT.json / Cask#artifacts_list に合わせる
cat >"${TMPROOT}/info.json" <<'EOF'
{"casks": [
  {"full_token": "with-pkg", "artifacts": [{"pkg": ["a.pkg"]}]},
  {"full_token": "with-sudo-if-needed", "artifacts": [
    {"app": ["A.app"]},
    {"uninstall_postflight_steps": [{"steps": [{"type": "remove", "sudo": "if_needed", "paths": [{"path": "/usr/local/bin/docker"}]}]}]}]},
  {"full_token": "with-sudo-true", "artifacts": [{"postflight_steps": [{"steps": [{"type": "run", "sudo": true}]}]}]},
  {"full_token": "with-delete", "artifacts": [{"uninstall": [{"delete": "/Library/a.plist"}]}]},
  {"full_token": "fails", "artifacts": [{"app": ["F.app"]}]},
  {"full_token": "plain", "artifacts": [
    {"uninstall": [{"launchctl": ["a.b"], "quit": "a.b"}]},
    {"app": ["P.app"]},
    {"postflight": null},
    {"postflight_steps": [{"steps": [{"type": "run", "sudo": false}]}]},
    {"zap": [{"delete": "/Library/p", "script": {"executable": "x", "sudo": true}}]}]}
]}
EOF

cat >"${TMPROOT}/bin/brew" <<'EOF'
#!/bin/sh
case "$1 $2" in
"outdated --cask") jq -r '.casks[].full_token' "$FAKE_ROOT/info.json" ;;
"info --cask") cat "$FAKE_ROOT/info.json" ;;
"upgrade --cask")
  echo "$3" >>"$FAKE_ROOT/upgraded"
  [ "$3" != fails ]
  ;;
esac
EOF
cat >"${TMPROOT}/bin/timeout" <<'EOF'
#!/bin/sh
shift
exec "$@"
EOF
chmod +x "${TMPROOT}/bin/brew" "${TMPROOT}/bin/timeout"

rc=0
FAKE_ROOT="${TMPROOT}" PATH="${TMPROOT}/bin:${PATH}" /bin/sh "${SCRIPT}" >"${TMPROOT}/out" 2>&1 || rc=$?

FAIL=0
check() {
  if [ "$2" = "$3" ]; then
    echo "  PASS: $1"
  else
    echo "  FAIL: $1"
    printf '    want: %s\n    got:  %s\n' "$2" "$3"
    FAIL=1
  fi
}

check "sudo を使わない cask だけを更新し、失敗しても残りを続ける" \
  "fails plain" "$(paste -sd' ' - <"${TMPROOT}/upgraded")"
check "sudo を使う cask を SKIPPED と記録する" \
  "with-pkg with-sudo-if-needed with-sudo-true with-delete" \
  "$(sed -n 's/^SKIPPED .*: //p' "${TMPROOT}/out" | paste -sd' ' -)"
check "失敗した cask を FAILED と記録する" "FAILED: fails" "$(grep '^FAILED' "${TMPROOT}/out")"
check "失敗があれば exit 1" "1" "${rc}"

[ "${FAIL}" -eq 0 ] || cat "${TMPROOT}/out"
exit "${FAIL}"
