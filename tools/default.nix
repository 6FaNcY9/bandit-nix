# The owner's commands: how each script in this folder is built. Installed as ~/.local/bin/<name> by
# modules/user/desktop/hyprland/scripts.nix and modules/user/terminal/tools.nix; found with `wie` (werkzeuge.txt).
{
  pkgs,
  rofi ? pkgs.rofi,
}: let
  # The settings and the wallpapers of the desktop: Python files with one entry (tools/schreibtisch/einstieg.py).
  schreibtisch = pkgs.runCommandLocal "schreibtisch" {} ''
    mkdir "$out"
    cp ${./schreibtisch}/*.py "$out"
    cp ${../themes/free-net.svg} "$out/free-net.svg"
    ${pkgs.python3}/bin/python3 -m compileall -q --invalidation-mode unchecked-hash "$out"
  '';
  schreibtischTool = name:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [pkgs.resvg pkgs.imagemagick pkgs.foot];
      text = ''exec ${pkgs.python3}/bin/python3 ${schreibtisch}/einstieg.py ${name} "$@"'';
    };
in {
  einstellungen = schreibtischTool "einstellungen";
  hintergrund = schreibtischTool "hintergrund";
  lage = pkgs.writers.writePython3Bin "lage" {flakeIgnore = ["E501"];} (builtins.readFile ./lage.py);
  pult = pkgs.writers.writePython3Bin "pult" {flakeIgnore = ["E501"];} (builtins.readFile ./pult.py);
  wie = pkgs.writers.writePython3Bin "wie" {flakeIgnore = ["E501"];} (builtins.readFile ./wie.py);
  los = pkgs.writers.writePython3Bin "los" {flakeIgnore = ["E501"];} (builtins.readFile ./los.py);
  # The tmux menus git, einsatz and rechner (tools/tafel.py). docker, podman, systemctl and journalctl come from the system.
  tafel = let
    kern = pkgs.writers.writePython3Bin "tafel" {flakeIgnore = ["E501" "W503"];} (builtins.readFile ./tafel.py);
  in
    pkgs.writeShellApplication {
      name = "tafel";
      runtimeInputs = with pkgs; [coreutils gnused git fzf tmux less iproute2];
      text = ''exec ${kern}/bin/tafel "$@"'';
    };
  liefern = pkgs.writeShellApplication {
    name = "liefern";
    # The queued scripts inherit this PATH: no util-linux here, its mount and su would hide the system's setuid ones.
    # flock, git, gpg and sudo come from the system.
    runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.gnugrep];
    text = builtins.readFile ./liefern;
  };
  wt = pkgs.writeShellApplication {
    name = "wt";
    runtimeInputs = [pkgs.git pkgs.coreutils pkgs.gnugrep];
    text = builtins.readFile ./wt;
  };
  # Nix builds and tests on slayerpc or the lab, never on the laptop (tools/bau). nix comes from the system.
  bau = pkgs.writeShellApplication {
    name = "bau";
    runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.openssh];
    text = builtins.readFile ./bau;
  };
  # Switches the desktop palette (tools/farbe; the palettes are built in hosts/bandit/farben.nix).
  farbe = pkgs.writeShellApplication {
    name = "farbe";
    runtimeInputs = [rofi pkgs.coreutils pkgs.jq pkgs.util-linux pkgs.libnotify];
    text = builtins.readFile ./farbe;
  };
  # Home sweep with manifest and undo (tools/aufraeumen, spec docs/specs/2026-12-18-werkbank-arbeit-design.md).
  aufraeumen = pkgs.writeShellApplication {
    name = "aufraeumen";
    runtimeInputs = with pkgs; [coreutils findutils gnugrep gnused gawk git];
    text = builtins.readFile ./aufraeumen;
  };
  # One named Claude session per folder in tmux, HEAD that delegates (tools/arbeit, same spec).
  arbeit = pkgs.writeShellApplication {
    name = "arbeit";
    runtimeInputs = with pkgs; [coreutils findutils gnugrep gnused gawk git jq fzf tmux util-linux];
    text = builtins.readFile ./arbeit;
  };
  # How long the owner waits for his sessions and they for him: a report from their logs (tools/arbeit-messen).
  arbeit-messen = pkgs.writers.writePython3Bin "arbeit-messen" {flakeIgnore = ["E501"];} (builtins.readFile ./arbeit-messen);
  mc = pkgs.writeShellApplication {
    name = "mc";
    runtimeInputs = [pkgs.git pkgs.coreutils pkgs.gnused pkgs.gawk pkgs.openssh];
    text = builtins.readFile ./mc;
  };
  auslagern = pkgs.writeShellApplication {
    name = "auslagern";
    runtimeInputs = with pkgs; [openssh curl jq gnutar rsync coreutils gawk gnugrep];
    # SC2029: the remote command lines are built client-side on purpose; hash and size are regex-checked first.
    excludeShellChecks = ["SC2029"];
    text = builtins.readFile ./auslagern/auslagern;
  };
  # Albert's PC serves the shared memory while the lab is off (docs/runbooks/tailnet-services.md).
  # No openssh and tailscale here: the system's ssh config and client are used.
  gedaechtnis = pkgs.writeShellApplication {
    name = "gedaechtnis";
    runtimeInputs = with pkgs; [coreutils diffutils findutils gawk gnugrep gnutar jq util-linux];
    runtimeEnv = {
      GEDAECHTNIS_PLATTE = "${./uebergangsplatte}";
      GEDAECHTNIS_REIN = "${./gedaechtnis-rein.py}";
      # The PC fetches exactly these from the binary cache. Without context: the laptop does not need them itself.
      GEDAECHTNIS_WERKZEUGE = pkgs.lib.concatMapStringsSep " " (p: builtins.unsafeDiscardStringContext "${pkgs.lib.getBin p}") (with pkgs; [podman cryptsetup e2fsprogs tailscale]);
    };
    text = builtins.readFile ./gedaechtnis;
  };
  # Shared memory bridge (Basic Memory on bandit-lab): plain HTTPS MCP, so agents without an MCP client can read and write the notes.
  bm = pkgs.writers.writePython3Bin "bm" {flakeIgnore = ["E501"];} (builtins.readFile ./bm.py);
  # Mails in the running Thunderbird: the command and the host that Thunderbird starts for its extension.
  # Both files are copies from ~/src/thunderbird-bruecke (extension, tests and design are there); change them there.
  # E265: their own shebang, which ends up in line 2.
  post = pkgs.writers.writePython3Bin "post" {flakeIgnore = ["E203" "E265" "E501" "W503"];} (builtins.readFile ./post/post);
  post-host = pkgs.writers.writePython3Bin "post-host" {flakeIgnore = ["E203" "E265" "E501" "W503"];} (builtins.readFile ./post/host.py);
}
