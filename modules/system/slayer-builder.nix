# slayerpc as Nix remote builder while it runs the Swiss USB live stick (github.com/6FaNcY9/ram-live): the laptop hands
# its builds over by itself, and builds here only when slayerpc does not answer (Windows, off, not at home; 3 s per build).
# Every build goes this way. What must not leave the laptop, like the stick ISO with its private key:
# `sudo nix build --builders "" .#x` (only root may set it). Without sudo and never on the laptop: `bau` (tools/bau).
# The stick is RAM-only, so its SSH host key is fixed in the ISO; the public half is pinned here.
let
  host = "192.168.0.218"; # DHCP address of slayer's onboard LAN, as in hosts/bandit-lab/default.nix
in {
  nix = {
    settings.builders-use-substitutes = true; # slayer fetches from caches itself
    distributedBuilds = true;
    buildMachines = [
      {
        hostName = host;
        protocol = "ssh-ng";
        sshUser = "root";
        sshKey = "/home/vino/.ssh/homelabKey";
        system = "x86_64-linux";
        maxJobs = 4;
        speedFactor = 4;
        # No big-parallel (kernel, llvm): its store and the builds share 31 GB RAM with gemma4.
        supportedFeatures = ["nixos-test" "benchmark" "kvm"];
      }
    ];
  };

  programs.ssh.knownHosts.slayer = {
    hostNames = ["slayer" host]; # tools/bau checks the key under the name "slayer"
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK2483X/UdyXELp1xTVpr3p+zIyTLc6G1v9uT/8ZW4Hk";
  };
  programs.ssh.extraConfig = ''
    Host ${host}
      ConnectTimeout 3
  '';
}
