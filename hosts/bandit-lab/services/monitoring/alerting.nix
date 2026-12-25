{
  config,
  pkgs,
  ...
}: let
  mc = config.bandit-lab.minecraft.enable;
  # One instant query plus a threshold. noData is "Alerting" for series that must
  # exist (a missing unit metric must not sit green), "OK" where absence is healthy.
  rule = {
    uid,
    title,
    for,
    severity,
    summary,
    expr,
    op,
    threshold,
    noData,
    window ? 300,
  }:
    "            "
    + pkgs.lib.removeSuffix "\n            " (builtins.replaceStrings ["\n"] ["\n            "] ''
      - uid: ${uid}
        title: ${title}
        condition: C
        for: ${for}
        noDataState: ${noData}
        labels:
          severity: ${severity}
        annotations:
          summary: "${summary}"
        data:
          - refId: A
            relativeTimeRange: {from: ${toString window}, to: 0}
            datasourceUid: prometheus
            model:
              editorMode: code
              expr: ${expr}
              instant: true
              range: false
              refId: A
              intervalMs: 1000
              maxDataPoints: 43200
          - refId: C
            relativeTimeRange: {from: ${toString window}, to: 0}
            datasourceUid: __expr__
            model:
              type: threshold
              refId: C
              expression: A
              intervalMs: 1000
              maxDataPoints: 43200
              datasource: {type: __expr__, uid: __expr__}
              conditions:
                - evaluator: {type: ${op}, params: [${toString threshold}]}
    '');
  backupUnits = suffix: builtins.concatStringsSep "|" (map (u: u + suffix) (import ./backup-units.nix mc));
  # Datasource + dashboard provider + alert rules, file-provisioned so the
  # stack is reproducible from a fresh volume. NOTE: the result must contain
  # real files (cp -L), not symlinkJoin/linkFarm links — Docker bind-mounts
  # the directory, and symlinks pointing into /nix/store would dangle inside
  # the container.
  grafanaProvisioning = let
    datasources = pkgs.writeTextDir "datasources/prometheus.yaml" ''
      apiVersion: 1
      datasources:
        - name: Prometheus
          uid: prometheus
          type: prometheus
          access: proxy
          url: http://localhost:9090
          isDefault: true
    '';
    # Blocky's query log, read-only role over the Unix socket (host starting
    # with "/" is a socket dir for lib/pq). Postgres stays off TCP; a socket
    # host keeps it that way.
    datasourceBlocky = pkgs.writeTextDir "datasources/blocky.yaml" ''
      apiVersion: 1
      datasources:
        - name: Blocky Query Log
          uid: blocky-log
          type: grafana-postgresql-datasource
          access: proxy
          url: /run/postgresql
          user: grafana
          isDefault: false
          jsonData:
            database: blocky
            sslmode: disable
            postgresVersion: 1600
    '';
    dashboards = pkgs.writeTextDir "dashboards/bandit-lab.yaml" ''
      apiVersion: 1
      providers:
        - name: bandit-lab
          type: file
          disableDeletion: true
          editable: false
          updateIntervalSeconds: 60
          options:
            path: /var/lib/grafana-dashboards
            foldersFromFilesStructure: false
    '';
    alerting = pkgs.writeTextDir "alerting/bandit-lab.yaml" ''
            apiVersion: 1
            ${pkgs.lib.optionalString (!mc) "deleteRules: [{orgId: 1, uid: bandit-lab-minecraft-down}, {orgId: 1, uid: bandit-lab-minecraft-port-down}]"}
            groups:
              - orgId: 1
                name: bandit-lab
                folder: Bandit Lab
                interval: 1m
                rules:
                  - uid: bandit-lab-scrape-down
                    title: Scrape target down
                    condition: C
                    for: 5m
                    labels:
                      severity: critical
                    annotations:
                      summary: "Prometheus cannot scrape {{ $labels.job }} ({{ $labels.instance }})"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: prometheus
                        model:
                          editorMode: code
                          expr: up
                          instant: true
                          range: false
                          refId: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: lt, params: [1]}
                  - uid: bandit-lab-wan-probe-down
                    title: Public endpoint probe failing
                    condition: C
                    for: 3m
                    labels:
                      severity: critical
                    annotations:
                      summary: "Public endpoint HTTP probe for {{ $labels.instance }} is failing"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: prometheus
                        model:
                          editorMode: code
                          expr: probe_success{job="blackbox-wan"}
                          instant: true
                          range: false
                          refId: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: lt, params: [1]}
                  - uid: bandit-lab-origin-probe-down
                    title: Direct origin probe failing
                    condition: C
                    for: 3m
                    labels:
                      severity: critical
                    annotations:
                      summary: "Direct origin HTTP probe for {{ $labels.instance }} is failing"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: prometheus
                        model:
                          editorMode: code
                          expr: probe_success{job="blackbox-origin"}
                          instant: true
                          range: false
                          refId: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 300, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: lt, params: [1]}
                  - uid: bandit-lab-disk-low
                    title: Root filesystem almost full
                    condition: C
                    for: 15m
                    labels:
                      severity: warning
                    annotations:
                      summary: "Root filesystem below 15% free on {{ $labels.instance }}"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 900, to: 0}
                        datasourceUid: prometheus
                        model:
                          editorMode: code
                          expr: node_filesystem_avail_bytes{mountpoint="/", fstype!="tmpfs"} / node_filesystem_size_bytes{mountpoint="/"} * 100
                          instant: true
                          range: false
                          refId: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 900, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: lt, params: [15]}
                  - uid: bandit-lab-memory-low
                    title: Memory almost exhausted
                    condition: C
                    for: 10m
                    labels:
                      severity: warning
                    annotations:
                      summary: "Available memory below 10% on {{ $labels.instance }}"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 600, to: 0}
                        datasourceUid: prometheus
                        model:
                          editorMode: code
                          expr: node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100
                          instant: true
                          range: false
                          refId: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 600, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: lt, params: [10]}
      ${rule {
        uid = "bandit-lab-disk-fill-7d";
        title = "Root filesystem full within 7 days";
        for = "30m";
        severity = "warning";
        summary = "Root filesystem on {{ $labels.instance }} is projected to fill within 7 days";
        expr = ''predict_linear(node_filesystem_avail_bytes{mountpoint="/", fstype!="tmpfs"}[6h], 7*86400)'';
        op = "lt";
        threshold = 0;
        noData = "OK";
        window = 21600;
      }}
      ${rule {
        uid = "bandit-lab-backup-failed";
        title = "Backup job failed";
        for = "5m";
        severity = "critical";
        summary = "{{ $labels.name }} is in the failed state";
        expr = ''node_systemd_unit_state{name=~"${backupUnits ".service"}", state="failed"}'';
        op = "gt";
        threshold = 0;
        noData = "Alerting";
      }}
      ${rule {
        uid = "bandit-lab-backup-stale";
        title = "No backup run for 36 hours";
        for = "10m";
        severity = "critical";
        summary = "The {{ $labels.name }} has not fired for more than 36 hours";
        # A timer that has not fired since boot reports 0: count from boot then, so a reboot does not page.
        expr = ''time() - (node_systemd_timer_last_trigger_seconds{name=~"${backupUnits ".timer"}"} > 0 or on(name) (node_systemd_timer_last_trigger_seconds{name=~"${backupUnits ".timer"}"} * 0 + on() group_left() max(node_boot_time_seconds)))'';
        op = "gt";
        threshold = 129600;
        noData = "Alerting";
        window = 600;
      }}
      ${rule {
        uid = "bandit-lab-update-failing";
        title = "Lab update is failing";
        for = "0m";
        severity = "critical";
        summary = "lab-update-apply failed, main is not deployed (journalctl -u lab-update-apply)";
        # Hourly unit, "failed" only between two runs: 90 minutes bridge the run itself. Not in criticalUnits: that would page every hour.
        expr = ''max_over_time(node_systemd_unit_state{name="lab-update-apply.service", state="failed"}[90m])'';
        op = "gt";
        threshold = 0;
        noData = "OK";
        window = 5400;
      }}
      ${rule {
        uid = "bandit-lab-update-stale";
        title = "Lab update not completed for 3 hours";
        # 90 minutes old (threshold) and that for 90 minutes: 3 hours in all. "for" is longer than one hourly
        # run, because the value first exists after the updater that writes it has run once.
        for = "90m";
        severity = "critical";
        summary = "main has not been fully deployed for 3 hours (failing, timer stopped or reboot pending)";
        expr = ''time() - lab_update_last_ok_timestamp_seconds'';
        op = "gt";
        threshold = 5400;
        noData = "Alerting";
      }}
      ${pkgs.lib.optionalString mc (rule {
        uid = "bandit-lab-minecraft-down";
        title = "Minecraft or bot hub not active";
        for = "5m";
        severity = "critical";
        summary = "{{ $labels.name }} has not been active for 5 minutes";
        # + minecraft_sleeping (bandit-craft mc-sleep, textfile collector): a stack put to sleep on purpose is not down.
        expr = ''node_systemd_unit_state{name=~"minecraft-server-paper.service|docker-mcbots.service", state="active"} + on() group_left() (max(minecraft_sleeping) or vector(0))'';
        op = "lt";
        threshold = 1;
        noData = "Alerting";
      })}
      ${pkgs.lib.optionalString mc (rule {
        uid = "bandit-lab-minecraft-port-down";
        title = "Minecraft port probe failing";
        for = "3m";
        severity = "critical";
        summary = "TCP probe of Velocity ({{ $labels.instance }}) is failing";
        expr = ''probe_success{job="blackbox-minecraft"}'';
        op = "lt";
        threshold = 1;
        noData = "Alerting";
      })}
      ${rule {
        uid = "bandit-lab-blocky-down";
        title = "Tailnet DNS (Blocky) down";
        for = "5m";
        severity = "critical";
        summary = "Prometheus cannot scrape Blocky ({{ $labels.instance }}): tailnet DNS is likely down";
        # Restart=always keeps the unit out of "failed", so no OnFailure push: watch the scrape instead.
        expr = ''up{job="blocky"}'';
        op = "lt";
        threshold = 1;
        noData = "Alerting";
      }}
      ${rule {
        uid = "bandit-lab-gpu-metrics-absent";
        title = "GPU metrics missing";
        for = "10m";
        severity = "warning";
        summary = "No nvidia_smi series for 10 minutes: GPU exporter or nvidia-smi is broken";
        expr = ''absent_over_time(nvidia_smi_temperature_gpu[10m])'';
        op = "gt";
        threshold = 0;
        noData = "OK";
        window = 600;
      }}
      ${rule {
        uid = "bandit-lab-aiia-live-failing";
        title = "aiia.at live check failing";
        for = "1m";
        severity = "critical";
        summary = "{{ $labels.instance }} failed its last two checks";
        # The probes run hourly (119m holds exactly the last two), healthz every 5 minutes (9m: the last two).
        expr = ''max_over_time(probe_success{job="aiia-live"}[119m]) or label_replace(max_over_time(aiia_healthz_ok[9m]), "instance", "http://127.0.0.1:3080/healthz", "", "")'';
        op = "lt";
        threshold = 1;
        noData = "OK";
        window = 7140;
      }}
      ${rule {
        uid = "bandit-lab-aiia-stats-stale";
        title = "aiia numbers not collected for 30 minutes";
        for = "5m";
        severity = "warning";
        summary = "aiia-create-stats has not collected the aiia numbers for more than 30 minutes";
        expr = ''time() - aiia_stats_last_success_timestamp_seconds'';
        op = "gt";
        threshold = 1800;
        noData = "Alerting";
      }}
      ${rule {
        uid = "bandit-lab-mail-archiv-stale";
        title = "Mail archive not synced for 6 hours";
        for = "30m";
        severity = "warning";
        summary = "mail-archiv has had no run without an error for more than 6 hours: journalctl -u mail-archiv";
        # The scrape job owns the label "job", so Prometheus stores the metric's own one as exported_job.
        expr = ''time() - lab_job_last_success_timestamp_seconds{exported_job="mail-archiv"}'';
        op = "gt";
        threshold = 21600;
        noData = "Alerting";
      }}
      ${rule {
        uid = "bandit-lab-mrija-watch-stale";
        title = "mrija-watch without a clean run for 36 hours";
        for = "30m";
        severity = "warning";
        summary = "mrija-watch has had no run without an error for more than 36 hours: journalctl -u mrija-watch-collect";
        expr = ''time() - lab_job_last_success_timestamp_seconds{exported_job="mrija-watch"}'';
        op = "gt";
        threshold = 129600;
        noData = "Alerting";
      }}
                  # Malware spike: at least one client with >= 20 blocked
                  # malware-list hits in 10 min. The query returns a single count
                  # of such clients (a scalar the threshold can read directly; a
                  # multi-column table frame is fragile in SSE). SQL datasource
                  # (blocky-log), so it needs its own block, not the Prometheus
                  # `rule` helper; grafana-ntfy forwards it unchanged.
                  - uid: bandit-lab-malware-requests
                    title: Malware-Anfragen
                    condition: C
                    for: 0m
                    noDataState: OK
                    labels:
                      severity: warning
                    annotations:
                      summary: "Ein Gerät im Heimnetz hat in 10 Minuten >= 20 Malware-Domains angefragt (siehe Netzwerk-Dashboard)"
                    data:
                      - refId: A
                        relativeTimeRange: {from: 600, to: 0}
                        datasourceUid: blocky-log
                        model:
                          editorMode: code
                          rawSql: "SELECT count(*) AS value FROM (SELECT 1 FROM log_entries WHERE request_ts > now() - interval '10 minutes' AND reason ILIKE '%malware%' GROUP BY client_name HAVING count(*) >= 20) spikes"
                          format: table
                          refId: A
                          datasource: {type: grafana-postgresql-datasource, uid: blocky-log}
                          intervalMs: 1000
                          maxDataPoints: 43200
                      - refId: C
                        relativeTimeRange: {from: 600, to: 0}
                        datasourceUid: __expr__
                        model:
                          type: threshold
                          refId: C
                          expression: A
                          intervalMs: 1000
                          maxDataPoints: 43200
                          datasource: {type: __expr__, uid: __expr__}
                          conditions:
                            - evaluator: {type: gt, params: [0]}
    '';
  in
    pkgs.runCommand "grafana-provisioning" {} ''
      mkdir -p $out
      cp -rL ${datasources}/datasources $out/datasources
      chmod -R u+w $out/datasources
      cp -L ${datasourceBlocky}/datasources/blocky.yaml $out/datasources/blocky.yaml
      cp -rL ${dashboards}/dashboards $out/dashboards
      cp -rL ${alerting}/alerting $out/alerting
    '';
in {
  _module.args.monitoringProvisioning = {inherit grafanaProvisioning;};
}
