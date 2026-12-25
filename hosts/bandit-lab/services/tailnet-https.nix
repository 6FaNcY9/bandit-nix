{
  config,
  pkgs,
  repoConfig,
  ...
}: let
  # Service names live under the tailnet suffix, not under the host name.
  tailnet = pkgs.lib.removePrefix "bandit-lab." repoConfig.lab.tailnetFqdn;
  # Feishin web loads settings.js (absent upstream, so a 404): preset and lock our Navidrome,
  # so nobody has to type the server URL (owner 2026-12-11).
  musikApp = pkgs.runCommand "feishin-web-bandit" {} ''
    cp -r ${pkgs.feishin.override {webVersion = true;}}/. $out
    chmod u+w $out
    cat > $out/settings.js <<'EOF'
    window.SERVER_URL = "https://musik.${tailnet}";
    window.SERVER_NAME = "Bandit Musik";
    window.SERVER_TYPE = "navidrome";
    window.SERVER_LOCK = true;
    EOF
  '';
  # Lab web UIs as named Tailscale Services: https://<name>.<tailnet>.ts.net.
  # Services show up in the admin console, the name needs no port, and the
  # tag-based host (bandit-lab carries tag:lab, services use tag:lab-svc) is
  # decided by the tailnet policy. Nothing is opened in the host firewall.
  # The services must be defined in the admin console first (see
  # docs/runbooks/tailnet-services.md). bandit-craft's per-port serves (map
  # 8443, mcbots 8445/8446) and ntfy 8447 are separate and untouched: this unit
  # only ever calls `serve --service` / `serve clear svc:<name>`.
  services = {
    grafana = "http://127.0.0.1:3000";
    beszel = "http://127.0.0.1:8090";
    cockpit = "https+insecure://127.0.0.1:9090"; # self-signed cert on loopback
    comfyui = "http://127.0.0.1:8188"; # services/comfyui, Jerry may reach this one (policy grant svc:comfyui)
    memory = "http://127.0.0.1:8766"; # services/memory: page at /, MCP at /mcp (no login of its own: the policy grant is the access control)
    memory-albert = "http://127.0.0.1:8768"; # services/memory: Albert's store, same front
    memory-firma = "http://127.0.0.1:8770"; # services/memory: shared company store, same front
    bnet = "http://127.0.0.1:47810"; # services/bnet: device list + Ollama routing (bearer token on top of the policy grant)
    musik = "http://127.0.0.1:4534"; # services/musik: Navidrome (own login)
    musik-app = "${musikApp}"; # Feishin web player (static files), talks to svc:musik from the browser
    daten = "http://127.0.0.1:8484"; # services/daten: Grist (no login of its own: the policy grant is the access control)
    samples = "http://127.0.0.1:8001"; # services/samples: Datasette, read-only (no login of its own: the policy grant is the access control)
  };
  serve = name: target: ''
    if ! timeout 30 tailscale serve --service=svc:${name} --https=443 ${target}; then
      echo "WARNING: could not advertise svc:${name} (${target}); define the service (tag:lab-svc, memory stores tag:lab-mem) in the Tailscale admin console and check that bandit-lab carries tag:lab, then restart lab-services" >&2
    fi
  '';
  # svc:memory is not advertised here while the stand-in serves the store (tools/gedaechtnis).
  pauseFlag = import ./memory/pause-flag.nix;
  advertise = name: target:
    if name == "memory"
    then ''
      if [ -e ${pauseFlag} ]; then
        timeout 30 tailscale serve clear svc:memory || true
      else
        ${serve name target}
      fi
    ''
    else serve name target;
in {
  # Cockpit checks the Origin header of its websocket: allow the service URL.
  services.cockpit.allowed-origins = ["https://cockpit.${tailnet}"];

  systemd.services.lab-services = {
    description = "Tailscale Services for the lab admin UIs (grafana, beszel, cockpit)";
    after = ["tailscaled.service"];
    wants = ["tailscaled.service"];
    wantedBy = ["multi-user.target"];
    path = [config.services.tailscale.package pkgs.coreutils];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "420s";
    };
    # Right after boot tailscaled is up but not logged in yet ("unexpected state: NoState"): every serve call
    # then fails and no service is advertised (2026-11-21). Wait until the node is running, at most 2 minutes.
    script =
      ''
        for _ in $(seq 60); do tailscale status > /dev/null 2>&1 && break; sleep 2; done
      ''
      + pkgs.lib.concatStrings (pkgs.lib.mapAttrsToList advertise services);
    preStop = pkgs.lib.concatMapStrings (name: "timeout 30 tailscale serve clear svc:${name} || true\n") (builtins.attrNames services);
  };

  # Stops the store `memory` and its Service while the flag exists, brings both back when it is gone (memory/pause.sh).
  # Here and not in services/memory because it shares the serve command above.
  systemd.paths.memory-pause = {
    description = "Watch for the pause flag of the shared memory";
    wantedBy = ["multi-user.target"];
    pathConfig.PathExists = pauseFlag;
  };
  systemd.services.memory-pause = {
    description = "Keep the shared memory stopped while the stand-in serves it";
    # After lab-services: its own svc:memory step must not run after the one here.
    after = ["tailscaled.service" "lab-services.service"];
    path = [config.services.tailscale.package config.systemd.package pkgs.coreutils];
    serviceConfig = {
      ExecStart = "${pkgs.writeShellScript "memory-pause" (builtins.readFile ./memory/pause.sh)} ${pauseFlag} ${pkgs.writeShellScript "memory-advertise" (serve "memory" services.memory)}";
      RuntimeDirectory = "memory-pause"; # holds `ready`; gone with the unit
      # Root for tailscaled's and systemd's sockets; the one capability is for the flag in vino's 0750 directory.
      CapabilityBoundingSet = ["CAP_DAC_READ_SEARCH"];
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictAddressFamilies = ["AF_UNIX"];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service"];
    };
  };
}
