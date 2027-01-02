# Homelab services for bandit-lab.
# Provides: server UI, PostgreSQL, Docker, Tailscale VPN, SMB storage.
# HTTP routing handled by Traefik (traefik.nix). TLS terminated by Cloudflare.
{
  config,
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  username = repoConfig.workstation.username;
  tailscaleRule = op: "-w ${op} nixos-fw -i enp44s0 -p udp --dport ${toString config.services.tailscale.port} -j nixos-fw-accept";
in {
  # bandit-lab: vino needs docker group for container management.
  # Keep server group scope tighter than the desktop laptop profile.
  users.users.${repoConfig.workstation.username}.extraGroups = lib.mkForce ["wheel" "networkmanager" "docker"];

  # ── Host paths ───────────────────────────────────────────────────────────
  systemd = {
    tmpfiles.rules = [
      # Root-owned: tmpfiles refuses to manage child dirs whose owner differs
      # from a non-root parent ("unsafe path transition"), which broke the
      # monitoring stack setup. Subdirs stay user-owned where declared.
      "d /srv/containers 0755 root root -"
      "d /srv/storage 0770 ${username} users -"
    ];

    # Cockpit is admin-only. Keep the systemd socket loopback-bound and access it via SSH/Tailscale tunnels.
    sockets.cockpit = {
      listenStreams = lib.mkForce [];
      socketConfig.ListenStream = lib.mkForce [
        ""
        "127.0.0.1:9090"
      ];
    };
    services = {
      # `tailscale set` only runs at activation, so a manual `tailscale set
      # --ssh` (or the admin console) would silently re-enable Tailscale SSH,
      # which bypasses OpenSSH, fail2ban and the firewall. Re-assert hourly.
      tailscaled-set.startAt = "hourly";
    };
  };

  # ── Server GUI ───────────────────────────────────────────────────────────
  services = {
    cockpit = {
      enable = true;
      allowed-origins = [
        "https://localhost:9090"
        "https://127.0.0.1:9090"
      ];
      openFirewall = false;
      plugins = with pkgs; [
        cockpit-files
      ];
    };

    # ── VPN ────────────────────────────────────────────────────────────────
    tailscale = {
      enable = true;
      # Use the hardened OpenSSH service over tailscale0. Tailscale SSH
      # intercepts port 22 and can lock out key-based access when its ACL
      # does not include an SSH rule.
      extraSetFlags = ["--ssh=false"];
    };

    # ── File storage ───────────────────────────────────────────────────────
    samba = {
      enable = true;
      openFirewall = false;
      # SMB is reached over the tailnet by address, so the NetBIOS name
      # service (UDP 137/138, LAN broadcast discovery) is not needed.
      nmbd.enable = false;
      settings = {
        global = {
          security = "user";
          "server string" = "bandit-lab";
          "map to guest" = "Bad User";
          # Legacy SMB1 has known remote-code-execution history; every
          # supported client speaks SMB2+.
          "server min protocol" = "SMB2";
          # Unsigned sessions can be relayed or altered by another tailnet peer;
          # every SMB2+ client can sign.
          "server signing" = "mandatory";
          # Defense in depth behind the per-interface firewall: only loopback
          # and the tailnet (IPv4 and IPv6) may talk SMB. `hosts deny = ALL`,
          # not 0.0.0.0/0, which would leave every IPv6 client unmatched.
          "hosts allow" = "127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48";
          "hosts deny" = "ALL";
        };
        storage = {
          path = "/srv/storage";
          browseable = "yes";
          writable = "yes";
          "valid users" = username;
          "create mask" = "0660";
          "directory mask" = "0770";
        };
      };
    };

    # ── PostgreSQL ─────────────────────────────────────────────────────────
    postgresql = {
      enable = true;
      package = pkgs.postgresql_16;
      # NixOS defaults to Unix-socket access unless enableTCPIP is set.
      settings = {
        max_connections = 100;
        # The host has 64 GiB but Postgres shares it with Minecraft (12 GiB cap)
        # and Docker. Observed 2026-10-06 (before Wazuh was retired): about
        # 20 GiB used, about 43 GiB available, mostly page
        # cache shared by everything. effective_cache_size is only a planner
        # hint for how much of the data the OS cache can hold, so size it to a
        # realistic share, not to total RAM.
        shared_buffers = "2GB";
        effective_cache_size = "16GB";
        work_mem = "32MB";
      };
    };
  };

  # A glibc bump leaves databases with an outdated collation version, and the next CREATE DATABASE
  # (ensureDatabases in postgresql-setup) then fails activation, because its template is outdated. Refresh
  # the template first; never fail here. Only the template: the stamp of a database with data says that its
  # text indexes were built with this glibc, so it is renewed by hand, after a backup and in this order:
  # REINDEX DATABASE <db>; ALTER DATABASE <db> REFRESH COLLATION VERSION. Until then Postgres warns on connect.
  # Its own unit, not a preStart of postgresql-setup: a changed setup unit restarts Postgres on switch
  # (postgresql.target requires it, postgresql.service is partOf the target). partOf reruns it with Postgres.
  systemd.services.postgresql-collation-refresh = {
    description = "Refresh the outdated collation version of the PostgreSQL template";
    after = ["postgresql.service"];
    before = ["postgresql-setup.service"];
    wantedBy = ["postgresql-setup.service"];
    partOf = ["postgresql.service"];
    path = [config.services.postgresql.package];
    environment.PGPORT = toString config.services.postgresql.settings.port;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "postgres";
    };
    script = ''
      psql -d postgres -q -v ON_ERROR_STOP=1 <<'SQL' || echo "warning: collation version refresh failed; run ALTER DATABASE template1 REFRESH COLLATION VERSION by hand" >&2
      SELECT format('ALTER DATABASE %I REFRESH COLLATION VERSION', datname) FROM pg_database
      WHERE datname = 'template1' AND datcollversion <> pg_database_collation_actual_version(oid) \gexec
      SQL
    '';
  };

  # SMB is reachable over the tailnet only (decision D5, 2026-10-06): not on the
  # home Wi-Fi/LAN uplinks. WS-Discovery and NetBIOS are off because they only
  # advertise to the LAN; mount the share by tailnet address.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [139 445];

  # Tailscale direct connections: without an open UDP port the lab is reachable directly only by hole
  # punching, which needs a working DERP relay; when that failed, slayerpc lost the lab (2026-11-16).
  # WireGuard drops every packet without a valid key. Only on the uplink, never on the guests' ve-* links.
  networking.firewall.extraCommands = "iptables ${tailscaleRule "-A"}\nip6tables ${tailscaleRule "-A"}";
  networking.firewall.extraStopCommands = "iptables ${tailscaleRule "-D"} || true\nip6tables ${tailscaleRule "-D"} || true";

  # ── Docker ────────────────────────────────────────────────────────────────
  # Container list for read-only checks: cat /run/lab-status/container.txt
  systemd.services.lab-status = {
    description = "Write the container list to /run/lab-status";
    startAt = "*:0/5";
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "1min";
      RuntimeDirectory = "lab-status";
      RuntimeDirectoryPreserve = true;
      ExecStart = pkgs.writeShellScript "lab-status" ''
        set -eu
        PATH=${pkgs.coreutils}/bin
        {
          date '+as of %F %T'
          ${config.virtualisation.docker.package}/bin/docker ps -a --format 'docker {{.Names}} {{.Image}} {{.Status}}' || echo 'docker: no answer'
          ${pkgs.podman}/bin/podman ps -a --format 'podman {{.Names}} {{.Image}} {{.Status}}' || echo 'podman: no answer'
        } >/run/lab-status/container.txt.new
        mv /run/lab-status/container.txt.new /run/lab-status/container.txt
      '';
    };
  };

  # Every mcbots deploy leaves a 1.5 GB mcbots:<hash> image that prune keeps (tagged, not dangling).
  # Not `prune --all`: hand-built images (artex, aiia-ghost) would go too. rmi refuses images a
  # container still uses; mcbots reloads its own from the Nix store. Build cache only costs rebuild time.
  systemd.services.docker-prune.postStart = ''
    ${config.virtualisation.docker.package}/bin/docker images -q mcbots | sort -u | xargs -r ${config.virtualisation.docker.package}/bin/docker rmi 2>/dev/null || true
    ${config.virtualisation.docker.package}/bin/docker builder prune -f --filter until=168h
  '';
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
    autoPrune.enable = true;
    daemon.settings = {
      data-root = "/srv/containers/docker";
      log-driver = "local";
      live-restore = true;
      "icc" = false; # block inter-container comms by default
      "userland-proxy" = false; # use iptables hairpin NAT instead
    };
  };
  virtualisation.oci-containers.backend = "docker";

  environment.systemPackages = with pkgs; [
    cifs-utils
    docker-compose
    tailscale
  ];
}
