# Laptop only: on the tailnet only Blocky (bandit-lab) answers DNS, and dns-guard falls back by itself.
# Design: docs/specs/2026-11-17-laptop-dns-design.md, rollback: docs/runbooks/lab-dns.md.
{
  config,
  lib,
  pkgs,
  ...
}: let
  guard = pkgs.writeShellApplication {
    name = "dns-guard";
    runtimeInputs = [pkgs.dig config.services.tailscale.package pkgs.systemd pkgs.coreutils pkgs.networkmanager];
    # Probes before the WLAN is up would read as "Blocky is down"; without any network it starts after 60 s.
    text = ''
      nm-online -s -q -t 60 || true
      ${builtins.readFile ../../tools/dns-guard.sh}
    '';
  };
in {
  # A global "~." ties with tailscale0's "~." and resolved races both, so Cloudflare often beats Blocky.
  # Without it tailscale0 wins alone; network.nix keeps "~." for the lab.
  services.resolved.settings.Resolve.Domains = lib.mkForce [];

  # LLMNR answers name lookups from anyone on the WLAN (spoofing risk); the tailnet and mDNS cover what we use.
  services.resolved.settings.Resolve.LLMNR = "false";

  # nixpkgs lets tailscaled wait until NetworkManager is online (5 to 7 s at boot, up to 60 s without a network).
  # It follows link changes by itself, and its own unit already orders it after NetworkManager.
  systemd.services.tailscaled = {
    after = lib.mkForce [];
    wants = lib.mkForce [];
  };

  systemd.services.dns-guard = {
    description = "Tailnet DNS guard (Blocky or fallback)";
    wantedBy = ["multi-user.target"];
    wants = ["tailscaled.service"];
    after = ["tailscaled.service"];
    environment.DNS_GUARD_LAB_IP = config.bandit.lab.tailscaleIp;
    serviceConfig = {
      ExecStart = "${guard}/bin/dns-guard";
      Restart = "always";
      RestartSec = 5;
    };
  };
}
