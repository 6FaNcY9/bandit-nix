# Alerts leave the lab: a host-side poller forwards firing Grafana alerts to ntfy
# (the pod cannot reach the host's loopback ntfy, and the token must not enter
# the pod), and a template unit reports failed critical units.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.virtualisation.quadlet.networks.proxy.networkConfig) subnets gateways;
  mc = config.bandit-lab.minecraft.enable;
  ntfyEnv = {
    EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
    Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
  };
  ntfy = {
    after = ["ntfy-seed.service"];
    wants = ["ntfy-seed.service"];
  };
  passwordFile = config.sops.secrets."grafana-admin-password".path;

  # Notify on newly firing and on resolved alerts. State: "fingerprint<TAB>name" per firing alert.
  grafanaNotify = pkgs.writeShellApplication {
    name = "grafana-ntfy";
    runtimeInputs = [pkgs.curl pkgs.jq pkgs.coreutils pkgs.gnugrep];
    text = ''
      state=$STATE_DIRECTORY/firing
      down=$STATE_DIRECTORY/grafana-down
      touch "$state"
      send() { # title priority body
        curl -fsS -m 20 -H "Authorization: Bearer $NTFY_TOKEN" -H "Title: $1" -H "Priority: $2" \
          -d "$3" "$NTFY_URL/$NTFY_TOPIC" >/dev/null
      }
      auth() { printf 'user = "admin:%s"\n' "$(cat ${passwordFile})"; }
      if ! alerts=$(curl -fsS -m 20 -K <(auth) \
        "http://127.0.0.1:3000/api/alertmanager/grafana/api/v2/alerts?active=true&silenced=false&inhibited=false"); then
        # the pod starts after this timer's first run at boot: only page once the lab has been up 10 minutes
        [ -e "$down" ] || [ "$(cut -d. -f1 /proc/uptime)" -lt 600 ] || { send "Grafana unreachable" high "Alert polling failed; the monitoring pod may be down." && touch "$down"; }
        exit 0
      fi
      rm -f "$down"
      # a 200 with a body that is not an alert list must not turn every firing alert into "Resolved"
      jq -e 'type == "array"' <<<"$alerts" >/dev/null || exit 0

      next=$(mktemp -p "$STATE_DIRECTORY")
      trap 'rm -f "$next"' EXIT
      jq -r '.[] | [.fingerprint, .labels.alertname, (.labels.severity // "warning"), (.annotations.summary // "")] | @tsv' <<<"$alerts" |
        while IFS=$'\t' read -r fp name sev summary; do
          if grep -q "^$fp"$'\t' "$state"; then
            printf '%s\t%s\n' "$fp" "$name" >>"$next"
          else
            prio=default; [ "$sev" = critical ] && prio=high
            send "Lab alert: $name" "$prio" "$summary" && printf '%s\t%s\n' "$fp" "$name" >>"$next"
          fi
        done || true # a failed send is retried next run; the resolved notices below still go out
      while IFS=$'\t' read -r fp name; do
        [ -n "$fp" ] || continue
        grep -q "^$fp"$'\t' "$next" && continue
        send "Resolved: $name" default "$name is no longer firing" || printf '%s\t%s\n' "$fp" "$name" >>"$next"
      done <"$state"
      mv "$next" "$state"
    '';
  };

  failureNotify = pkgs.writeShellScript "notify-failure" ''
    # a restart loop fails the unit every few seconds: one push per unit per 10 minutes
    stamp=/run/notify-failure-$1
    [ -n "$(${pkgs.findutils}/bin/find "$stamp" -mmin -10 2>/dev/null)" ] && exit 0
    ${pkgs.curl}/bin/curl -fsS -m 20 -H "Authorization: Bearer $NTFY_TOKEN" -H "Title: Unit failed: $1" -H "Priority: high" \
      -d "$(${pkgs.systemd}/bin/systemctl status --no-pager -n 5 "$1" 2>&1 | head -c 1500)" "$NTFY_URL/$NTFY_TOPIC" &&
      touch "$stamp"
  '';
  criticalUnits =
    lib.optionals mc ["minecraft-server-paper" "minecraft-server-velocity"]
    ++ import ./backup-units.nix mc
    ++ ["restic-check" "memory-web" "memory-albert-web" "memory-firma-web" "memory-summarise" "memory-mirror" "memory-index"]
    ++ lib.optional (mc && config.bandit-lab.mcbots.enable) "docker-mcbots";
in {
  # The memory*.service units come from the podman quadlet generator, so their OnFailure goes in the .container file.
  virtualisation.quadlet.containers = lib.genAttrs ["memory" "memory-albert" "memory-firma" "vaultwarden" "mrija-archive" "aiia-mysql" "aiia-ghost"] (_: {unitConfig.OnFailure = "notify-failure@%n.service";});

  systemd.services =
    {
      grafana-ntfy =
        ntfy
        // {
          description = "Forward firing Grafana alerts to ntfy";
          serviceConfig =
            ntfyEnv
            // {
              Type = "oneshot";
              StateDirectory = "grafana-ntfy";
              ExecStart = "${grafanaNotify}/bin/grafana-ntfy";
              # oneshot has no start limit by default: a hung run would stop every later alert
              TimeoutStartSec = "2min";
            };
        };
      "notify-failure@" =
        ntfy
        // {
          description = "ntfy: %i failed";
          serviceConfig = ntfyEnv // {
            ExecStart = "${failureNotify} %i";
            TimeoutStartSec = "2min";
          };
        };
    }
    // lib.genAttrs criticalUnits (_: {unitConfig.OnFailure = "notify-failure@%n.service";});

  systemd.timers.grafana-ntfy = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "1min";
    };
  };

  # The monitoring pod (proxy network) probes Velocity on the host gateway.
  networking.firewall = lib.mkIf mc {
    extraCommands = "iptables -A nixos-fw -s ${lib.head subnets} -d ${lib.head gateways} -p tcp --dport 25565 -j nixos-fw-accept";
    extraStopCommands = "iptables -D nixos-fw -s ${lib.head subnets} -d ${lib.head gateways} -p tcp --dport 25565 -j nixos-fw-accept || true";
  };
}
