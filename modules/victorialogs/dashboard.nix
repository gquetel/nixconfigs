# The "Fleet errors" Grafana dashboard: one row per host and service with
# errors, for all hosts. The severity comes from the log lines.
{
  lib,
  datasourceUid,
  hosts,
}:
let
  ds = {
    type = "victoriametrics-logs-datasource";
    uid = datasourceUid;
  };

  # We read the lines that journald marks as error or worse. For a container,
  # journald marks all of stderr so, and the line itself tells the severity.
  # The lines that continue a traceback start with a space or a bracket: we
  # count only the first line of each error.
  lines = ''PRIORITY:in(0,1,2,3) -_msg:~"^[\\s}\\])^]"'';

  # The severity of a line, from the first match, read from the bottom:
  # a level word at the start of the message, else the journald level of a
  # system service, else "unknown" (a container line without a level word).
  severity = ''
    | format "unknown" as severity
    | format if (CONTAINER_NAME:"" PRIORITY:3) "error" as severity
    | format if (CONTAINER_NAME:"" PRIORITY:in(0,1,2)) "critical" as severity
    | format if (_msg:~"^.{0,40}(\\b(INFO|DEBUG|NOTICE|TRACE|LOG)\\b|(?i)level.{1,3}(info|debug)|(?i)\\[(info|debug)\\])") "info" as severity
    | format if (_msg:~"^.{0,40}(\\b(WARN|WARNING)\\b|(?i)level.{1,3}warn|(?i)\\[warn(ing)?\\])") "warning" as severity
    | format if (_msg:~"^.{0,40}(\\b(ERROR|ERR)\\b|(?i)level.{1,3}err|(?i)\\[error\\]|(?i)^error:)") "error" as severity
    | format if (_msg:~"^.{0,40}(\\b(FATAL|CRITICAL|CRIT|PANIC|EMERG|ALERT)\\b|(?i)level.{1,3}(fatal|crit|panic))") "critical" as severity
    | filter -severity:=info
  '';

  severities = [
    "critical"
    "error"
    "unknown"
    "warning"
  ];

  colors = {
    critical = "#d9606e";
    error = "#d98a52";
    unknown = "#8f96a3";
    warning = "#c7a94a";
  };

  # $severity and $host are the dashboard menus; "All" is ".*".
  menus = ''severity:~"^(''${severity:regex})$" _HOSTNAME:~"^(''${host:regex})$"'';

  # One row per host and service. The last 24 h are compared with the 24 h
  # before, so the query reads 48 h. A row has the worst severity of its
  # lines in the last 24 h.
  triage = ''
    _time:48h ${lines}
    ${severity}
    | filter ${menus}
    | format "3" as rank
    | format if (severity:=unknown) "2" as rank
    | format if (severity:=error) "1" as rank
    | format if (severity:=critical) "0" as rank
    | stats by (_HOSTNAME, SYSLOG_IDENTIFIER) count() if (_time:24h) n, count() if (_time:[now-48h, now-24h)) before, min(rank) if (_time:24h) worst, max(_time) last, any(_msg) if (_time:24h) sample
    | filter n:>0
    | format "warning" as severity
    | format if (worst:2) "unknown" as severity
    | format if (worst:1) "error" as severity
    | format if (worst:0) "critical" as severity
    | math round((n - before) * 100 / max(before, 1)) as pct, worst * 1000000 - n as score
    | format "<pct> %" as change
    | format if (pct:>0) "+<pct> %" as change
    | format if (before:0) "new" as change
    | rename _HOSTNAME as host, SYSLOG_IDENTIFIER as service
  '';

  # The triage panels read 48 h, whatever the time picker says.
  last48h = {
    timeFrom = "48h";
    hideTimeOverride = true;
  };

  severityStat =
    i: sev:
    {
      id = i + 1;
      type = "stat";
      title = "${sev}: services";
      datasource = ds;
      gridPos = {
        x = i * 6;
        y = 0;
        w = 6;
        h = 3;
      };
      targets = [
        {
          refId = "A";
          datasource = ds;
          queryType = "stats";
          expr = "${triage} | filter severity:=${sev} | stats count() services";
        }
      ];
      options = {
        colorMode = "value";
        graphMode = "none";
        textMode = "value";
        reduceOptions.calcs = [ "lastNotNull" ];
      };
      fieldConfig.defaults = {
        color.mode = "thresholds";
        thresholds = {
          mode = "absolute";
          steps = [
            {
              color = "#8f96a3";
              value = null;
            }
            {
              color = colors.${sev};
              value = 1;
            }
          ];
        };
        noValue = "0";
      };
    }
    // last48h;

  column = name: properties: {
    matcher = {
      id = "byName";
      options = name;
    };
    inherit properties;
  };

  # A click on a service shows its lines in the panels below.
  detailLink = {
    title = "Show the lines of this service";
    url = "/d/fleet-errors/fleet-errors?\${__url_time_range}&\${severity:queryparam}&var-host=\${__data.fields.host}&var-service=\${__data.fields.service}";
  };

  triageTable = {
    id = 5;
    type = "table";
    title = "Errors by host and service, last 24 h";
    description = ''
      Severity of a line: the level word at the start of the message (ERROR,
      WARN, FATAL, level=error...), else the journald level of a system
      service, else unknown. A row shows the worst severity of its lines.
      Click a service to see its lines below.
    '';
    datasource = ds;
    gridPos = {
      x = 0;
      y = 3;
      w = 24;
      h = 13;
    };
    targets = [
      {
        refId = "A";
        datasource = ds;
        queryType = "stats";
        expr = "${triage} | stats by (severity, host, service, sample, change, last, score) sum(n) errors";
      }
    ];
    # The stats query gives one series per row, with the columns as labels.
    # These steps make one table of them, sorted by severity and then count.
    transformations = [
      {
        id = "labelsToFields";
        options.mode = "columns";
      }
      {
        id = "merge";
        options = { };
      }
      {
        id = "convertFieldType";
        options.conversions = [
          {
            targetField = "score";
            destinationType = "number";
          }
          {
            targetField = "last";
            destinationType = "time";
          }
        ];
      }
      {
        id = "sortBy";
        options.sort = [
          {
            field = "score";
            desc = false;
          }
        ];
      }
      {
        id = "organize";
        options = {
          excludeByName = {
            Time = true;
            score = true;
            __name__ = true;
          };
          indexByName = {
            severity = 0;
            host = 1;
            service = 2;
            sample = 3;
            errors = 4;
            Value = 4;
            change = 5;
            last = 6;
          };
        };
      }
    ];
    options = {
      showHeader = true;
      cellHeight = "sm";
    };
    fieldConfig = {
      defaults.custom.align = "auto";
      overrides = [
        (column "severity" [
          {
            id = "custom.cellOptions";
            value.type = "color-text";
          }
          {
            id = "mappings";
            value = [
              {
                type = "value";
                options = lib.mapAttrs (_: c: { color = c; }) colors;
              }
            ];
          }
          {
            id = "custom.width";
            value = 90;
          }
        ])
        (column "host" [
          {
            id = "custom.width";
            value = 90;
          }
        ])
        (column "service" [
          {
            id = "custom.width";
            value = 220;
          }
          {
            id = "links";
            value = [ detailLink ];
          }
        ])
        (column "sample" [
          {
            id = "displayName";
            value = "a message";
          }
        ])
        {
          matcher = {
            id = "byRegexp";
            options = "^(errors|Value)$";
          };
          properties = [
            {
              id = "displayName";
              value = "errors";
            }
            {
              id = "custom.width";
              value = 90;
            }
          ];
        }
        (column "change" [
          {
            id = "displayName";
            value = "vs. day before";
          }
          {
            id = "custom.width";
            value = 120;
          }
        ])
        (column "last" [
          {
            id = "displayName";
            value = "last seen";
          }
          {
            id = "unit";
            value = "dateTimeFromNow";
          }
          {
            id = "custom.width";
            value = 110;
          }
        ])
      ];
    };
  }
  // last48h;

  # The details show all hosts and services, unless the menus narrow them.
  # A part of the service name is enough.
  selected = ''${lines} SYSLOG_IDENTIFIER:~"$service" ${severity} | filter ${menus}'';

  detailRow = {
    id = 6;
    type = "row";
    title = "Lines";
    collapsed = false;
    gridPos = {
      x = 0;
      y = 16;
      w = 24;
      h = 1;
    };
    panels = [ ];
  };

  detailGraph = {
    id = 7;
    type = "timeseries";
    title = "Errors per hour, by host and service";
    datasource = ds;
    gridPos = {
      x = 0;
      y = 17;
      w = 24;
      h = 8;
    };
    interval = "1h";
    targets = [
      {
        refId = "A";
        datasource = ds;
        queryType = "statsRange";
        expr = "${selected} | stats by (_HOSTNAME, SYSLOG_IDENTIFIER) count() errors";
        legendFormat = "{{_HOSTNAME}} / {{SYSLOG_IDENTIFIER}}";
      }
    ];
    fieldConfig.defaults = {
      color.mode = "palette-classic";
      custom = {
        drawStyle = "bars";
        fillOpacity = 70;
        lineWidth = 0;
        stacking.mode = "normal";
      };
    };
    options = {
      legend = {
        showLegend = true;
        displayMode = "table";
        placement = "right";
        calcs = [ "sum" ];
        sortBy = "Total";
        sortDesc = true;
      };
      tooltip = {
        mode = "multi";
        sort = "desc";
      };
    };
  };

  detailLogs = {
    id = 8;
    type = "logs";
    title = "Latest lines";
    datasource = ds;
    gridPos = {
      x = 0;
      y = 25;
      w = 24;
      h = 14;
    };
    targets = [
      {
        refId = "A";
        datasource = ds;
        queryType = "instant";
        expr = selected;
      }
    ];
    options = {
      showTime = true;
      wrapLogMessage = true;
      sortOrder = "Descending";
    };
  };

  multiMenu = name: values: selected: {
    type = "custom";
    inherit name;
    label = name;
    query = lib.concatStringsSep "," values;
    multi = true;
    includeAll = true;
    allValue = ".*";
    current = {
      text = selected;
      value = selected;
    };
  };
in
{
  uid = "fleet-errors";
  title = "Fleet errors";
  tags = [ "logs" ];
  timezone = "browser";
  schemaVersion = 39;
  editable = false;
  refresh = "5m";
  time = {
    from = "now-24h";
    to = "now";
  };
  templating.list = [
    (multiMenu "severity" severities [
      "critical"
      "error"
      "unknown"
    ])
    (multiMenu "host" hosts [ "$__all" ])
    {
      type = "textbox";
      name = "service";
      label = "service";
      query = "";
      current = {
        text = "";
        value = "";
      };
    }
  ];
  panels = lib.imap0 severityStat severities ++ [
    triageTable
    detailRow
    detailGraph
    detailLogs
  ];
}
