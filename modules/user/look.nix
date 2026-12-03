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
    '';
  };

  config.look = {
    focus = colors.withHashtag.${roles.focus or "base0C"};
    text = colors.withHashtag // lib.mapAttrs (_: c: "#${c}") textOnDark;
    inherit textOnDark;
  };
}
