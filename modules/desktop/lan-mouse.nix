# Lan Mouse (one mouse + keyboard for the laptop and slayerpc; user side:
# modules/user/desktop/lan-mouse.nix). Its UDP port is open on tailscale0 for
# slayerpc's tailnet /32 only, nothing on the LAN or the internet.
let
  slayerTailscaleIp = "100.76.40.99";
  rule = "-i tailscale0 -s ${slayerTailscaleIp}/32 -p udp --dport 4242 -j nixos-fw-accept";
in {
  networking.firewall = {
    extraCommands = "iptables -w -A nixos-fw ${rule}";
    extraStopCommands = "iptables -w -D nixos-fw ${rule} || true";
  };
}
