# Tailscale + sops-nix for bandit-pi (plan: docs/plans/bandit-pi-tailscale-sops.md).
# sops-nix decrypts with the Pi's SSH host key (recipient host_bandit_pi in .sops.yaml), so no
# age key has to be copied onto the card. Until the owner creates secrets/pi.yaml with the key
# `tailscale-authkey`, the whole block stays off and the Pi evaluates and boots as before.
{
  config,
  lib,
  ...
}: let
  secretsFile = ../../secrets/pi.yaml;
in
  lib.mkIf (builtins.pathExists secretsFile) {
    sops = {
      defaultSopsFile = secretsFile;
      age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
      secrets.tailscale-authkey = {};
    };

    services.tailscale = {
      enable = true;
      # One-time login; afterwards tailscaled keeps its own state in /var/lib/tailscale.
      authKeyFile = config.sops.secrets.tailscale-authkey.path;
      openFirewall = true;
    };
  }
