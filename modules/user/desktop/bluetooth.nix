{pkgs, ...}: let
  # Live Bluetooth log; btmon runs through the cap_net_raw wrapper (modules/desktop/desktop.nix).
  btLog = pkgs.writeShellApplication {
    name = "bt-log";
    runtimeInputs = [pkgs.gawk]; # journalctl: the system one on PATH
    text = "BTMON=/run/wrappers/bin/btmon\n" + builtins.readFile ../../../tools/bt-log.sh;
  };

  # bluetui on top, the live log below: every action is visible while it runs.
  session = pkgs.writeText "bt-session" ''
    layout splits
    launch --title bluetui ${pkgs.bluetui}/bin/bluetui
    launch --location=hsplit --bias=45 --title bt-log ${btLog}/bin/bt-log
  '';

  # Waybar click target: focus the open window instead of starting a second one.
  btSicht = pkgs.writeShellApplication {
    name = "bt-sicht";
    runtimeInputs = [pkgs.jq pkgs.kitty pkgs.util-linux];
    text = ''
      addr=$( (hyprctl clients -j 2>/dev/null || echo '[]') | jq -r 'first(.[] | select(.class == "bluetui") | .address) // empty')
      if [ -n "$addr" ]; then
        hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
      else
        setsid -f kitty --class bluetui --session ${session} >/dev/null 2>&1
      fi
    '';
  };
in {
  home.packages = [btLog btSicht];
  programs.waybar.settings.bottomBar.bluetooth = {
    on-click = "${btSicht}/bin/bt-sicht";
    on-click-right = "${pkgs.blueman}/bin/blueman-manager"; # fallback GUI
  };
}
