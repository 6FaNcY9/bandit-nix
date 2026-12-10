# The lab side of `lab-admin` (modules/system/lab-admin.nix on the laptop): root takes the laptop's root-only
# lab-admin key from the laptop's tailnet address only, with a terminal but no agent, port or X11
# forwarding. Its forced command is a logged root shell or command (owner decision 2026-12-11), so the
# journal shows sshd's "Accepted publickey for root" with the key fingerprint plus a `lab-admin` line with
# the command. Until the deploy script commits lab-admin.pub, nothing is added.
{
  pkgs,
  lib,
  repoConfig,
  ...
}: let
  pub = ./lab-admin.pub;
  remote = pkgs.writeShellScript "lab-admin-remote" ''
    # sshd sets SHELL to root's login shell and SSH_ORIGINAL_COMMAND to what the laptop asked for.
    if [[ -z ''${SSH_ORIGINAL_COMMAND:-} ]]; then
      ${pkgs.util-linux}/bin/logger -t lab-admin -p authpriv.notice "root shell"
      exec "$SHELL" -l
    fi
    ${pkgs.util-linux}/bin/logger -t lab-admin -p authpriv.notice -- "root command: $SSH_ORIGINAL_COMMAND"
    exec "$SHELL" -c "$SSH_ORIGINAL_COMMAND"
  '';
  key = lib.fileContents pub;
in {
  # One plain ed25519 key line: a second line would be a root key without these options.
  assertions = lib.optional (builtins.pathExists pub) {
    assertion = builtins.match "ssh-ed25519 [A-Za-z0-9+/=]+ [A-Za-z0-9@._-]+" key != null;
    message = "hosts/bandit-lab/lab-admin.pub must hold exactly one ssh-ed25519 public key line";
  };
  users.users.root.openssh.authorizedKeys.keys =
    lib.optional (builtins.pathExists pub)
    ''from="${repoConfig.lab.workstationTailscaleIp}",command="${remote}",restrict,pty ${key}'';
}
