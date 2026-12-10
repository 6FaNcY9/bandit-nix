# labdash on bandit-lab: the command for ssh, and optionally the dashboard on the physical screen.
#
# The Linux VT has no xterm mouse reporting, and gpm only helps programs linked against libgpm (Textual is not),
# so the screen runs kmscon (KMS terminal, mouse on by default since 9.3, forwards SGR mouse events) on one VT,
# with labdash as its only program, dropped to a normal user. No login prompt, no shell on that VT.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.labdash;
  user = config.users.users.${cfg.console.user};
  # labdash quits on q; kmscon then ends and systemd starts it again.
  # setpriv --reset-env sets HOME/USER from passwd; PATH gets the NixOS tools (systemctl, tailscale, nvidia-smi).
  run = pkgs.writeShellScript "labdash-console" ''
    exec ${pkgs.util-linux}/bin/setpriv --reuid=${cfg.console.user} --regid=${user.group} --init-groups --reset-env \
      ${pkgs.coreutils}/bin/env TERM=xterm-256color PATH=/run/wrappers/bin:/run/current-system/sw/bin ${lib.getExe cfg.package}
  '';
in {
  options.services.labdash = {
    enable = lib.mkEnableOption "the labdash command (read-only lab dashboard)";
    package = lib.mkOption {
      type = lib.types.package;
      description = "labdash package, built from ./package.nix by default.nix";
    };
    console = {
      enable = lib.mkEnableOption "labdash on the physical screen via kmscon (mouse works there)";
      tty = lib.mkOption {
        type = lib.types.str;
        default = "tty1";
        description = "VT that shows labdash instead of a login prompt; the other VTs keep their getty.";
      };
      user = lib.mkOption {
        type = lib.types.str;
        default = "vino";
        description = "User labdash runs as (needs to read the journal: wheel or systemd-journal).";
      };
      xkbLayout = lib.mkOption {
        type = lib.types.str;
        default = "de";
        description = "Keyboard layout inside kmscon (the VT uses de-latin1-nodeadkeys).";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {environment.systemPackages = [cfg.package];}
    (lib.mkIf cfg.console.enable {
      fonts.packages = [pkgs.nerd-fonts._0xproto];
      systemd.services."labdash-console" = {
        description = "labdash on ${cfg.console.tty} (kmscon)";
        after = ["systemd-user-sessions.service" "getty-pre.target"];
        conflicts = ["getty@${cfg.console.tty}.service" "autovt@${cfg.console.tty}.service"];
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          # kmscon needs root for DRM and input devices; labdash itself runs as the user (see run).
          ExecStart = lib.concatStringsSep " " [
            (lib.getExe pkgs.kmscon)
            "--vt=${cfg.console.tty}"
            "--no-switchvt"
            "--mouse"
            "--font-name='0xProto Nerd Font Mono'"
            "--xkb-layout=${cfg.console.xkbLayout}"
            "--login"
            "--"
            "${run}"
          ];
          Restart = "always";
          RestartSec = 2;
        };
        restartIfChanged = false; # do not kill the screen in the middle of a switch
      };
    })
  ]);
}
