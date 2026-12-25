# Keep origin failures visible independently of public Access redirects.
{pkgs}:
pkgs.writeText "grafana-dashboard-origin-probes.json" (builtins.toJSON {
  title = "Direct Origin Probes";
  uid = "origin-probes";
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
      title = "Direct origin health";
      description = "Requires HTTP 200 without redirects from the container health endpoint. Does not exercise Traefik, Cloudflare Tunnel, or Access.";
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
          expr = ''probe_success{job="blackbox-origin"}'';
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
  ];
})
