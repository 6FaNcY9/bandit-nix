{
  pkgs,
  lib,
  ...
}: let
  haertung = import ../haertung.nix;
  # Only from the home LAN, on both uplinks: when the cable is in, enp44s0 answers ARP for .45 too (2026-12-08).
  rule = op: iface: "iptables -w ${op} nixos-fw -i ${iface} -s 192.168.0.0/24 -p tcp --dport 8109 -j nixos-fw-accept";
  ifaces = ["wlo1" "enp44s0"];
in {
  # The slayer-live stick runs from RAM only, so it fetches its model from here on every boot
  # (curl -C - resumes via HTTP Range; the stick checks the sha256 itself).
  systemd.services.bnet-model-share = {
    description = "Serve the slayer-live model file read-only on LAN port 8109";
    after = ["network.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig =
      haertung.streng
      // {
        ExecStart = "${pkgs.darkhttpd}/bin/darkhttpd /srv/models --port 8109 --no-listing --no-server-id";
        DynamicUser = true;
        BindReadOnlyPaths = ["/home/vino/llm-test-models/gemma-4-12b-heretic-Q4_K_M.gguf:/srv/models/gemma4-12b.gguf"];
        Restart = "on-failure";
        RestartSec = 5;
        MemoryMax = "128M";
        TasksMax = 16;
        MemoryDenyWriteExecute = true;
        RestrictAddressFamilies = ["AF_INET" "AF_INET6"];
      };
  };
  networking.firewall.extraCommands = lib.concatMapStrings (i: rule "-A" i + "\n") ifaces;
  networking.firewall.extraStopCommands = lib.concatMapStrings (i: rule "-D" i + " || true\n") ifaces;
}
