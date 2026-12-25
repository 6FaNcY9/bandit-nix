# Panels, thresholds and data sources the dashboards share.
{lib}: rec {
  prometheusDs = {
    type = "prometheus";
    uid = "prometheus";
  };

  refIds = lib.stringToCharacters "ABCDEFGHIJ";

  statPanel = {
    id,
    x,
    title,
    expr,
    unit ? "none",
    steps,
  }: {
    inherit id title;
    type = "stat";
    datasource = prometheusDs;
    gridPos = {
      h = 4;
      w = 3;
      inherit x;
      y = 0;
    };
    targets = [
      {
        refId = "A";
        inherit expr;
        instant = true;
      }
    ];
    fieldConfig = {
      defaults = {
        inherit unit;
        decimals = 0;
        thresholds = {
          mode = "absolute";
          inherit steps;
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
  };

  rowPanel = id: y: title: {
    inherit id title;
    type = "row";
    collapsed = false;
    gridPos = {
      h = 1;
      w = 24;
      x = 0;
      inherit y;
    };
    panels = [];
  };

  graphPanel = {
    id,
    x,
    y,
    w,
    title,
    targets,
    unit,
    max ? null,
    stack ? false,
    hideLegend ? false,
    overrides ? [],
  }: {
    inherit id title;
    type = "timeseries";
    datasource = prometheusDs;
    gridPos = {
      h = 8;
      inherit w x y;
    };
    targets =
      lib.imap0 (i: {
        expr,
        legend,
      }: {
        refId = lib.elemAt refIds i;
        inherit expr;
        legendFormat = legend;
      })
      targets;
    fieldConfig = {
      defaults =
        {
          inherit unit;
          min = 0;
          custom = {
            fillOpacity = 10;
            stacking.mode =
              if stack
              then "normal"
              else "none";
          };
        }
        // lib.optionalAttrs (max != null) {inherit max;};
      inherit overrides;
    };
    options = {
      legend = {
        displayMode = "list";
        placement = "bottom";
        showLegend = !hideLegend;
      };
      tooltip.mode = "multi";
    };
  };

  countSteps = [
    {
      color = "green";
      value = null;
    }
    {
      color = "red";
      value = 1;
    }
  ];

  # Green above `ok`, orange above `warn`, red below (percent-free style).
  lowIsBad = warn: ok: [
    {
      color = "red";
      value = null;
    }
    {
      color = "orange";
      value = warn;
    }
    {
      color = "green";
      value = ok;
    }
  ];

  highIsBad = warn: bad: [
    {
      color = "green";
      value = null;
    }
    {
      color = "orange";
      value = warn;
    }
    {
      color = "red";
      value = bad;
    }
  ];

  unitOverride = name: unit: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = [
      {
        id = "unit";
        value = unit;
      }
    ];
  };

  # aiia.at usage (aiia-create-stats, counts only) and the hourly live check
  # (job aiia-live). German titles: the owner reads this one.
  plainSteps = [
    {
      color = "blue";
      value = null;
    }
  ];
}
