# Codex Configuration (Managed)

This directory stores shared Codex configuration managed by dotfiles.

## Managed files

- `config.base.toml`: shared defaults merged into `~/.codex/config.toml`
- `config.local.toml.template`: template for local-only overrides/secrets
- `AGENTS.md`: global instructions symlinked to `~/.codex/AGENTS.md` (Codex has no `@file` import, so the rules are written inline; the PR body section repeats `claude-code/rules/pr-body.md`)
- `policy/`: static assets synced as symlinks (a `prompts/` directory, if added, is synced the same way)
- `hooks/`: Codex hook scripts synced as symlinks into `~/.codex/hooks/`, including `claude-hook-adapter.sh`, which runs Claude Code's PreToolUse guards
- GitHub auth: `claude-code/bin/codex` (linked to `~/.claude/bin/codex`, ahead of the real codex on PATH) starts Codex with `HTTPS_PROXY` pointing at agent-vault, the agent-vault CA bundle, `CLAUDE_GH_VAULT=1` and an empty github.com credential helper, like `claude-code/bin/claude`. Codex's network proxy forwards sandbox traffic to that upstream proxy, so `gh` / `git` in the sandbox authenticate without reading `~/.config/gh*`, which `config.base.toml` denies. The desktop app (ChatGPT.app / Codex.app) does not look up `codex` on PATH; it starts `CODEX_CLI_PATH` or its bundled codex. On macOS the launchd agent `com.playpark.codex-desktop-env` sets `CODEX_CLI_PATH` to `~/.claude/bin/codex-app`, which runs the app's bundled codex through the same wrapper (`CODEX_WRAPPER_REAL`); the app picks it up when it is started after the agent ran. Codex started any other way, or when agent-vault is down, runs without it, and `gh` / `git push` in the sandbox cannot authenticate to GitHub.
- `requirements.toml`: the guard hooks (credential guard, secret mask, Claude's guards through the adapter) and the SessionStart hook that loads the shared wiki's index (`claude-code/hooks/session-start-wiki.sh`, the same script Claude Code runs). On macOS nix-darwin links it to `/etc/codex/requirements.toml` (`darwin/codex.nix`), so Codex runs them as managed hooks: no `/hooks` trust step, and turning one off in `/hooks` does not stop it. Elsewhere activation appends it to `~/.codex/config.toml`. It holds only `[hooks]` tables for that reason. Activation also removes the same hooks from `~/.codex/hooks.json` (`lib/strip-managed-hooks.sh`) so they do not run twice
- `rules/dotfiles.rules`: shared forbidden rules, copied to `~/.codex/rules/dotfiles.rules` on every activation (Codex loads regular `*.rules` files there and skips symlinks)

## Runtime and secret separation

- Local-only files: `~/.codex/config.local.toml`, `~/.codex/rules/default.rules`
- Generated file: `~/.codex/config.toml` (rebuilt on each Home Manager activation)
- Runtime files such as `auth.json`, `history.jsonl`, `sessions/` are not managed here.
- `~/.codex/hooks.json` is runtime-managed: other tools add their hooks there. Dotfiles only ensures referenced scripts under `~/.codex/hooks/` exist and removes the hooks that `requirements.toml` now runs, plus hooks whose script is gone (the old zombie-kill SessionStart hook, which failed on every start once `~/.claude/skills/claude-zombie-kill` was removed).
- Codex writes hook trust (`/hooks` → trust) as `[hooks.state."<key>"] trusted_hash` into `~/.codex/config.toml`, and skips every untrusted hook without an error. Activation carries those `trusted_hash` lines over into the regenerated file (`lib/carry-codex-trust.sh`), so the hooks in `hooks.json` (and, outside macOS, the guards) stay on after `nix run .#update`. Folder trust (`[projects."<path>"] trust_level`, the "Do you trust this folder?" answer) is carried the same way, unless `config.local.toml` already declares that project. `enabled = false` is not carried, so a hook turned off by hand comes back on. A user hook whose command or position changes has to be trusted again in `/hooks`.

## Migration behavior

On first activation:

1. Existing `~/.codex/config.toml` is backed up.
2. `projects` / `mcp_servers` sections are extracted to `~/.codex/config.local.toml`.
3. New `~/.codex/config.toml` is generated from base + local.

## Reducing approval prompts

- `trust_level = "trusted"` only marks a project as trusted. It does not disable approvals by itself.
- Prompt frequency is mainly controlled by:
  - `approval_policy`
  - the permissions profile (`default_permissions`)
  - `~/.codex/rules/default.rules` entries with `decision = "prompt"`
- In this dotfiles baseline, these values are set for low-friction project work:
  - `approval_policy = "never"`
  - `default_permissions = "dotfiles"`: workspace-write (`extends = ":workspace"`) plus the limits of Claude Code's sandbox. Credentials (`~/.ssh`, `~/.aws`, `~/.gnupg`, `~/.agent-vault`, `.env` variants) are unreadable, guard and hook paths are read-only, and network goes through Codex's managed proxy with the same domain allowlist as `claude-code/settings.json` (`tests/codex-permissions.test.sh` keeps them equal). `~/.config/gh` stays readable because git / gh in Codex authenticate with it.
- Filesystem globs only take `"deny"`; use exact paths or `:workspace_roots` subpaths for `"read"` / `"write"`. Unix socket paths must be absolute (`~` stops the network proxy from starting).
- Check the profile without a model call: `CODEX_HOME=<dir with config.toml> codex sandbox -- <command>`.
- High-risk commands aligned with `claude-code/settings.json` deny/guard policy are mapped to `decision = "forbidden"` instead of `decision = "prompt"` so they are rejected without asking.
- Avoid `sandbox_mode = "danger-full-access"` as a shared default. Use it only per-invocation when an external sandbox already exists.
- Prefix rules are literal prefix matches. `["git", "push"]` does not match `git -C <path> push ...`.
- `~/.codex/rules/default.rules` is local-only (Codex appends approvals there). The shared rules live in `dotfiles.rules`, which activation overwrites each time.
- Prefix rules only match commands Codex can parse out of the shell script; scripts with `$()`, redirects or subshells are matched as a whole and slip past them. The PreToolUse guards cover that case.

## Hook troubleshooting

Codex reports PreToolUse/PostToolUse failures when `~/.codex/hooks.json` references scripts that do not exist under `~/.codex/hooks/`. Home Manager activation now symlinks the supported hook scripts from `codex/hooks/` without replacing `hooks.json`, so existing trusted hashes remain valid.

Codex hook outputs differ from Claude Code:

- PreToolUse accepts `permissionDecision: "deny"` (with a non-empty reason) but treats `"ask"` as unsupported and lets the command run. Guards therefore deny and leave the command to a human.
- PostToolUse cannot rewrite shell output (`updatedToolOutput` is rejected). `decision: "block"` replaces the result the model sees with `reason`, so `posttool-secret-mask.sh` puts the redacted output there.
- The Bash `tool_response` is the whole output as one string, not `{stdout, stderr}`.

Some lifecycle hooks are intentionally no-op placeholders until Codex-specific behavior is defined. They exist to keep stale runtime hook references from failing.
