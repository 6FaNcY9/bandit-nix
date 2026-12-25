# Claude Code in the colours of the desktop: the custom theme `farbe` (settings.json: "theme": "custom:farbe", set by
# claude-standard/sync.sh). Claude Code watches the folder, so `farbe` recolours running sessions too.
# Only documented tokens (https://code.claude.com/docs/en/terminal-config); an unknown one is ignored without a word.
# Same meaning as on the rest of the desktop: red = error, yellow = needs attention, the focus colour = active.
{
  config,
  lib,
  ...
}: let
  roh = config.lib.stylix.colors;
  c = roh.withHashtag;
  inherit (config.look) focus;
  kanal = hex: i: lib.fromHexString (builtins.substring (1 + 2 * i) 2 hex);
  # misch A B P: P percent of A on B
  misch = a: b: p: let
    k = i: lib.fixedWidthString 2 "0" (lib.toHexString ((kanal a i * p + kanal b i * (100 - p)) / 100));
  in "#${k 0}${k 1}${k 2}";
  hell = a: misch a c.base07 60; # the lighter partner in the spinner's gradient
  grund = a: p: misch a c.base00 p; # a tint of the ground, for areas behind text
  indigo = misch c.base0D c.base0E 50;
in {
  # ~/.claude is a link to this folder; Home Manager cannot write through a link it does not own.
  xdg.dataFile."claude/themes/farbe.json".text = builtins.toJSON {
    name = "Desktop (${roh.scheme})";
    base = config.stylix.polarity;
    overrides =
      {
        claude = focus;
        claudeShimmer = hell focus;
        text = c.base05;
        inverseText = c.base00;
        inactive = c.base03;
        inactiveShimmer = c.base05;
        subtle = grund c.base03 60;
        suggestion = c.base0D;
        permission = c.base0A;
        permissionShimmer = hell c.base0A;
        remember = c.base0C;

        success = c.base0B;
        error = c.base08;
        warning = c.base0A;
        warningShimmer = hell c.base0A;
        merged = c.base0E;

        promptBorder = focus;
        promptBorderShimmer = hell focus;
        planMode = c.base0D;
        autoAccept = c.base0E;
        bashBorder = c.base0B;
        ide = c.base0D;
        fastMode = c.base0F;
        fastModeShimmer = hell c.base0F;
        effortUltra = c.base0E;

        diffAdded = grund c.base0B 18;
        diffRemoved = grund c.base08 18;
        diffAddedDimmed = grund c.base0B 9;
        diffRemovedDimmed = grund c.base08 9;
        diffAddedWord = grund c.base0B 34;
        diffRemovedWord = grund c.base08 34;

        userMessageBackground = c.base01;
        userMessageBackgroundHover = c.base02;
        bashMessageBackgroundColor = c.base01;
        memoryBackgroundColor = c.base01;
        selectionBg = c.base02;
        composerSidebarBackground = c.base01;

        rate_limit_fill = focus;
        rate_limit_empty = c.base02;
        briefLabelYou = c.base0D;
        briefLabelClaude = focus;
      }
      // lib.mapAttrs' (n: lib.nameValuePair "${n}_FOR_SUBAGENTS_ONLY") {
        red = c.base08;
        orange = c.base09;
        yellow = c.base0A;
        green = c.base0B;
        cyan = c.base0C;
        blue = c.base0D;
        purple = c.base0E;
        pink = hell c.base0E;
      }
      // lib.concatMapAttrs (n: v: {
        "rainbow_${n}" = v;
        "rainbow_${n}_shimmer" = hell v;
      }) {
        red = c.base08;
        orange = c.base09;
        yellow = c.base0A;
        green = c.base0B;
        blue = c.base0D;
        inherit indigo;
        violet = c.base0E;
      };
  };
}
