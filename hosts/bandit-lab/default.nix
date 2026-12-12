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
      ./services/wohnung
      ./services/mail-archiv
      "${craft}/ollama"
      "${craft}/llamacpp"
      inputs.bandit-cluster.nixosModules.master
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
      # Sideloading is on hold (cable/hardware issues) — services/anisette stays
      # in the repo but is not imported, so the service is not installed.
      {options.bandit-lab.minecraft.enable = lib.mkEnableOption "the Minecraft stack (set by ./minecraft.nix)";}
    ]
    ++ lib.optional minecraft ./minecraft.nix;

  networking.hostName = "bandit-lab";

  # The lab's workloads (Docker, Traefik, PostgreSQL, Vaultwarden) use no
  # unprivileged eBPF; disable it. bpf_jit_harden stays off pending testing.
  boot.kernel.sysctl."kernel.unprivileged_bpf_disabled" = 1;

  # The kernel OOM killer acted too late (2026-12-04 01:01-01:23: swap full, box hung, reboot).
  # earlyoom kills first: only when free RAM <= 5 % and free swap <= 10 %, hand-started
  # inference before anything else, never the game, database or remote-access processes.
  # systemd-oomd watches no slice here (it did nothing that night); off, so one killer decides.
  systemd.oomd.enable = false;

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
  # The same stick on albert: llama-server for the bnet router (services/bnet, /v1); quiet while albert runs Windows.
  bandit-lab.inferenceHosts.albert-live.enable = true;

  users.users.${repoConfig.workstation.username}.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHOfT8hlUovvRJtHh5YKJzBhHZSK05WLGERQIq0H7GDt vino@bandit-homelab"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICJrs3e5pVxii8m//+jkERrWMM02MdfCisnPE+BLZvUx phone@bandit-lab"
    # Owner phone (Termux); the same key opens the laptop (modules/desktop/phone-link.nix).
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBtD+QBx9uxrRUIc03jxejS62Mdhl2kgz4mRbkPyeq8S phone@pong"
    # Owner station slayerpc, Windows account vino; the same key opens the laptop (phone-link.nix), bound to its tailnet IPs
    # (.99 = node slayerpc-1 after a re-login, 2026-12-11).
    ''from="100.76.40.98,100.76.40.99" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJW6a1Ku+KiolefVmYbJPYYin0wQBul7waOi6rxnf9HW vino@SlayerPC''
  ];

  system.stateVersion = "25.11";
}
