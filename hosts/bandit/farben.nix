# The palettes `farbe` switches between (tools/farbe): Gruvbox is the default (modules/desktop/theme.nix), the others
# are Home Manager specialisations of it, so the switch needs neither sudo nor a rebuild.
{
  config,
  lib,
  pkgs,
  ...
}: let
  user = config.bandit.workstation.username;
  hm = config.home-manager.users.${user};
  # Every name is a file in themes/ and a word in the list of tools/farbe.
  palette = polarity: name: {
    configuration.stylix = {
      base16Scheme = lib.mkForce (../../themes + "/${name}.yaml");
      polarity = lib.mkForce polarity;
    };
  };
in {
  home-manager.users.${user} = {
    # farbe activates outside home-manager-vino.service, which sets this only for its own runs.
    home.backupCommand = config.home-manager.backupCommand;

    # A NixOS specialisation (light, grey-console, signature) has none itself, so the palettes are not built there.
    specialisation = lib.mkIf (config.specialisation != {}) (
      lib.genAttrs ["dracula" "catppuccin" "bernstein" "nachtblau"] (palette "dark")
      // {papier = palette "light" "papier";}
    );
  };

  # Boot and rebuild activate the base generation; this brings the owner's palette back. Not a home.activation step:
  # Home Manager writes its current-home root after the last step, so a palette activated from inside would be recorded
  # as the base one and the next switch would clean up and compare units against the wrong generation.
  # "-": a failure here never fails the service. Login shell as in the service's own ExecStart.
  systemd.services."home-manager-${user}" = {
    serviceConfig.ExecStartPost = "-${pkgs.runtimeShell} -l ${hm.home.file.".local/bin/farbe".source} --basis ${hm.home.activationPackage}";
    # The owner lingers, so his user manager starts at boot, beside this service. It must wait: otherwise it reads the
    # units of the previous generation and runs those after a `nixos-rebuild boot`. 1000 is his uid (not declared in Nix).
    before = ["user@1000.service"];
  };
}
