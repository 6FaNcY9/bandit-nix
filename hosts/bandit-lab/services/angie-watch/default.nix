# Angie's MacBook (tag:angie): when it comes online, run queued tasks and a
# read-only health check over ssh, and ntfy the owner only about problems.
# Queue a task: put a POSIX sh script into /var/lib/angie-watch/aufgaben/ (group users).
# The Mac must trust /var/lib/angie-watch/id_ed25519.pub (generated on first run).
{pkgs, ...}: let
  watch = pkgs.callPackage ./package.nix {};
in {
  users.users.angie-watch = {
    isSystemUser = true;
    group = "angie-watch";
  };
  users.groups.angie-watch = {};

  # Parent first: if StateDirectory found it root-owned it would chown the
  # whole tree to angie-watch and take group users off aufgaben/.
  systemd.tmpfiles.rules = [
    "d /var/lib/angie-watch 0751 angie-watch angie-watch -"
    "d /var/lib/angie-watch/aufgaben 2770 angie-watch users -"
  ];

  systemd.services.angie-watch = {
    description = "Angie's Mac: tasks and health check when it comes online";
    after = ["ntfy-seed.service" "tailscaled.service"];
    requires = ["ntfy-seed.service"];
    serviceConfig = {
      Type = "oneshot";
      User = "angie-watch";
      Group = "angie-watch";
      StateDirectory = "angie-watch";
      StateDirectoryMode = "0751";
      EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
      Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
      ExecStart = "${watch}/bin/angie-watch";
      TimeoutStartSec = "10min";
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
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
