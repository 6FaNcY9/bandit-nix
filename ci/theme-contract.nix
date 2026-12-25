{
  pkgs,
  lib,
  repoConfig,
}: let
  theme = repoConfig.workstationTheme;
  actualColorKeys = lib.sort builtins.lessThan (builtins.attrNames theme.colors);
  expectedColorKeys = lib.sort builtins.lessThan [
    "active"
    "canvas"
    "critical"
    "foreground"
    "info"
    "muted"
    "primary"
    "raised"
    "secondary"
    "shadow"
    "structure"
    "success"
    "surface"
  ];
  # A new palette joins this list, so none comes in unmeasured (ci/kontrast.py). Vino, older, misses it: base08 is 4.29:1.
  measured = {
    Gruvbox = ../themes/gruvbox.yaml;
    Dracula = ../themes/dracula.yaml;
    Catppuccin = ../themes/catppuccin.yaml;
    Bernstein = ../themes/bernstein.yaml;
    Nachtblau = ../themes/nachtblau.yaml;
    Papier = ../themes/papier.yaml;
  };
in
  assert lib.assertMsg (theme.name == "Gruvbox") "workstationTheme.name must stay Gruvbox";
  assert lib.assertMsg (builtins.pathExists ../themes/gruvbox-light.yaml) "themes/gruvbox-light.yaml missing (light specialisation)";
  assert lib.assertMsg (actualColorKeys == expectedColorKeys) "workstationTheme.colors keys drifted from the contract";
  assert lib.assertMsg (theme.geometry.unit == 4) "workstationTheme.geometry.unit must stay 4";
  assert lib.assertMsg (theme.geometry.radius == 8) "workstationTheme.geometry.radius must stay 8";
  assert lib.assertMsg ((repoConfig.mkStylixTheme pkgs).base16Scheme == ../themes/material-sand-dark.yaml) "mkStylixTheme must use themes/material-sand-dark.yaml";
  assert lib.assertMsg (theme.fonts.shell.name == "Departure Mono") "workstationTheme shell font changed";
  assert lib.assertMsg (theme.fonts.technical.name == "JetBrainsMono Nerd Font Mono") "workstationTheme technical font changed";
  assert lib.assertMsg (theme.fonts.interface.name == "Noto Sans") "workstationTheme interface font changed";
  assert lib.assertMsg (theme.icons.name == "Papirus-Dark") "workstationTheme icon theme changed";
  assert lib.assertMsg (theme.cursor.name == "Bibata-Modern-Ice") "workstationTheme cursor theme changed";
    pkgs.runCommand "bandit-nix-theme-contract" {nativeBuildInputs = [pkgs.python3];} ''
      ${lib.concatStrings (lib.mapAttrsToList (name: file: ''
          grep -qx 'name: "${name}"' ${file}
          python3 ${./kontrast.py} ${file} ${repoConfig.lookRoles.${name}.focus}
        '')
        measured)}
      touch "$out"
    ''
