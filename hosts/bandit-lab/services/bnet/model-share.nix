{pkgs, ...}: let
  # Only from the home LAN on the Wi-Fi uplink (192.168.0.45 lives on wlo1; enp44s0 is unplugged).
  rule = op: "-w ${op} nixos-fw -i wlo1 -s 192.168.0.0/24 -p tcp --dport 8109 -j nixos-fw-accept";
in {
  # The slayer-live stick runs from RAM only, so it fetches its model from here on every boot
  # (curl -C - resumes via HTTP Range; the stick checks the sha256 itself).
  systemd.services.bnet-model-share = {
    description = "Serve the slayer-live model file read-only on LAN port 8109";
    after = ["network.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      ExecStart = "${pkgs.darkhttpd}/bin/darkhttpd /srv/models --port 8109 --no-listing --no-server-id";
      DynamicUser = true;
      BindReadOnlyPaths = ["/home/vino/llm-test-models/gemma-4-12b-heretic-Q4_K_M.gguf:/srv/models/gemma4-12b.gguf"];
      Restart = "on-failure";
      RestartSec = 5;
      MemoryMax = "128M";
      TasksMax = 16;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectHome = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      RestrictRealtime = true;
      RestrictNamespaces = true;
      RestrictAddressFamilies = ["AF_INET" "AF_INET6"];
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service" "~@privileged"];
      UMask = "0077";
    };
  };
  networking.firewall.extraCommands = "iptables ${rule "-A"}";
  networking.firewall.extraStopCommands = "iptables ${rule "-D"} || true";
}
