# Blocky settings shared by the lab (services/dns) and bandit-pi (second resolver, hosts/bandit-pi/dns.nix).
{
  # Home-LAN name for the lab's cable (owner 2026-12-11: PCs use names, not IPs). Slayer and Albert
  # map their drives to \\bandit-lab.heim, so SMB goes straight over the LAN (113 vs. 107 MB/s via
  # Tailscale); the MAC gate in services/sounds-share/lan.nix decides who gets in. mDNS .local did
  # not resolve on the PCs. Off the home LAN this address is unreachable, so only those PCs use it.
  customDNS.mapping."bandit-lab.heim" = "192.168.0.160";
  upstreams = {
    # parallel_best: each query goes to two upstreams, picked by their recent speed
    # and errors, and the first good answer wins.
    strategy = "parallel_best";
    # Encrypted, by IP: no bootstrap lookup needed, and the certificates cover the IPs.
    groups.default = [
      "https://1.1.1.1/dns-query"
      "https://9.9.9.9/dns-query"
      "https://8.8.8.8/dns-query"
    ];
    # Start even if the upstreams are briefly unreachable at boot.
    init.strategy = "fast";
  };
  caching = {
    # Popular names are refreshed before they expire, so they stay cache hits.
    prefetching = true;
    prefetchThreshold = 5;
    maxItemsCount = 100000;
  };
  blocking = {
    denylists.ads = [
      "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
      "https://big.oisd.nl/domainswild2"
    ];
    # Threat-intelligence feed: known malware, phishing and C2 domains (hagezi tif medium,
    # checked 2026-11-16: HTTP 200, ~353k domains).
    denylists.malware = ["https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/tif.medium-onlydomains.txt"];
    clientGroupsBlock.default = ["ads" "malware"];
    blockType = "zeroIp";
    # Answer at once and block once the lists are in; a list download never holds up DNS.
    loading = {
      strategy = "fast";
      refreshPeriod = "24h";
    };
  };
}
