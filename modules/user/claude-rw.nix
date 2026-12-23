{pkgs, ...}: let
  node = "${pkgs.nodejs}/bin/node";
  start = pkgs.writeShellScript "claude-rw-start" ''
    set -euo pipefail
    export RW_PORT="''${RW_PORT:-8787}"
    export ANTHROPIC_BASE_URL="http://127.0.0.1:''${RW_PORT}"
    ${node} "$HOME/.claude/hooks/rw/proxy.mjs" & P=$!
    trap 'kill $P 2>/dev/null' EXIT
    sleep 1
    exec claude --dangerously-skip-permissions --model opus "$@"
  '';
in {
  home.file.".claude/hooks/rw/proxy.mjs".source = ./files/claude-rw/proxy.mjs;
  home.file.".claude/hooks/rw/start.sh".source = start;
}
