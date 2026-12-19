# Super+D launcher (tools/launcher.sh): rofi apps plus a "werkzeuge" tab, theme retro-launcher (rofi-wayland.nix).
{
  config,
  pkgs,
  ...
}: let
  # Tag colours are text: the look's readable siblings (look.nix).
  c = config.look.text;
  launcher = pkgs.writeShellApplication {
    name = "launcher";
    runtimeInputs = [config.programs.rofi.package pkgs.kitty pkgs.pcmanfm pkgs.util-linux pkgs.coreutils];
    text =
      "export L_DIM='${c.base03}' L_SCHNELL='${c.base08}' L_RECON='${c.base0B}' L_WEB='${c.base0D}' L_RE='${c.base0E}' L_NETZ='${c.base0C}' L_NOTIZ='${c.base0A}' L_SECLISTS='${pkgs.seclists}/share/wordlists/seclists'\n"
      + builtins.readFile ../../../tools/launcher.sh;
  };
in {
  home.file.".local/bin/launcher".source = "${launcher}/bin/launcher";
}
