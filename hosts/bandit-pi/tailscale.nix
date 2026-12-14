# Tailscale for bandit-pi (plan: docs/plans/bandit-pi-tailscale-sops.md).
# First login is interactive: `sudo tailscale up` prints a URL, approved once in the admin console;
# tailscaled keeps its state in /var/lib/tailscale afterwards. Optional unattended login: once
# secrets/pi.yaml exists (sops, key `tailscale-authkey`, decrypted with the Pi's SSH host key,
# recipient host_bandit_pi in .sops.yaml), the auth key is used instead.
{
  config,
  lib,
  ...
}: let
  secretsFile = ../../secrets/pi.yaml;
  hasSecrets = builtins.pathExists secretsFile;
in {
  services.tailscale = {
    enable = true;
    openFirewall = true;
    authKeyFile = lib.mkIf hasSecrets config.sops.secrets.tailscale-authkey.path;
  };

  sops = lib.mkIf hasSecrets {
    defaultSopsFile = secretsFile;
    age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
    secrets.tailscale-authkey = {};
  };
}
