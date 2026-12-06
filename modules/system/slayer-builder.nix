# slayer (gaming PC) as Nix remote builder while it runs the Swiss USB live stick (github.com/6FaNcY9/ram-live).
# The stick is RAM-only, so its SSH host key is fixed in the ISO; the public half is pinned here.
# slayer off: Nix gives up after the SSH timeout and builds locally.
let
  host = "192.168.0.100"; # DHCP address of slayer's onboard LAN
in {
  nix.distributedBuilds = true;
  nix.settings.builders-use-substitutes = true; # slayer fetches from caches itself
  nix.buildMachines = [
    {
      hostName = host;
      protocol = "ssh-ng";
      sshUser = "root";
      sshKey = "/home/vino/.ssh/homelabKey"; # the stick authorizes this key for root
      system = "x86_64-linux";
      maxJobs = 8;
      speedFactor = 4;
      supportedFeatures = ["nixos-test" "benchmark" "big-parallel" "kvm"];
    }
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
