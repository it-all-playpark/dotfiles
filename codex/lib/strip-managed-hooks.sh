#!/usr/bin/env bash
# Removes from ~/.codex/hooks.json the hooks that codex/requirements.toml now
# runs (as managed hooks on macOS, from config.toml elsewhere), so they do not
# run twice, and the hooks whose script dotfiles no longer installs, so they do
# not fail on every session (zombie-kill moved into a Claude Code plugin and
# ~/.claude/skills/claude-zombie-kill is gone; its `[[ -x ]] && ...` exits 1).
#
# hooks.json stays runtime-managed (other tools add their hooks there), so
# only entries whose command runs one of the scripts below are dropped, then
# empty groups and events. The file is rewritten only when something changes,
# after a timestamped backup next to it.
#
# Usage: strip-managed-hooks.sh <hooks.json>
set -euo pipefail

file="${1:?hooks.json}"
[ -f "$file" ] || exit 0

# Scripts that codex/requirements.toml runs, then scripts that are gone.
pattern='(pretool-bash-credential-guard|posttool-secret-mask)\.sh|claude-zombie-kill/scripts/zombie-kill\.sh'

# shellcheck disable=SC2016 # $p is a jq variable
filter='
  .hooks |= (
    with_entries(
      .value |= (
        map(.hooks |= map(select((.command // "") | test($p) | not)))
        | map(select((.hooks | length) > 0))
      )
    )
    | with_entries(select((.value | length) > 0))
  )
'

if ! jq -e --arg p "$pattern" '[.hooks[]?[]?.hooks[]?.command // "" | select(test($p))] | length > 0' "$file" >/dev/null; then
  exit 0
fi

tmp="$file.tmp.$$"
jq --arg p "$pattern" "$filter" "$file" >"$tmp"
cp "$file" "$file.backup.$(date +%Y%m%d%H%M%S)"
mv "$tmp" "$file"
echo "Removed the hooks that codex/requirements.toml runs or whose script is gone from $file"
