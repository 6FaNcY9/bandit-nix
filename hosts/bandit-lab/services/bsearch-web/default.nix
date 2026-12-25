# The owner's search page for phone and laptop, also while the laptop is off:
# https://<tailnetFqdn>:8448, fast search only (SearXNG on this host, no model: CPU heat).
# Access: tailscale serve is tailnet only, but other people's devices are in the tailnet too, so the page itself
# answers the addresses in `clients` and nobody else (tailscale serve sets X-Forwarded-For, a client cannot).
# Privacy: search terms are not logged and touch no disk; answers live in /run and are dropped after a day.
# The code is the private repo bandit-search, which this public repo must not contain and the lab has no key for:
# the laptop copies it to `app` (bandit-search tools/lab-kopieren). Until then the unit stays inactive.
{
  config,
  pkgs,
  repoConfig,
  ...
}: let
  inherit (repoConfig.workstation) homeDirectory phoneTailscaleIp;
  app = "${homeDirectory}/.local/share/bsearch-web/app";
  port = 8899;
  servePort = 8448;
  # tailscale status --json; a new device needs both addresses here.
  clients = [
    repoConfig.lab.workstationTailscaleIp # bandit
    "fd7a:115c:a1e0::de3b:f71f"
    phoneTailscaleIp # pong
    "fd7a:115c:a1e0::233b:222a"
    "100.76.40.98" # slayerpc
    "fd7a:115c:a1e0::cd3b:2864"
  ];
in {
  systemd.services = {
    bsearch-web = {
      description = "Search page for the owner's devices (127.0.0.1:${toString port})";
      after = ["network.target" "searx.service"];
      wantedBy = ["multi-user.target"];
      unitConfig.ConditionPathExists = "${app}/bsearch-web";
      stopIfChanged = false; # a real restart keeps /run/bsearch-web, and with it the daily limits
      path = [pkgs.bash pkgs.curl pkgs.coreutils];
      environment = {
        HOME = "/run/bsearch-web";
        BSEARCH_SSH = "bash -c"; # the requests leave from this host, no ssh
        BSEARCH_WEB_PORT = toString port;
        BSEARCH_WEB_HOSTS = "${repoConfig.lab.tailnetFqdn}:${toString servePort}";
        BSEARCH_WEB_CLIENTS = toString clients;
      };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 -I -B /run/bsearch-app/bsearch-web";
        DynamicUser = true;
        RuntimeDirectory = "bsearch-web";
        RuntimeDirectoryMode = "0700";
        RuntimeDirectoryPreserve = "restart";
        BindReadOnlyPaths = "${app}:/run/bsearch-app";
        Restart = "on-failure";
        RestartSec = 5;
        MemoryMax = "512M";
        TasksMax = 64;
        # SearXNG on loopback is all it may talk to.
        IPAddressAllow = "localhost";
        IPAddressDeny = "any";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectHome = true;
        ProtectProc = "invisible";
        PrivateDevices = true;
        PrivateTmp = true;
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
        # No core dumps, also not from a forbidden system call: they would hold search terms.
        SystemCallErrorNumber = "EPERM";
        LimitCORE = 0;
        UMask = "0077";
      };
    };

    bsearch-web-https = {
      description = "Tailnet-only HTTPS for the search page";
      after = ["tailscaled.service"];
      wants = ["tailscaled.service"];
      wantedBy = ["multi-user.target"];
      path = [config.services.tailscale.package pkgs.coreutils];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = "180s";
      };
      # After boot tailscaled is up before it is logged in (see tailnet-https.nix): wait up to 2 minutes.
      script = ''
        for _ in $(seq 60); do tailscale status > /dev/null 2>&1 && break; sleep 2; done
        if ! timeout 30 tailscale serve --bg --https=${toString servePort} http://127.0.0.1:${toString port}; then
          echo "WARNING: could not publish the search page on tailnet HTTPS port ${toString servePort}; restart bsearch-web-https" >&2
        fi
      '';
      preStop = "timeout 30 tailscale serve --https=${toString servePort} off || true";
    };
  };
}
