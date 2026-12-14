#!/usr/bin/env bash
# Prints the hook trust records ([hooks.state."<key>"] tables) that Codex wrote
# into the previous ~/.codex/config.toml, so activation can append them to the
# regenerated file.
#
# Why: activation rebuilds config.toml from config.base.toml + config.local.toml.
# Codex stores "/hooks → trust" as [hooks.state."<path>:<event>:<group>:<handler>"]
# in that same file and silently skips every untrusted hook, so dropping these
# tables turns the guards off after each `nix run .#update` until someone
# re-trusts them in /hooks.
#
# Only trusted_hash / trusted_content_hash are carried. `enabled = false` is
# dropped on purpose: a hook turned off by hand comes back on at the next
# activation, which is the fail-safe direction. The hash covers the hook's
# declaration, so a hook whose command changed in config.base.toml stays
# untrusted until it is trusted again.
#
# Usage: carry-hook-trust.sh <old config.toml> <config.base.toml> [config.local.toml]
set -euo pipefail

old="${1:?old config.toml}"
base="${2:?config.base.toml}"
local_cfg="${3:-}"

[ -f "$old" ] || exit 0

files=("$base")
if [ -n "$local_cfg" ] && [ -f "$local_cfg" ]; then
  files+=("$local_cfg")
fi

# A table that base/local already declare is not carried: TOML rejects a
# table defined twice and Codex would refuse to start.
awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function flush() {
    if (cur != "" && body != "") { printf "%s\n%s\n", cur, body }
    cur = ""; body = ""
  }
  FILENAME != OLD {
    line = trim($0)
    if (line ~ /^\[/) declared[line] = 1
    next
  }
  {
    line = trim($0)
    if (line ~ /^\[/) {
      flush()
      if (line ~ /^\[hooks\.state\./ && !(line in declared)) cur = line
      next
    }
    if (cur != "" && line ~ /^trusted(_content)?_hash[ \t]*=/) body = body line "\n"
  }
  END { flush() }
' OLD="$old" "${files[@]}" "$old"
