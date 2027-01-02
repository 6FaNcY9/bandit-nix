{lib}: let
  unfreePackageNames = [
    "cheatsheet.nvim"
    "nvidia-kernel-modules"
    "nvidia-persistenced"
    "nvidia-settings"
    "obsidian"
    "nvidia-x11"
    "copilot-language-server"
    "steam"
    "steam-original"
    "steam-unwrapped"
    "steam-run"
    # Vendored in pkgs/anisette-v3-server; upstream ships no LICENSE file.
    "anisette-v3-server"
    # bandit-lab's bugbounty specialisation (hosts/bandit-lab/services/bugbounty)
    "burpsuite"
    "caido-cli"
  ];
  # names: the unfree packages to allow. Also used by modules/system/core.nix with the host's own list.
  unfreePredicate = names: pkg: let
    name = lib.getName pkg;
  in
    builtins.elem name names
    # The NVIDIA driver closure needs cuda_nvml_dev, whose package name is
    # versioned independently by nixpkgs.
    || lib.hasPrefix "cuda_" name;
in {
  system = "x86_64-linux";

  workstation = {
    username = "vino";
    homeDirectory = "/home/vino";
    repoPath = "/home/vino/src/bandit-nix";
    # Tailscale IP of the owner phone; the only peer allowed to reach sshd on
    # `bandit` (modules/desktop/phone-link.nix).
    phoneTailscaleIp = "100.123.34.41";
  };

  # The owner phone (Nothing Phone (2), "pong") as a Home Manager host inside a
  # root chroot; see docs/specs/2026-11-16-phone-nix-host-design.md.
  phone = {
    system = "aarch64-linux";
    username = "vino";
    homeDirectory = "/home/vino";
    termuxHome = "/data/data/com.termux/files/home";
    repoPath = "/data/data/com.termux/files/home/src/bandit-nix";
  };

  lab = {
    # Tailscale IP of bandit-lab. Update after any Tailscale machine
    # re-enrollment or tailnet migration.
    tailscaleIp = "100.125.161.81";
    # Tailscale IP of the owner laptop `bandit`; BotGate (Minecraft Velocity
    # proxy) lets bot1..bot99 skip Mojang login from this address only.
    workstationTailscaleIp = "100.102.247.30";
    # MagicDNS name of bandit-lab and the HTTPS port `tailscale serve` uses for
    # the mcbots hub (remote workers; the dashboard is on 8445).
    tailnetFqdn = "bandit-lab.tail7facc9.ts.net";
    mcbotsWorkerServePort = 8446;
    # Private, link-local and CGNAT ranges a guest box (guest-box, mc-public) may never reach.
    privateRanges = ["10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "169.254.0.0/16" "100.64.0.0/10"];
  };

  # Peer backups: bandit and bandit-lab each run a restic REST server on their
  # own tailnet address and push to the other (docs/runbooks/backup-peer.md).
  backupPeer = {
    port = 8000;
    # restic forget policy shared by the Backblaze job and both peer repos.
    retention = [
      "--keep-daily 7"
      "--keep-weekly 5"
      "--keep-monthly 12"
      "--keep-yearly 2"
    ];
  };

  # Shared with the headless shell and editor modules.
  serverPalette = {
    base00 = "#111111";
    base01 = "#1b1d1e";
    base02 = "#2d2d2d";
    base03 = "#6c7070";
    base04 = "#a7a9a5";
    base05 = "#d8d8c8";
    base06 = "#eee8d5";
    base07 = "#fff8dc";
    base08 = "#f2777a";
    base09 = "#f99157";
    base0A = "#ffcc66";
    base0B = "#99cc99";
    base0C = "#66cccc";
    base0D = "#6699cc";
    base0E = "#cc99cc";
    base0F = "#d27b53";
  };

  workstationTheme = {
    name = "Gruvbox";
    colors = {
      canvas = "#282828";
      surface = "#3c3836";
      raised = "#504945";
      structure = "#665c54";
      shadow = "#7c6f64";
      foreground = "#ebdbb2";
      muted = "#bdae93";
      primary = "#fe8019";
      active = "#d65d0e";
      secondary = "#d3869b";
      critical = "#fb4934";
      success = "#b8bb26";
      info = "#83a598";
    };
    geometry = {
      unit = 4;
      radius = 8;
      divider = 1;
      focus = 2;
      structure = 3;
    };
    fonts = {
      shell.name = "Departure Mono";
      technical.name = "JetBrainsMono Nerd Font Mono";
      interface.name = "Noto Sans";
    };
    icons.name = "Papirus-Dark";
    cursor = {
      name = "Bibata-Modern-Ice";
      size = 20;
    };
  };

  inherit unfreePackageNames unfreePredicate;

  # Inspect-then-create Docker network as a oneshot systemd unit. A plain
  # `docker network create ... || true` would mask real daemon failures,
  # leaving dependent container units to fail later with an obscure
  # "network not found". Used for proxy/aiia on bandit-lab.
  mkDockerNetwork = pkgs: name: let
    script = pkgs.writeShellScript "ensure-${name}-network" ''
      set -euo pipefail
      if ! ${pkgs.docker}/bin/docker network inspect ${name} >/dev/null 2>&1; then
        ${pkgs.docker}/bin/docker network create ${name}
      fi
    '';
  in {
    description = "Create ${name} Docker network";
    after = ["docker.service"];
    requires = ["docker.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = script;
    };
  };

  allowUnfreePredicate = unfreePredicate unfreePackageNames;

  # Roles base16 cannot carry, keyed by a scheme's `scheme:` name and read by
  # modules/user/look.nix. Looks not listed focus on base0C and use their
  # accents as text unchanged (Grey Console's accents are tuned to 4.5:1).
  # Pipeline: focus is the green accent (base00 on it is 7.7:1, so rows fill with it).
  lookRoles."Pipeline".focus = "base0B";
  # The new desktop's palettes (plans 2026-12-24 and 2026-12-25), measured by ci/kontrast.py against this focus slot:
  # base00 on it is at least 6.3:1.
  lookRoles."Gruvbox".focus = "base09";
  lookRoles."Dracula".focus = "base0E";
  lookRoles."Catppuccin".focus = "base0E";
  lookRoles."Bernstein".focus = "base09";
  lookRoles."Nachtblau".focus = "base0E";
  lookRoles."Papier".focus = "base0C";

  lookRoles."Signature Dark" = {
    # Focus, selection, active border: the ochre accent.
    focus = "base0A";
    # Selected rows: base00 on ochre is 3.9:1, so rows fill with base02 under
    # base05 and keep a focus-coloured edge where the toolkit can draw one.
    selectedFill = "base02";
    # The scheme's accents are fill colours (2-4:1 on base00); as text on dark
    # (terminal ANSI, bar states) the brighter Gruvbox siblings stand in.
    textOnDark = {
      base03 = "928374";
      base08 = "fb4934";
      base09 = "fe8019";
      base0A = "d79921";
      base0B = "98971a";
      base0C = "689d6a";
      base0D = "83a598";
      base0E = "d3869b";
      # Delimiters in Neovim (mini.base16).
      base0F = "d65d0e";
    };
  };

  mkStylixTheme = pkgs: {
    enable = true;
    base16Scheme = ../themes/material-sand-dark.yaml;
    polarity = "dark";
    # Rendered from source at build time, like the rest of the system.
    image = pkgs.runCommandLocal "free-net-wallpaper.png" {} ''
      ${pkgs.resvg}/bin/resvg --skip-system-fonts --use-fonts-dir ${pkgs.nerd-fonts.jetbrains-mono}/share/fonts \
        --width 2256 ${../themes/free-net.svg} "$out"
    '';
    fonts = {
      # 0xProto everywhere: one face for all UI; the Mono variant gives every
      # Nerd Font icon the same width.
      monospace = {
        package = pkgs.nerd-fonts._0xproto;
        name = "0xProto Nerd Font Mono";
      };
      sansSerif = {
        package = pkgs.nerd-fonts._0xproto;
        name = "0xProto Nerd Font Mono";
      };
      serif = {
        package = pkgs.nerd-fonts._0xproto;
        name = "0xProto Nerd Font Mono";
      };
      sizes = {
        terminal = 16;
        applications = 16;
        # One size everywhere (owner wants it smaller than 18); 16 frees room on the
        # bars for agents, AI limit, target and DNS shield at 2256 px.
        desktop = 16;
        popups = 16;
      };
    };
    cursor = {
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Ice";
      size = 20;
    };
  };
}
