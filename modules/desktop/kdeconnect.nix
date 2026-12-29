# KDE Connect (shared clipboard with slayerpc and the phone; user side:
# modules/user/desktop/kdeconnect.nix). Not programs.kdeconnect: that opens
# 1714-1764 on every interface. Here only tailscale0, only the owner's /32s.
# Broadcast discovery does not cross the tailnet: the other devices add this
# laptop by its tailnet IP ("Add device by IP") and pair once.
{
  config,
  lib,
  ...
}: let
  inherit (config.bandit.workstation) phoneTailscaleIp;
  # slayerpc came back as slayerpc-1 (.99) on 2026-12-11; .98 is the old node.
  sources = [phoneTailscaleIp "100.76.40.98" "100.76.40.99"];
  rules =
    lib.concatMap (ip:
      map (proto: "-i tailscale0 -s ${ip}/32 -p ${proto} --dport 1714:1764 -j nixos-fw-accept") ["tcp" "udp"])
    sources;
in {
  networking.firewall = {
    extraCommands = lib.concatMapStringsSep "\n" (rule: "iptables -w -A nixos-fw ${rule}") rules;
    extraStopCommands = lib.concatMapStringsSep "\n" (rule: "iptables -w -D nixos-fw ${rule} || true") rules;
  };
}
