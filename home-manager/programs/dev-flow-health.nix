{
  config,
  lib,
  pkgs,
  ...
}:
let
  home = config.home.homeDirectory;
  repo = "${home}/ghq/github.com/it-all-playpark/claude-plugins";
  journal = "${home}/.claude/journal";
  launcher = ../home/file/dev-flow-health/dev-flow-health.sh;
  # daily.sh は jq・git・gh を bare 名で、new / regressed の日は claude -p を呼ぶ。
  # claude は ~/.claude/bin（agent-vault 経由の wrapper）か ~/.local/bin、ほかは nix の profile にある
  path = lib.concatStringsSep ":" [
    "${home}/.claude/bin"
    "${home}/.local/bin"
    "${home}/.local/share/mise/shims"
    "${home}/.nix-profile/bin"
    "/etc/profiles/per-user/${config.home.username}/bin"
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/opt/homebrew/bin"
    "/usr/local/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
  env = {
    HOME = home;
    PATH = path;
    DEV_FLOW_HEALTH_REPO = repo;
    AGENT_WIKI_DIR = "${home}/ghq/github.com/it-all-playpark/agent-wiki";
    CLAUDE_JOURNAL_DIR = journal;
  };
  # claude-plugins の install-schedule.sh が手で登録した plist。同じ job が 2 本走らないよう、apply のたびに外す
  legacyLabels = [
    "com.playpark.dev-flow-health"
    "com.playpark.dev-flow-health.watch-journal"
  ];
in
lib.mkIf pkgs.stdenv.isDarwin {
  # dev-flow-health（claude-plugins の dev-flow plugin）の日次ジョブと journal の即時トリガ。
  # dev-flow を複数の Mac で回すので、どの Mac にも同じ形で入れる。claude-plugins の checkout が無い Mac では
  # launcher が何もせずに終わる。ログの置き場は health-statusline が読む ~/.claude/logs/dev-flow-health*.log のまま
  launchd.agents.dev-flow-health-daily = {
    enable = true;
    config = {
      Label = "com.playpark.dev-flow-health.daily";
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${launcher}"
        "daily"
      ];
      EnvironmentVariables = env;
      StartCalendarInterval = [
        {
          Hour = 7;
          Minute = 0;
        }
      ];
      StandardOutPath = "${home}/.claude/logs/dev-flow-health.log";
      StandardErrorPath = "${home}/.claude/logs/dev-flow-health.err.log";
    };
  };

  launchd.agents.dev-flow-health-journal = {
    enable = true;
    config = {
      Label = "com.playpark.dev-flow-health.journal";
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${launcher}"
        "watch"
      ];
      EnvironmentVariables = env;
      WatchPaths = [ journal ];
      StandardOutPath = "${home}/.claude/logs/dev-flow-health.watch-journal.log";
      StandardErrorPath = "${home}/.claude/logs/dev-flow-health.watch-journal.err.log";
    };
  };

  home.activation.devFlowHealthLegacyAgents = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
    for label in ${lib.concatStringsSep " " legacyLabels}; do
      plist="${home}/Library/LaunchAgents/$label.plist"
      if [ -f "$plist" ] || /bin/launchctl print "gui/$(/usr/bin/id -u)/$label" >/dev/null 2>&1; then
        run /bin/launchctl bootout "gui/$(/usr/bin/id -u)/$label" 2>/dev/null || true
        run rm -f "$plist"
        echo "dev-flow-health: removed legacy launchd agent $label"
      fi
    done
    run mkdir -p "${home}/.claude/logs" "${journal}"
  '';
}
