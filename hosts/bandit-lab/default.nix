{
  lib,
  repoConfig,
  inputs,
  ...
}: let
  # Game and AI services from the bandit-craft input (github:6FaNcY9/bandit-craft), kept at their old
  # place in this list so the module order (and the system) did not change with the split.
  craft = "${inputs.bandit-craft}/hosts/bandit-lab/services";
  # Minecraft stack (Paper, Velocity, sandbox, bots, Discord admin bot) off since 2026-12-12, data packed by
  # tools/mc-archive.sh. Back on: restore the archive first (see that script's header), then set true.
  minecraft = false;
in {
  imports =
    [
      ./hardware.nix
      ./services/cockpit-theme
      ./wan.nix
      ./services/webhost
      ./services/traefik
      ./services/tailnet-https.nix
      ./services/comfyui
      ./services/lab-audit
      ./services/mrija-archive
      ./services/mrija-watch
      ./services/monitoring
      ./services/beszel
      ./services/vaultwarden
      ./services/memory
      ./services/musik
      ./services/musik-suche
      ./services/searxng
      ./services/bsearch-web
      ./services/lagebericht
      ./services/labdash
      ./services/platz
      ./services/daten
      ./services/samples
      ./services/sounds-share
      ./services/dns
      ./services/bnet
      ./services/artex
      ./services/ntfy
      ./services/guest-box
      ./services/werbung-watch
      ./services/angie-watch
      ./services/mail-archiv
      ./services/firma
      "${craft}/ollama"
      "${craft}/llamacpp"
      inputs.bandit-cluster.nixosModules.master
      inputs.bandit-cluster.nixosModules.qwen4-server
      ./power.nix
      ./services/aiia
      ./services/aiia-create
      ./services/auto-rebuild
      ./lab-admin.nix
      ./services/crowdsec
      ./services/health-check
      ./services/backup
      ./services/remote-desktop
      ./services/bugbounty
      ./services/schlange
      # Sideloading is on hold (cable/hardware issues) — services/anisette stays
      # in the repo but is not imported, so the service is not installed.
      {options.bandit-lab.minecraft.enable = lib.mkEnableOption "the Minecraft stack (set by ./minecraft.nix)";}
    ]
    ++ lib.optional minecraft ./minecraft.nix;

  networking.hostName = "bandit-lab";

  # The lab's workloads (Docker, Traefik, PostgreSQL, Vaultwarden) use no
  # unprivileged eBPF; disable it. bpf_jit_harden stays off pending testing.
  boot.kernel.sysctl."kernel.unprivileged_bpf_disabled" = 1;

  # Lets the lab build aarch64 closures, e.g. the bandit-pi SD image (packages.bandit-pi-sd).
  boot.binfmt.emulatedSystems = ["aarch64-linux"];

  # The kernel OOM killer acted too late (2026-12-04 01:01-01:23: swap full, box hung, reboot).
  # earlyoom kills first: only when free RAM <= 5 % and free swap <= 10 %, hand-started
  # inference before anything else, never the game, database or remote-access processes.
  # systemd-oomd watches no slice here (it did nothing that night); off, so one killer decides.
  systemd.oomd.enable = false;

  # Ollama's llama.cpp runner writes every request's timing to stderr, which the default journald
  # driver files at priority err (171k lines/24 h on 2026-12-18). Docker's rotated local driver keeps
  # it out of the journal; read it with `docker logs ollama`. The container is defined in bandit-craft.
  virtualisation.oci-containers.containers.ollama.log-driver = "local";

  services = {
    earlyoom = {
      enable = true;
      freeMemThreshold = 5;
      freeSwapThreshold = 10;
      extraArgs = [
        "--prefer"
        "^(qwen38|llama-server|ollama.*)$"
        "--avoid"
        "^(java|postgres|sshd|systemd|tailscaled)$"
      ];
    };

    # Stable server uplink: fail closed if the configured public resolvers
    # cannot use TLS. Tailscale's per-link split DNS is configured separately.
    resolved.settings.Resolve = {
      DNSOverTLS = lib.mkForce "true";
      # No LAN name-resolution protocols on a server (listened on every
      # interface: 5355 LLMNR, 5353 mDNS).
      LLMNR = "false";
      MulticastDNS = "false";
    };

    # Local recovery copies only; off-host backups still need a destination.
    # The native module retains the current and previous successful dump.
    postgresqlBackup = {
      enable = true;
      backupAll = true;
      # Blocky's query log is not worth keeping for the backups' retention time.
      pgdumpAllOptions = "--exclude-database=blocky";
      startAt = "*-*-* 03:15:00";
    };

    # Hardened defaults: longer escalating bans for repeat offenders.
    # The tailnet is exempt — Tailscale devices are already authenticated,
    # and a mistyped key there should never lock out the admin path.
    fail2ban = {
      enable = true;
      maxretry = 3;
      bantime = "1h";
      bantime-increment = {
        enable = true;
        maxtime = "1w";
        overalljails = true;
      };
      ignoreIP = ["100.64.0.0/10"];
    };

    openssh.settings = {
      # Only the vino account holds authorized keys; refuse everyone else
      # outright instead of relying on per-account key checks. root only from the
      # laptop's tailnet address, for the forced-command keys of lab-apply and lab-admin
      # (services/auto-rebuild; ci/local-privilege.nix keeps root address-bound).
      AllowUsers = [repoConfig.workstation.username "root@${repoConfig.lab.workstationTailscaleIp}"];
    };
  };

  # The metadata refresh failed ("PolicyKit daemon is not available") when it
  # fired while a switch had polkit stopped, and lab-update then rolled the whole
  # deploy back. Firmware on the lab is updated by hand, so the timer is not needed.
  systemd.timers.fwupd-refresh.enable = false;

  # Off-host restic backups to an S3 bucket (Oracle Cloud or Spaces) (docs/runbooks/backup-restore.md).
  # Needs the five restic-* keys in secrets/lab.yaml (tools/add-backup-secrets.sh) before deploy.
  bandit-lab.backups.enable = true;

  # The owner's gaming PCs serve llama-server when they are free (bandit-craft tools/slayer/README.md); each
  # tunnel makes it a loopback port here. Its user, mcagents, was retired on 2026-11-11 (tunnel kept for now).
  bandit-lab.slayerTunnel.enable = true;
  bandit-lab.inferenceHosts.albert = {
    enable = true;
    address = "100.98.68.118";
    user = "alber";
    hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINaR7hAH5s8eJlUaiDoSmqwkhNKvzyBMjVtgsgxx315v";
    localPort = 18082;
  };
  # The RAM live stick on slayer (bandit-cluster README); same tunnel key as slayer.
  bandit-lab.inferenceHosts.slayer-live.enable = true;
  # DHCP moved the stick (no router access, no reservation); check `ip -br -4 a` on the stick after each boot.
  bandit-lab.inferenceHosts.slayer-live.address = "192.168.0.218";
  # The same stick on albert: llama-server for the bnet router (services/bnet, /v1); quiet while albert runs Windows.
  bandit-lab.inferenceHosts.albert-live.enable = true;

  # Qwen4 on this card, port 8085, for LiteLLM on the laptop (modules/system/qwen4-proxy.nix). It starts for the
  # first request and ends after 5 idle minutes; meanwhile Ollama models run almost entirely on the CPU.
  bandit-lab.qwen4.enable = true;

  users.users.${repoConfig.workstation.username}.openssh.authorizedKeys.keys = import ./authorized-keys.nix;

  system.stateVersion = "25.11";
}
