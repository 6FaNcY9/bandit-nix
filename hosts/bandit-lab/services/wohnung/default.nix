# Flat alert for Isa (no AI): every 15 min wohnung.py reads the willhaben /
# ImmobilienScout24 Suchagent mails in the ik.me inbox, mails new listing links
# to the recipients in the sops secret wohnung-env (MAIL_USER, MAIL_PASS,
# MAIL_TO; the addresses live only there) and pushes a count to ntfy.
# Seen links: /var/lib/wohnung/seen.txt, last run: /var/lib/wohnung/status.
{
  config,
  pkgs,
  ...
}: {
  sops.secrets.wohnung-env = {};

  systemd.services.wohnung = {
    description = "Mail new flat listings from the Suchagent mails to Isa";
    after = ["ntfy-seed.service" "network-online.target"];
    requires = ["ntfy-seed.service"];
    wants = ["network-online.target"];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      StateDirectory = "wohnung";
      StateDirectoryMode = "0700";
      # "-": a missing secret is no unit error; wohnung.py reports it over ntfy
      EnvironmentFile = ["-${config.sops.secrets.wohnung-env.path}" "/var/lib/mcbots/ntfy/publisher.env"];
      Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./wohnung.py}";
      TimeoutStartSec = "5min";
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

  systemd.timers.wohnung = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "15min";
    };
  };
}
