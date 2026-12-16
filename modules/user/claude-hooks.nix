# Claude Code hooks from one source, tools/claude-hooks: every file there becomes a read-only
# store link in ~/.local/share/claude/hooks (~/.claude points there, see xdg-shims.nix), so a
# running Claude session can no longer rewrite a guard. Edit hooks in the repo, run their
# *.test.sh, ship via liefern (tools/claude-hooks-liefern).
# - One store directory for all files keeps siblings together: guards source lib-audit.sh via
#   dirname "$0", tests and prompt-gate.py resolve their neighbours via readlink -f / realpath.
# - No `force`: hmBase's backupCommand moves a real file in the way to <name>.hm-backup, so a
#   file a session wrote over a link survives any later rebuild instead of being dropped.
# - settings.json stays unmanaged (Claude Code writes it at runtime), and so do *.bak* files and
#   __pycache__ next to the links. venice-gate.py is not in here yet: its self-protection forbids
#   Claude to write any file of that name, so the owner moves it in by hand.
{
  lib,
  pkgs,
  ...
}: let
  src = ../../tools/claude-hooks;
  names = builtins.attrNames (lib.filterAttrs
    (n: t: t == "regular" && (lib.hasSuffix ".sh" n || lib.hasSuffix ".py" n))
    (builtins.readDir src));
  hooks = pkgs.runCommand "claude-hooks" {nativeBuildInputs = [pkgs.python3];} ''
    mkdir -p $out
    cp ${lib.escapeShellArgs (map (n: "${src}/${n}") names)} $out/
    chmod 0555 $out/*
    chmod 0444 $out/lib-*.sh
    # Build gate: a hook with a syntax error never reaches the hook folder.
    for f in $out/*.sh; do bash -n "$f"; done
    for f in $out/*.py; do
      python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$f"
    done
  '';
in {
  home.file = lib.listToAttrs (map (n:
    lib.nameValuePair ".local/share/claude/hooks/${n}" {source = "${hooks}/${n}";})
  names);
}
