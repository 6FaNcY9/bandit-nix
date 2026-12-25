# The owner's commands: how each script in this folder is built. Installed as ~/.local/bin/<name> by
# modules/user/desktop/hyprland/scripts.nix and modules/user/terminal/tools.nix; found with `wie` (werkzeuge.txt).
{
  pkgs,
  rofi ? pkgs.rofi,
}: {
  lage = pkgs.writers.writePython3Bin "lage" {flakeIgnore = ["E501"];} (builtins.readFile ./lage.py);
  pult = pkgs.writers.writePython3Bin "pult" {flakeIgnore = ["E501"];} (builtins.readFile ./pult.py);
  wie = pkgs.writers.writePython3Bin "wie" {flakeIgnore = ["E501"];} (builtins.readFile ./wie.py);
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
  # Shared memory bridge (Basic Memory on bandit-lab): plain HTTPS MCP, so agents without an MCP client can read and write the notes.
  bm = pkgs.writers.writePython3Bin "bm" {flakeIgnore = ["E501"];} (builtins.readFile ./bm.py);
}
