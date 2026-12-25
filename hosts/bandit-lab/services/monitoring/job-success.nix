# When a job last succeeded, as a node-exporter textfile metric. For jobs that end with exit 0 even
# when they had an error: they touch /var/lib/<job>/last-success after a clean run, this timer
# publishes the file's time, and alerting.nix alerts when it is too old.
# Root, because the jobs' state directories are private to their users.
{pkgs, ...}: let
  textfiles = "/var/lib/node-exporter-textfile";
  collect = pkgs.writeShellApplication {
    name = "lab-job-success";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      tmp=${textfiles}/.lab-job-success.prom.tmp
      {
        echo "# HELP lab_job_last_success_timestamp_seconds Unix time of the job's last run without an error."
        echo "# TYPE lab_job_last_success_timestamp_seconds gauge"
        for job in mail-archiv mrija-watch; do
          # no stamp, no series: the alert rule treats that as an alert
          t=$(stat -c %Y "/var/lib/$job/last-success") || continue
          printf 'lab_job_last_success_timestamp_seconds{job="%s"} %s\n' "$job" "$t"
        done
      } >"$tmp"
      # atomic, so node-exporter never reads half a file
      mv "$tmp" ${textfiles}/lab-job-success.prom
    '';
  };
in {
  systemd.services.lab-job-success = {
    description = "Publish when the lab's jobs last succeeded";
    serviceConfig =
      (import ../haertung.nix).nurEigenes
      // {
        Type = "oneshot";
        TimeoutStartSec = "1min";
        CapabilityBoundingSet = "CAP_DAC_READ_SEARCH"; # look into the 0700 state directories
        ReadWritePaths = [textfiles];
        ExecStart = "${collect}/bin/lab-job-success";
      };
  };
  systemd.timers.lab-job-success = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "5min";
    };
  };
}
