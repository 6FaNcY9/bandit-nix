# `lab-admin [cmd…]`: root on bandit-lab with the finger on the Framework instead of the lab's sudo password
# (owner decision 2026-12-11: root here is then root on the lab). Called as the user, every call
# re-authenticates through `sudo -k` (pam_fprintd: finger, password as fallback); `sudo lab-admin` inside a
# valid sudo ticket asks nothing. sudo gates a key only root can read; the lab takes that key from this
# laptop's tailnet address only (hosts/bandit-lab/lab-admin.nix). No arguments: a root shell; with
# arguments: that command as root (with a terminal when stdin is one). `ssh bandit-lab` + sudo stays as before.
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
      # sudo -k with a command: ignores any sudo ticket and writes none, so the finger is asked every call.
      if [[ $EUID -ne 0 ]]; then
        echo "lab-admin: root on bandit-lab, confirm with your finger" >&2
        exec /run/wrappers/bin/sudo -k "$0" "$@"
      fi
      [[ -r ${key} ]] || { echo "lab-admin: no key ${key} (made by the lab-admin deploy script)" >&2; exit 1; }
      tty=()
      [[ -t 0 ]] && tty=(-t)
      exec ssh -F none -i ${key} -o IdentitiesOnly=yes -o BatchMode=yes \
        -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${knownHosts} -o GlobalKnownHostsFile=/dev/null \
        -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes \
        "''${tty[@]}" -- root@${ip} "$@"
    '';
  };
in {
  environment.systemPackages = [labAdmin];
}
