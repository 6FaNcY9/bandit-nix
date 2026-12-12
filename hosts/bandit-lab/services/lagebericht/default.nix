# Daily lab digest at 07:30 (read only): lagebericht.py collects failed units,
# backup results, Grafana alerts, Prometheus down targets, tailscale devices and
# traffic, lets gemma4 (bnet router) phrase them in German and pushes text plus the
# plain problem list to ntfy ("Lab-Tagesbericht"). DRY_RUN=1 prints instead.
{
  config,
  pkgs,
  ...
}: let
  backupUnits = import ../monitoring/backup-units.nix config.bandit-lab.minecraft.enable ++ ["restic-backups-lab"];
in {
  systemd.services.lagebericht = {
    description = "Daily lab digest to ntfy";
    after = ["ntfy-seed.service" "bnet-router.service" "network-online.target"];
    wants = ["ntfy-seed.service"];
    path = [pkgs.systemd config.services.tailscale.package];
    environment = {
      BACKUP_UNITS = toString backupUnits;
      NTFY_URL = "http://127.0.0.1:2586";
      NTFY_TOPIC = "mcbots";
    };
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      User = "lagebericht";
      EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
      # systemd reads the root-owned secret and hands the dynamic user a private copy
      LoadCredential = ["grafana-password:${config.sops.secrets."grafana-admin-password".path}" "bnet-token:/etc/bnet/token"];
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./lagebericht.py}";
      TimeoutStartSec = "10min";
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectHome = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      RestrictRealtime = true;
      RestrictNamespaces = true;
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service" "~@privileged"];
      UMask = "0077";
    };
  };

  systemd.timers.lagebericht = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*-*-* 07:30";
      Persistent = true;
    };
  };
}
