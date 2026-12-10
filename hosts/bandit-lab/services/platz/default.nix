# Daily disk-space job (03:30): duperemove shares identical extents in the big
# data dirs, then a read-only report goes to /var/lib/lab-platz/bericht.txt.
# Nothing is ever deleted here. No podman/docker prune (see webhost/default.nix).
{
  config,
  lib,
  pkgs,
  ...
}: let
  dirs = "/srv/sounds /srv/storage /srv/comfyui/models /srv/ollama /srv/models /srv/music";
  lab-platz = pkgs.writeShellApplication {
    name = "lab-platz";
    runtimeInputs = [pkgs.duperemove pkgs.btrfs-progs pkgs.coreutils pkgs.findutils pkgs.gnugrep config.nix.package];
    text = ''
      state=/var/lib/lab-platz
      dirs=()
      for d in ${dirs}; do
        if [[ -d "$d" ]]; then dirs+=("$d"); fi
      done

      # Dedupe failure fails the unit, but only after the report is written.
      rc=0
      if ((''${#dirs[@]})); then
        duperemove -dr --hashfile="$state/hashes.db" --io-threads=2 --cpu-threads=2 "''${dirs[@]}" || rc=$?
      fi

      tmp="$(mktemp "$state/bericht.XXXXXX")"
      (
        set +eo pipefail
        section() { printf '\n== %s ==\n' "$1"; }
        echo "lab-platz $(date -Is) duperemove-exit=$rc"
        section "btrfs filesystem usage /"
        btrfs filesystem usage /
        section "du -x / (max-depth 2, top 50)"
        du -xh --max-depth=2 / | sort -h | tail -50
        section "btrfs filesystem du -s (dedupe dirs)"
        if ((''${#dirs[@]})); then btrfs filesystem du -s "''${dirs[@]}"; fi
        ${lib.optionalString config.virtualisation.docker.enable ''
        section "docker system df"
        ${config.virtualisation.docker.package}/bin/docker system df
      ''}
        section "empty model files in /srv"
        find /srv -xdev -type f -empty \( -name '*.gguf' -o -name '*.safetensors' \)
        section "nix gc roots (without /proc)"
        nix-store --gc --print-roots | grep -v '^/proc'
        section "caches and leftovers"
        du -sh /var/lib/systemd/coredump /var/tmp /root/.cache /home/*/.cache /var/lib/machines /srv/containers/aiia-create/redis-deploy-*
        true
      ) >"$tmp" 2>&1 || true
      chmod 0644 "$tmp"
      mv -f "$tmp" "$state/bericht.txt"
      exit "$rc"
    '';
  };
in {
  systemd.services.lab-platz = {
    description = "Daily dedupe of lab data dirs and disk-space report";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe lab-platz;
      StateDirectory = "lab-platz";
      # The first run hashes ~500G.
      TimeoutStartSec = "infinity";
      Nice = 19;
      CPUWeight = 20;
      IOWeight = 20;
    };
  };

  systemd.timers.lab-platz = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*-*-* 03:30";
      RandomizedDelaySec = "1h";
      Persistent = true;
    };
  };

  # Daily GC; generations are pruned by count, not age: the newest 5 system
  # generations stay (auto-rebuild only rolls back to the current profile).
  nix.gc.dates = lib.mkForce ["daily"];
  nix.gc.options = lib.mkForce "";
  systemd.services.nix-gc.preStart = "${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --delete-generations +5";

  systemd.coredump.settings.Coredump.MaxUse = "2G";
}
