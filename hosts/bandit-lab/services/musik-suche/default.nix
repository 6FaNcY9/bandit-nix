# Weekly song suggestions (no audio, Deezer metadata only): musik_suche.py reads
# Likes + Empfehlungen from the Grist doc "Musik", scores ~200 candidates with
# gemma4 through the bnet router (PC llama-server or lab Ollama) and appends up to 60 rows
# to Empfehlungen. Grist API key: /var/lib/private/musik-suche/grist-key
# (DynamicUser state dir); without it the rows go to neu-<date>.tsv there.
# Manual run: systemctl start musik-suche.
{pkgs, ...}: let
  hardening = {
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
in {
  systemd.services.musik-suche = {
    description = "Find new song suggestions for Grist Musik";
    after = ["ntfy-seed.service" "grist-core.service" "bnet-router.service" "network-online.target"];
    wants = ["ntfy-seed.service" "network-online.target"];
    serviceConfig =
      hardening
      // {
        Type = "oneshot";
        DynamicUser = true;
        User = "musik-suche";
        StateDirectory = "musik-suche";
        StateDirectoryMode = "0700";
        EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
        Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
        LoadCredential = "bnet-token:/etc/bnet/token";
        ExecStart = "${pkgs.python3}/bin/python3 -I ${./musik_suche.py}";
        TimeoutStartSec = "3h";
      };
  };

  systemd.timers.musik-suche = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "Sun 03:00";
      Persistent = true;
    };
  };
}
