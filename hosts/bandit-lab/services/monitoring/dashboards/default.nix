# Grafana's dashboards, one file each; default.nix collects them into the folder Grafana reads.
{
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  # Tailnet suffix for the service links, e.g. ntopng.tail7facc9.ts.net.
  tailnet = lib.removePrefix "bandit-lab." repoConfig.lab.tailnetFqdn;
  bausteine = import ./bausteine.nix {inherit lib;};
  bild = datei: pkgs.newScope {inherit bausteine tailnet;} datei {};

  # grafana.com id 1860 rev 45 (Node Exporter Full). Pinned by hash; bump the
  # revision deliberately. Uses a datasource template variable, so it picks
  # up the provisioned Prometheus datasource without patching.
  dashboardNodeExporter = pkgs.fetchurl {
    name = "grafana-dashboard-node-exporter-full.json";
    url = "https://grafana.com/api/dashboards/1860/revisions/45/download";
    hash = "sha256-GExrdAnzBtp1Ul13cvcZRbEM6iOtFrXXjEaY6g6lGYY=";
  };

  grafanaDashboards = pkgs.runCommand "grafana-dashboards" {} ''
    mkdir -p $out
    cp -L ${bild ./aiia.nix} $out/aiia.json
    cp -L ${bild ./netzwerk.nix} $out/netzwerk.json
    cp -L ${bild ./lab-overview.nix} $out/lab-overview.json
    cp -L ${dashboardNodeExporter} $out/node-exporter-full.json
    cp -L ${bild ./wan-probes.nix} $out/wan-probes.json
    cp -L ${bild ./origin-probes.nix} $out/origin-probes.json
  '';
in {
  _module.args.monitoringDashboards = {inherit grafanaDashboards;};
}
