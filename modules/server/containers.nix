# Podman next to Docker (spec step 3): services move to quadlet units one per
# PR in phase 4; until then Docker keeps its socket and the oci-containers backend.
{
  config,
  inputs,
  lib,
  repoConfig,
  ...
}: let
  # New connections from container networks, logged in mangle/ctr-out: one line per hour, source, target and port.
  # The limit before it keeps the hash table far below its size. FORWARD only: SSH, Tailscale and the host's own
  # traffic never pass here.
  mangle = "iptables -w -t mangle";
  ctrNets = lib.concatMap (n: n.networkConfig.subnets) (lib.attrValues config.virtualisation.quadlet.networks) ++ ["10.88.0.0/16" "172.17.0.0/16"];
  privateRanges = ["10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10" "169.254.0.0/16"];
  bridges = ["podman+" "docker0" "br-+"];
  ctrOut = lib.concatLines (
    [
      "${mangle} -N ctr-out 2>/dev/null || ${mangle} -F ctr-out"
      "${mangle} -A ctr-out -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
      "${mangle} -A ctr-out -m physdev --physdev-is-bridged -j RETURN"
    ]
    ++ map (n: "${mangle} -A ctr-out -s ${n} -d ${n} -j RETURN") ctrNets
    # Prometheus reads the laptop's node exporter.
    ++ ["${mangle} -A ctr-out -s 10.89.0.0/24 -d ${repoConfig.lab.workstationTailscaleIp} -p tcp --dport 9100 -j RETURN"]
    ++ map (d: "${mangle} -A ctr-out -d ${d} -m limit --limit 2/second --limit-burst 50 -m hashlimit --hashlimit-name ctr-out --hashlimit-mode srcip,dstip,dstport --hashlimit-upto 1/hour --hashlimit-burst 1 -j LOG --log-prefix \"ctr-out \"") privateRanges
    ++ map (i: "${mangle} -C FORWARD -i ${i} -j ctr-out 2>/dev/null || ${mangle} -I FORWARD -i ${i} -j ctr-out") bridges
  );
in {
  imports = [inputs.quadlet-nix.nixosModules.quadlet];

  # Hardening (N5) is the default of every quadlet container, not a per-container
  # opt-in: this second declaration merges into quadlet-nix's own submodule.
  # A container relaxes one flag by setting it explicitly.
  options.virtualisation.quadlet.containers = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      containerConfig = {
        noNewPrivileges = lib.mkDefault true;
        dropCapabilities = lib.mkDefault ["all"];
        readOnly = lib.mkDefault true;
      };
    });
  };

  config.virtualisation = {
    podman.enable = true;
    # Shared network for migrated services (phase 4): container names resolve
    # through aardvark-dns like on the Docker proxy network. Explicit subnet so
    # firewall rules can name it; collides with no LAN, tailnet or Docker range.
    quadlet.networks.proxy.networkConfig = {
      subnets = ["10.89.0.0/24"];
      gateways = ["10.89.0.1"];
    };
  };

  # Podman 6 only has the nftables driver: netavark's accepts live in its own nft table and do not
  # override Docker's FORWARD policy DROP in the iptables filter table, so forward is allowed here.
  # Same scope netavark's iptables chains had: anything from a podman bridge, only replies to it.
  # -C first: a firewall reload does not flush FORWARD, appending again would stack duplicates.
  config.networking.firewall.extraCommands =
    ''
      iptables -w -C FORWARD -i podman+ -j ACCEPT 2>/dev/null || iptables -w -A FORWARD -i podman+ -j ACCEPT
      iptables -w -C FORWARD -o podman+ -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || iptables -w -A FORWARD -o podman+ -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    ''
    + ctrOut;
  config.networking.firewall.extraStopCommands = lib.concatMapStrings (i: "${mangle} -D FORWARD -i ${i} -j ctr-out 2>/dev/null || true\n") bridges;

  # Keeps the lines for 30 days, one file per day; the journal reaches back about two days only.
  config.systemd.services.ctr-out-log = {
    description = "Keep the container connection log";
    startAt = "daily";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "ctr-out";
    };
    script = ''
      # not -k: that reads the current boot only
      journalctl _TRANSPORT=kernel --since yesterday --until today -o short-iso --no-pager |
        grep "ctr-out " >"/var/lib/ctr-out/$(date -d yesterday +%F).log" || true
      find /var/lib/ctr-out -name '*.log' -mtime +30 -delete
    '';
  };
  config.systemd.timers.ctr-out-log.timerConfig.Persistent = true;
}
