# The owner's own settings and wallpapers (tools/schreibtisch): Nix gives the defaults and the palette, his file
# ~/.config/desktop/einstellungen.json wins, without a rebuild. Super+Komma opens the settings.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (import ../../../tools {inherit pkgs;}) einstellungen hintergrund;
  stand = "${config.xdg.stateHome}/desktop";
  c = config.look.text;
  hypr = config.wayland.windowManager.hyprland.settings.config;
  prozent = x: builtins.floor (x * 100 + 0.5);
  # minutes of the listener whose command names the word (idle-lock.nix)
  minuten = wort: (lib.findFirst (l: lib.hasInfix wort l.on-timeout) {timeout = 0;} config.services.hypridle.settings.listener).timeout / 60;

  # one default per setting in einstellungen.py; checks.test-schreibtisch compares the two lists
  standard = {
    "fenster.anordnung" = "auto"; # general.layout = dwindle
    "fenster.luecke" = hypr.general.gaps_in;
    "fenster.rand" = hypr.general.gaps_out;
    "fenster.allein" = false;
    "fenster.rahmen" = hypr.general.border_size;
    "fenster.ecken" = hypr.decoration.rounding;
    "fenster.abdunkeln" = hypr.decoration.dim_inactive;
    "fenster.dunkel" = prozent hypr.decoration.dim_strength;
    "fenster.hauptbreite" = prozent hypr.master.mfact;
    "fenster.spaltenbreite" = 50; # Hyprland's own default, as the ones below without `hypr`
    "fenster.bewegung" = hypr.animations.enabled;
    "leiste.anordnung" = true;
    "leiste.adresse" = true;
    "leiste.ports" = true;
    "leiste.git" = true;
    "leiste.bau" = true;
    "leiste.last" = true;
    "leiste.geraete" = true;
    "leiste.ki" = true;
    "maus.folgt" = true;
    "maus.tempo" = 0;
    "maus.natuerlich" = hypr.input.touchpad.natural_scroll;
    "maus.tippen" = hypr.input.touchpad.tap_to_click;
    "maus.schreibschutz" = hypr.input.touchpad.disable_while_typing;
    "maus.rand" = hypr.general.resize_on_border;
    "tasten.tempo" = 25;
    "tasten.warten" = 600;
    "tasten.ziffern" = false;
    "aussehen.hintergrund" = "netz";
    "aussehen.rastern" = true;
    "aussehen.schrift" = config.stylix.fonts.sizes.terminal;
    "strom.sperren" = minuten "hyprlock";
    "strom.dunkel" = minuten "dpms";
    "strom.schlafen" = minuten "suspend";
  };

  # The program with the owner's config when there is one, else with Home Manager's.
  mitEigener = name: programm: vorher:
    pkgs.writeShellScript "${name}-start" ''
      ${vorher}
      if [ -s "${stand}/${name}.conf" ]; then exec ${programm} -c "${stand}/${name}.conf"; fi
      exec ${programm}
    '';
in {
  home.file.".local/bin/einstellungen".source = lib.getExe einstellungen;
  home.file.".local/bin/hintergrund".source = lib.getExe hintergrund;
  home.file."Pictures/Hintergrund/.keep".text = "";

  xdg.configFile = {
    "desktop/standard.json".text = builtins.toJSON standard;
    "desktop/farben.json".text = builtins.toJSON (
      {
        name = config.lib.stylix.colors.scheme;
        hell = config.stylix.polarity == "light";
        akzent = config.look.focus;
      }
      // lib.genAttrs (map (i: "base0${i}") (lib.stringToCharacters "0123456789ABCDEF")) (slot: c.${slot})
    );
    # The small terminal of the settings: foot is there at once, kitty needs half a second.
    "desktop/foot.ini".text = ''
      font=${config.stylix.fonts.monospace.name}:size=${toString config.stylix.fonts.sizes.terminal}
      pad=6x6
      [colors-dark]
      background=${lib.removePrefix "#" c.base00}
      foreground=${lib.removePrefix "#" c.base05}
    '';
  };

  # The derived files anew, before systemd restarts hypridle with them: a rebuild may have changed a default or hypridle.conf. A mistake in the owner's file is
  # only told, it must not stop the activation.
  home.activation.schreibtisch = lib.hm.dag.entryBetween ["reloadSystemd"] ["linkGeneration"] ''
    run ${lib.getExe einstellungen} anwenden || true
  '';

  # font size; the file is always there, empty without a change
  programs.kitty.extraConfig = lib.mkOrder 2000 "include ${stand}/kitty.conf\n";

  systemd.user.services = {
    hyprpaper.Service.ExecStart = lib.mkForce "${mitEigener "hyprpaper" (lib.getExe pkgs.hyprpaper) "${pkgs.coreutils}/bin/timeout 30 ${lib.getExe hintergrund} vorbereiten"}";
    hypridle.Service.ExecStart = lib.mkForce "${mitEigener "hypridle" (lib.getExe pkgs.hypridle) ""}";
  };

  wayland.windowManager.hyprland.settings.window_rule = [
    {
      name = "schreibtisch";
      match.class = "^(schreibtisch)$";
      float = true;
      size = "monitor_w*0.5 monitor_h*0.5";
      center = true;
    }
  ];
}
