#!/usr/bin/env bash
# Prints the trust records that Codex wrote into the previous
# ~/.codex/config.toml, so activation can append them to the regenerated file:
#   - hook trust:   [hooks.state."<path>:<event>:<group>:<handler>"] trusted_hash
#   - folder trust: [projects."<path>"] trust_level ("Do you trust this folder?")
#
# Why: activation rebuilds config.toml from config.base.toml + config.local.toml,
# and Codex keeps both records only in that file. Codex silently skips every
# untrusted hook, so dropping [hooks.state] turns the guards off after each
# `nix run .#update`; dropping [projects] asks the folder question again.
#
# Only trusted_hash / trusted_content_hash are carried. `enabled = false` is
# dropped on purpose: a hook turned off by hand comes back on at the next
# activation, which is the fail-safe direction. The hash covers the hook's
# declaration, so a hook whose command changed in config.base.toml stays
# untrusted until it is trusted again.
#
# Usage: carry-codex-trust.sh <old config.toml> <config.base.toml> [config.local.toml]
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
      kind = ""
      if (!(line in declared)) {
        if (line ~ /^\[hooks\.state\./) { cur = line; kind = "hook" }
        else if (line ~ /^\[projects\.[^.]+\]$/ || line ~ /^\[projects\."[^"]*"\]$/) { cur = line; kind = "project" }
      }
      next
    }
    if (kind == "hook" && line ~ /^trusted(_content)?_hash[ \t]*=/) body = body line "\n"
    if (kind == "project" && line ~ /^trust_level[ \t]*=/) body = body line "\n"
  }
  END { flush() }
' OLD="$old" "${files[@]}" "$old"
