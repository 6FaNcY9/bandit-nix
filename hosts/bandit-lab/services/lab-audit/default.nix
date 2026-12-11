# lab-audit: run a security-lab Python script with the DeepSeek key.
# `lab-audit script.py [args]` reads the sops secret at run time (never in the
# Nix store), exports it as DEEPSEEK_API_KEY and hands over to `uv run`.
{
  config,
  pkgs,
  repoConfig,
  ...
}: let
  inherit (repoConfig.workstation) username;
  keyFile = config.sops.secrets.deepseek_api_key.path;
in {
  sops.secrets.deepseek_api_key.owner = username;

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "lab-audit" ''
      set -euo pipefail
      [ $# -ge 1 ] || { echo "usage: lab-audit <script.py> [args...]" >&2; exit 2; }
      DEEPSEEK_API_KEY=$(cat ${keyFile})
      export DEEPSEEK_API_KEY
      # uv's downloaded Pythons are generic-linux binaries that NixOS cannot run.
      export UV_PYTHON=${pkgs.python3}/bin/python3 UV_PYTHON_DOWNLOADS=never
      exec ${pkgs.uv}/bin/uv run "$@"
    '')
  ];
}
