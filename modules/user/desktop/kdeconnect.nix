# KDE Connect: copy on one device, paste on the other (slayerpc, phone).
# Firewall: modules/desktop/kdeconnect.nix. Pair from the tray icon or
# `kdeconnect-app`; history stays with cliphist (Super+Shift+V).
{
  config,
  pkgs,
  ...
}: let
  imageFix = pkgs.writeShellApplication {
    name = "kdeconnect-image-fix";
    runtimeInputs = [pkgs.coreutils pkgs.wl-clipboard];
    text = builtins.readFile ../../../tools/kdeconnect-bild.sh;
  };

  slayerWatch = pkgs.writeShellScript "kdeconnect-slayer-watch" ''
    cli=${config.services.kdeconnect.package}/bin/kdeconnect-cli
    "$cli" -a --id-only | ${pkgs.gnugrep}/bin/grep -q e6a0cfb0275a4dc889e812fb2d63f480 && exit 0
    echo "SlayerPC not reachable, refreshing"
    exec "$cli" --refresh
  '';
in {
  services.kdeconnect = {
    enable = true;
    indicator = true;
  };

  systemd.user.services.kdeconnect-image-fix = {
    Unit = {
      Description = "KDE Connect: received clipboard images as image/png";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type text/uri-list --watch ${imageFix}/bin/kdeconnect-image-fix";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  # The link to slayerpc drops now and then; look every 2 minutes and search again.
  systemd.user.services.kdeconnect-slayer-watch = {
    Unit = {
      Description = "Reconnect KDE Connect to SlayerPC when it is not reachable";
      After = ["kdeconnect.service"];
    };
    Service = {
      Type = "oneshot";
      # kdeconnect-cli starts the daemon over D-Bus; before login there is no
      # display and it dumps core.
      ExecCondition = "${pkgs.systemd}/bin/systemctl --user --quiet is-active kdeconnect.service";
      ExecStart = slayerWatch;
    };
  };

  systemd.user.timers.kdeconnect-slayer-watch = {
    Unit.Description = "Check the KDE Connect link to SlayerPC every 2 minutes";
    Timer = {
      OnStartupSec = "1min";
      OnUnitActiveSec = "2min";
    };
    Install.WantedBy = ["timers.target"];
  };
}
