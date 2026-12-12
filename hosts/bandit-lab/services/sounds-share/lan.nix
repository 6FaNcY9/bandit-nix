# Lab drives over the home LAN (spec docs/superpowers/specs/2026-12-10-lab-laufwerk-lan-design.md):
# Slayer and Albert open \\bandit-lab.heim\<share> (services/dns) at LAN speed instead of through Tailscale.
# The gate is the PC's MAC (IPs may change, no DHCP reservation needed); Samba's `hosts allow`
# adds the home /24 only as defense in depth behind it. Tailnet access stays as it is.
# /srv/daten (share Daten) is NOT in the backup: big working data, the PCs hold the originals.
{lib, ...}: let
  macs = [
    "bc:fc:e7:06:32:55" # slayer (SlayerPC)
    "60:cf:84:cc:7d:2a" # albert (Albert's PC)
  ];
  # Both uplinks, like the model share: with the cable in, enp44s0 answers ARP for wlo1's address too.
  ifaces = ["enp44s0" "wlo1"];
  ports = ["tcp --dport 445"]; # SMB
  rules = op: lib.concatMapStrings (i: lib.concatMapStrings (m: lib.concatMapStrings (p: "iptables -w ${op} nixos-fw -i ${i} -m mac --mac-source ${m} -p ${p} -j nixos-fw-accept${lib.optionalString (op == "-D") " || true"}\n") ports) macs) ifaces;
in {
  services.samba.settings.global = {
    "hosts allow" = lib.mkForce "127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48 192.168.0.0/24";
    # Windows 11 then encrypts on the LAN too (AES-NI, cheap); older clients still connect signed.
    "server smb encrypt" = "desired";
  };

  networking.firewall.extraCommands = rules "-A";
  networking.firewall.extraStopCommands = rules "-D";
}
