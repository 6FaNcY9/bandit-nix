# One entry per guest box; read by default.nix, watch.nix and ci/lab-guests.nix.
# uid: base of the guest's 65536-id user namespace. Taken: 524288 jerry, 589824 mc-public, 655360 martin.
# net: the guest's veth /30 (host .1, guest .2). Taken: 10.251.0 jerry, 10.251.1 mc-public, 10.251.2 martin.
# os: "nixos" (default, containers.<name>) or "debian" (a Debian rootfs in /var/lib/machines/<name>, run by
# the stock systemd-nspawn@<name>; guest-debian-init fills it from /etc/guest-seed/<name>).
{
  # Plain-language guide to Jerry's box, line by line: JERRY.md in this folder.
  jerry = {
    uid = 524288;
    os = "debian";
    net = "10.251.0";
    memory = "2G";
    key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID4PNbKtaXkyHqz7p8sXH1xtPpiP+FiIgeRpfm6x1/U+ jerry";
    hostAccept = ["-A nixos-fw -i ve-jerry -p udp --dport 41641 -j nixos-fw-accept"]; # host tailscaled (WireGuard authenticates): direct backup path
  };
  # Shared box for several friends, "guest-box" in the tailnet. Inside the lab it keeps the name martin
  # (unit, tag:martin-box, sops secret, /srv/martin) so no new auth key or rootfs is needed.
  # users: NixOS boxes only; one normal account per friend, one key each, no root, no sudo.
  # They share the box's 1 CPU / 4G, so a new friend costs no extra core.
  martin = {
    uid = 655360;
    net = "10.251.2";
    memory = "4G";
    key = ""; # nobody is root on a shared box
    hostname = "guest-box";
    users = {
      martin = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG9CD8nqgC8lbrzUinbW8iKXhFkW5RQWeAOACpjheUAy martin";
    };
    hostAccept = []; # no backup on the lab, so nothing on the host is open to them
  };
}
