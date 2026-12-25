# Checks of the desktop's arrangements (modules/user/desktop/hyprland/kacheln.lua) and of the owner's settings and
# wallpapers (tools/schreibtisch), with invented programs. tools/desktop-probe runs them in a real Hyprland.
{
  pkgs,
  hm, # the laptop's Home Manager config
}: {
  test-kacheln = pkgs.runCommand "test-kacheln" {nativeBuildInputs = [pkgs.lua5_5];} ''
    export XDG_RUNTIME_DIR=$TMPDIR
    lua ${../tools/kacheln.test.lua} ${../modules/user/desktop/hyprland/kacheln.lua}
    # the generated config as a whole: it must at least be Lua
    luac -p ${hm.xdg.configFile."hypr/hyprland.lua".source}
    touch "$out"
  '';

  test-schreibtisch = pkgs.runCommand "test-schreibtisch" {nativeBuildInputs = with pkgs; [python3 resvg bash coreutils];} ''
    export LC_ALL=C.UTF-8
    mkdir -p quelle/tools quelle/themes
    cp -r ${../tools/schreibtisch} quelle/tools/schreibtisch
    cp ${../tools/schreibtisch.test.py} quelle/tools/schreibtisch.test.py
    cp ${../themes/free-net.svg} quelle/themes/free-net.svg
    substituteInPlace quelle/tools/schreibtisch.test.py --replace-fail '/usr/bin/env bash' ${pkgs.runtimeShell}
    HOME=$TMPDIR python3 quelle/tools/schreibtisch.test.py

    # Nix gives a fitting default for every setting, and every pattern is a picture in the real palette
    export HOME=$TMPDIR/heim
    mkdir -p "$HOME/.config/desktop"
    cp ${hm.xdg.configFile."desktop/standard.json".source} "$HOME/.config/desktop/standard.json"
    cp ${hm.xdg.configFile."desktop/farben.json".source} "$HOME/.config/desktop/farben.json"
    ${hm.home.file.".local/bin/einstellungen".source} --pruefen
    for m in netz hoehen platine regel110 labyrinth glatt; do
      ${hm.home.file.".local/bin/einstellungen".source} setze aussehen.hintergrund "$m"
      ${hm.home.file.".local/bin/hintergrund".source} vorbereiten
      test -s "$(sed -n 's/^  path=//p' "$HOME/.local/state/desktop/hyprpaper.conf")"
    done
    touch "$out"
  '';
}
