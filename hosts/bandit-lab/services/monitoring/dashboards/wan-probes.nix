# Small purpose-built dashboard for the blackbox WAN probes (community
# blackbox dashboards assume datasource UIDs we do not control).
{pkgs}:
pkgs.writeText "grafana-dashboard-wan-probes.json" (builtins.toJSON {
  title = "Public Endpoint Probes";
  uid = "wan-probes";
  schemaVersion = 39;
  version = 1;
  editable = false;
  timezone = "browser";
  refresh = "30s";
  time = {
    from = "now-6h";
    to = "now";
  };
  panels = [
    {
      id = 1;
      type = "stat";
      title = "Public endpoint reachability";
      description = "Accepts HTTP 200, 302, or 303. A Cloudflare Access redirect does not prove tunnel or origin health.";
      datasource = {
        type = "prometheus";
        uid = "prometheus";
      };
      gridPos = {
        h = 8;
        w = 24;
        x = 0;
        y = 0;
      };
      targets = [
        {
          refId = "A";
          expr = ''probe_success{job="blackbox-wan"}'';
          legendFormat = "{{instance}}";
        }
      ];
      fieldConfig = {
        defaults = {
          mappings = [
            {
              type = "value";
              options = {
                "0" = {
                  text = "DOWN";
                  color = "red";
                };
                "1" = {
                  text = "UP";
                  color = "green";
                };
              };
            }
          ];
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "red";
                value = null;
              }
              {
                color = "green";
                value = 1;
              }
            ];
          };
        };
        overrides = [];
      };
      options = {
        colorMode = "background";
        graphMode = "none";
        justifyMode = "auto";
        orientation = "auto";
        reduceOptions = {
          calcs = ["lastNotNull"];
          fields = "";
          values = false;
        };
        textMode = "value";
      };
    }
    {
      id = 2;
      type = "timeseries";
      title = "Probe duration";
      datasource = {
        type = "prometheus";
        uid = "prometheus";
      };
      gridPos = {
        h = 8;
        w = 12;
        x = 0;
        y = 8;
      };
      targets = [
        {
          refId = "A";
          expr = ''probe_duration_seconds{job="blackbox-wan"}'';
          legendFormat = "{{instance}}";
        }
      ];
      fieldConfig = {
        defaults = {unit = "s";};
        overrides = [];
      };
      options = {
        legend = {
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
        };
        tooltip = {
          mode = "multi";
          sort = "none";
        };
      };
    }
    {
      id = 3;
      type = "timeseries";
      title = "TLS certificate expiry";
      datasource = {
        type = "prometheus";
        uid = "prometheus";
      };
      gridPos = {
        h = 8;
        w = 12;
        x = 12;
        y = 8;
      };
      targets = [
        {
          refId = "A";
          expr = ''(probe_ssl_earliest_cert_expiry{job="blackbox-wan"} - time()) / 86400'';
          legendFormat = "{{instance}}";
        }
      ];
      fieldConfig = {
        defaults = {unit = "d";};
        overrides = [];
      };
      options = {
        legend = {
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
        };
        tooltip = {
          mode = "multi";
          sort = "none";
        };
      };
    }
  ];
})
