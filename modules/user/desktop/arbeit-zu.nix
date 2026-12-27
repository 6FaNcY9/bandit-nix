# Closes sessions that are done for 15 minutes and have nothing left to do (tools/arbeit, `arbeit _auto_zu`;
# spec docs/specs/2026-12-18-werkbank-arbeit-design.md). Other minutes or "aus": ~/.config/arbeit/auto-zu.
# What stays open and why: `arbeit _auto_zu --probe`. What it closed: ~/.local/state/arbeit/protokoll.
{config, ...}: {
  systemd.user.services.arbeit-zu = {
    Unit.Description = "arbeit: close sessions that are done";
    Service = {
      Type = "oneshot";
      ExecStart = "${config.home.file.".local/bin/arbeit".source} _auto_zu";
      LogLevelMax = "notice"; # not three lines in the journal every minute
      SyslogLevel = "notice"; # but what arbeit itself says
      TimeoutStartSec = 50; # oneshot has no limit of its own; a run that hangs would stop the timer
      Nice = 10;
    };
  };
  # Every minute, because the list counts down in minutes.
  systemd.user.timers.arbeit-zu = {
    Unit.Description = "arbeit: close sessions that are done, every minute";
    Timer = {
      OnCalendar = "minutely";
      AccuracySec = "10s";
    };
    Install.WantedBy = ["timers.target"];
  };
}
