# Theme roles the base16 slots cannot carry (lib/repository.nix lookRoles),
# picked by the active scheme's name so every look and specialisation agrees.
{
  config,
  lib,
  ...
}: let
  colors = config.lib.stylix.colors;
  roles = (import ../../lib/repository.nix {inherit lib;}).lookRoles.${colors.scheme} or {};
  textOnDark = roles.textOnDark or {};
in {
  options.look = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    description = ''
      focus: colour of focus, selection and active borders.
      text: the palette (with #) safe as text on base00/base01.
      textOnDark: the raw slot overrides behind `text` (for Stylix targets).
      focusText: the focus colour when it is used as text.
      rund: corner radius in px, the same for windows, menus, notifications and controls.
      selected: fill and text of a selected row; marker = draw a focus edge.
    '';
  };

  config.look = rec {
    focus = colors.withHashtag.${roles.focus or "base0C"};
    rund = 4;
    text = colors.withHashtag // lib.mapAttrs (_: c: "#${c}") textOnDark;
    inherit textOnDark;
    focusText = text.${roles.focus or "base0C"};
    selected = {
      fill = colors.withHashtag.${roles.selectedFill or roles.focus or "base0C"};
      text =
        colors.withHashtag.${
          if roles ? selectedFill
          then "base05"
          else "base00"
        };
      marker = roles ? selectedFill;
    };
  };
}
