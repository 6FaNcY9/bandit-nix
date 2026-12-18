# slayer (gaming PC) as Nix remote builder while it runs the Swiss USB live stick (github.com/6FaNcY9/ram-live).
# Opt-in only: slayer mostly runs Windows, so a default builder made every build fail SSH first.
# Use it with `nix-slayer build .#x` (sudo: `builders` is a restricted setting and only root is trusted),
# or `sudo nixos-rebuild switch --flake . --option builders @/etc/nix/machines-slayer`.
# The stick is RAM-only, so its SSH host key is fixed in the ISO; the public half is pinned here.
{pkgs, ...}: let
  host = "192.168.0.100"; # DHCP address of slayer's onboard LAN
in {
  nix.settings.builders-use-substitutes = true; # slayer fetches from caches itself
  # Not nix.buildMachines: that is /etc/nix/machines, which every build reads.
  # Format: uri system sshKey maxJobs speedFactor features mandatoryFeatures hostKey (- = known_hosts below).
  environment.etc."nix/machines-slayer".text = ''
    ssh-ng://root@${host} x86_64-linux /home/vino/.ssh/homelabKey 8 4 nixos-test,benchmark,big-parallel,kvm - -
  '';
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "nix-slayer";
      text = ''exec sudo nix "$@" --builders @/etc/nix/machines-slayer'';
    })
  ];

  programs.ssh.knownHosts.slayer = {
    hostNames = ["slayer" host];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK2483X/UdyXELp1xTVpr3p+zIyTLc6G1v9uT/8ZW4Hk";
  };
  programs.ssh.extraConfig = ''
    Host ${host}
      ConnectTimeout 3
  '';
}
