# Lan Mouse: move one mouse + keyboard across the screen edge between this
# laptop and slayerpc (Windows side: ~/slayer-ssd/lanmouse/install.ps1;
# firewall: modules/desktop/lan-mouse.nix). Encrypted (DTLS), tailnet only.
# GUI: `lan-mouse` (attaches to the running daemon). No shared clipboard.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # Where slayerpc's screen stands, seen from the laptop: left | right | top | bottom.
  slayerSide = "right";

  seed = (pkgs.formats.toml {}).generate "lan-mouse.toml" {
    # layer-shell breaks under Hyprland 0.57 ("compositor released mouse");
    # the input-capture portal works since 2026-12-14 (portal permission granted once).
    capture_backend = "input-capture-portal";
    port = 4242;
    clients = [
      {
        hostname = "slayerpc";
        ips = ["100.76.40.99"];
        position = slayerSide;
        activate_on_startup = true;
      }
    ];
  };
in {
  home.packages = [pkgs.lan-mouse];

  # Written once, not linked from the store: lan-mouse saves authorized
  # fingerprints and GUI changes back into this file. Delete it to re-seed.
  home.activation.lanMouseConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
    f=${config.xdg.configHome}/lan-mouse/config.toml
    if [ ! -e "$f" ]; then
      run mkdir -p "$(dirname "$f")"
      run install -m 644 ${seed} "$f"
    fi
  '';

  systemd.user.services.lan-mouse = {
    Unit = {
      Description = "Lan Mouse (shared mouse + keyboard with slayerpc)";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${pkgs.lan-mouse}/bin/lan-mouse daemon";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
