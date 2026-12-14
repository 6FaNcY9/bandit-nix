# Second ad-blocking resolver next to the lab's Blocky (same lists, hosts/bandit-lab/services/dns):
# if the lab is down, DNS still answers. No query log and no metrics here; those stay on the lab
# (Postgres/Grafana). Listens on all addresses: home LAN (enu1u1) and, once joined, tailscale0.
{lib, ...}: let
  common = import ../bandit-lab/services/dns/blocky-common.nix;
in {
  services.blocky = {
    enable = true;
    settings =
      common
      // {
        ports.dns = 53;
        # 1 GB RAM: a smaller cache than the lab's 100k entries (lists alone take ~100 MB there).
        caching = common.caching // {maxItemsCount = 20000;};
      };
  };

  systemd.services.blocky.serviceConfig = {
    Restart = lib.mkForce "always";
    RestartSec = "5s";
  };

  networking.firewall = {
    allowedTCPPorts = [53];
    allowedUDPPorts = [53];
  };
}
