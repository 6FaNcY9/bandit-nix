# `lab-admin [cmd…]`: root on bandit-lab with the finger on the Framework instead of the lab's sudo password
# (owner decision 2026-12-11: root here is then root on the lab). Every call re-authenticates through sudo
# (`sudo -k`, then pam_fprintd: finger, password as fallback), which gates a key only root can read; the lab
# takes that key from this laptop's tailnet address only (hosts/bandit-lab/lab-admin.nix). No arguments: a
# root shell; with arguments: that command as root, with a terminal. `ssh bandit-lab` + sudo stays as before.
# The key is made once by the deploy script (its public half is committed as hosts/bandit-lab/lab-admin.pub).
{
  pkgs,
  config,
  ...
}: let
  key = "/var/lib/lab-admin/id_ed25519";
  ip = config.bandit.lab.tailscaleIp;
  # Only the lab's pinned host key, so a stale or added entry elsewhere can never be trusted for this key.
  knownHosts = pkgs.writeText "lab-admin-known-hosts" "${ip} ${config.programs.ssh.knownHosts.bandit-lab.publicKey}\n";
  labAdmin = pkgs.writeShellApplication {
    name = "lab-admin";
    runtimeInputs = [pkgs.openssh];
    text = ''
      # A fresh authentication every call; never an earlier sudo timestamp.
      if [[ $EUID -ne 0 ]]; then
        echo "lab-admin: root on bandit-lab, confirm with your finger" >&2
        /run/wrappers/bin/sudo -k
        exec /run/wrappers/bin/sudo "$0" "$@"
      fi
      [[ -r ${key} ]] || { echo "lab-admin: no key ${key} (made by the lab-admin deploy script)" >&2; exit 1; }
      exec ssh -F none -i ${key} -o IdentitiesOnly=yes -o BatchMode=yes \
        -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${knownHosts} -o GlobalKnownHostsFile=/dev/null \
        -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes \
        -t -- root@${ip} "$@"
    '';
  };
in {
  environment.systemPackages = [labAdmin];
}
