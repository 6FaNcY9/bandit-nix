# Vicinae launcher (Super+Ctrl+D, kept to compare with the rofi launcher on Super+D). The Stylix target (autoEnable) writes the
# "stylix" theme; only its base0D accent becomes the vino focus colour (config.look).
# Selection stays base02 like the rofi menus (focus fill would hide base05 text).
{
  config,
  lib,
  ...
}: {
  programs.vicinae = {
    enable = true;
    # `vicinae server` as a user service; `vicinae toggle` only talks to it.
    systemd.enable = true;
    themes.stylix.colors.core.accent = lib.mkForce config.look.focus;
  };
}
