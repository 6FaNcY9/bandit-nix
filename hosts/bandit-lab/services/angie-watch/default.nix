# Angie's MacBook (tag:angie): when it comes online, run queued tasks and a
# read-only health check over ssh, and ntfy the owner only about problems.
# Queue a task (root): sudo install -m 0644 task.sh /var/lib/angie-watch/aufgaben/
# The Mac must trust /var/lib/angie-watch/id_ed25519.pub (generated on first run).
{pkgs, ...}: let
  haertung = import ../haertung.nix;
  watch = pkgs.callPackage ./package.nix {};
in {
  users.users.angie-watch = {
    isSystemUser = true;
    group = "angie-watch";
  };
  users.groups.angie-watch = {};

  # Parent first, so StateDirectory finds it with the right owner.
  systemd.tmpfiles.rules = [
    "d /var/lib/angie-watch 0751 angie-watch angie-watch -"
    "d /var/lib/angie-watch/aufgaben 0750 angie-watch angie-watch -"
  ];

  systemd.services.angie-watch = {
    description = "Angie's Mac: tasks and health check when it comes online";
    after = ["ntfy-seed.service" "tailscaled.service"];
    requires = ["ntfy-seed.service"];
    serviceConfig =
      haertung.nurEigenes
      // {
        Type = "oneshot";
        User = "angie-watch";
        Group = "angie-watch";
        StateDirectory = "angie-watch";
        StateDirectoryMode = "0751";
        EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
        Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
        ExecStart = "${watch}/bin/angie-watch";
        TimeoutStartSec = "10min";
      };
  };

  systemd.timers.angie-watch = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "1min";
    };
  };
}
