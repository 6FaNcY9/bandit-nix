{
  config,
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  proxyGateway = lib.head config.virtualisation.quadlet.networks.proxy.networkConfig.gateways;
  # Prometheus scrape configuration, linked to a stable path for the
  # host-managed monitoring stack (docs/runbooks/monitoring.md).
  prometheusYml = pkgs.writeText "prometheus.yml" ''
    global:
      scrape_interval: 15s

    scrape_configs:
      - job_name: prometheus
        static_configs:
          - targets: ["localhost:9090"]

      - job_name: node
        static_configs:
          - targets: ["localhost:9100"]

      # Blocky's HTTP listener on the tailnet address, reachable from the proxy network only (firewall rule in services/dns).
      - job_name: blocky
        static_configs:
          - targets: ["${repoConfig.lab.tailscaleIp}:4000"]

      # Public endpoint reachability: Cloudflare Access must answer with its login
      # redirect. It does so without contacting the tunnel or origin application.
      - job_name: blackbox-wan
        metrics_path: /probe
        params:
          module: [http_access_gate]
        static_configs:
          - targets:
              - https://vault.atmosphaere.at
              - https://grafana.atmosphaere.at
              - https://mail-archive.bandit-lab.mrija.org
        relabel_configs:
          - source_labels: [__address__]
            target_label: __param_target
          - source_labels: [__param_target]
            target_label: instance
          - target_label: __address__
            replacement: localhost:9115

      # Direct container endpoints bypass Traefik, the tunnel, and Access.
      # Everything in this pod is on localhost; services on the proxy network
      # are added by name once they run on Podman (vaultwarden: phase 4 task 5).
      - job_name: blackbox-origin
        metrics_path: /probe
        params:
          module: [http_origin]
        static_configs:
          - targets:
              - http://localhost:3000/api/health
              - http://vaultwarden:8080/alive
        relabel_configs:
          - source_labels: [__address__]
            target_label: __param_target
          - source_labels: [__param_target]
            target_label: instance
          - target_label: __address__
            replacement: localhost:9115

      - job_name: blackbox-exporter
        static_configs:
          - targets: ["localhost:9115"]

      # Velocity on the host gateway of the proxy network (firewall rule in notify.nix); no target while Minecraft is off.
      - job_name: blackbox-minecraft
        metrics_path: /probe
        params:
          module: [tcp_connect]
        static_configs:
          - targets: ${
      if config.bandit-lab.minecraft.enable
      then ''["${proxyGateway}:25565"]''
      else "[]"
    }
        relabel_configs:
          - source_labels: [__address__]
            target_label: __param_target
          - source_labels: [__param_target]
            target_label: instance
          - target_label: __address__
            replacement: localhost:9115

      # aiia.at live check, hourly: read-only GETs that cost nothing (no
      # generation, no account). Queries use last/max_over_time, as an
      # instant query only sees a sample for 5 minutes after each scrape.
      # The local healthz comes from the aiia-create-stats collector.
      - job_name: aiia-live
        scrape_interval: 1h
        metrics_path: /probe
        static_configs:
          - targets:
              - https://aiia.at/create
              - https://aiia.at/info
              - https://aiia.at/api/session
            labels: {__param_module: http_origin}
          - targets: ["https://www.aiia.at/"]
            labels: {__param_module: http_redirect_aiia}
          - targets: ["https://cdn.aiia.at/"]
            labels: {__param_module: http_answers}
        relabel_configs:
          - source_labels: [__address__]
            target_label: __param_target
          - source_labels: [__param_target]
            target_label: instance
          - target_label: __address__
            replacement: localhost:9115

      - job_name: nvidia-gpu
        static_configs:
          - targets: ["localhost:9835"]

      # Owner laptop traffic over the tailnet (node exporter bound to its
      # tailnet address). Stale when the laptop is off the tailnet; the
      # dashboard's stat panel shows the last-sample age.
      - job_name: laptop
        static_configs:
          - targets: ["${repoConfig.lab.workstationTailscaleIp}:9100"]
  '';

  # Shared with the regression test so it exercises the deployed modules.
  blackboxYml = ../blackbox/blackbox.yml;
in {
  _module.args.monitoringPrometheus = {inherit prometheusYml blackboxYml;};
}
