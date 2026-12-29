{
  config,
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  repoDir = "/etc/nixos/bandit-nix";
  repositoryUrl = "https://github.com/6FaNcY9/bandit-nix.git";
  signingKeyFingerprint = "4D8770567A65FE1369E2BCC1611871842A8C1619";
  phoneSigningKeyFingerprint = "EED481B02CA38F6764056E3A2638AEF73F1A5A45";

  labUpdate = pkgs.writeShellScriptBin "lab-update" ''
    set -euo pipefail
    export LC_ALL=C

    mode="''${1:-check}"
    allow_non_ff=0
    repo="${repoDir}"
    git="${pkgs.git}/bin/git"

    usage() {
      echo "Usage: lab-update [check | apply [--allow-non-ff] | approve <commit> | spec [<system>]]" >&2
      exit 2
    }
    # For what only the owner decides. Never used by the systemd units, and a
    # flake check keeps it out of every ExecStart. systemd sets INVOCATION_ID
    # for every unit (timers, systemd-run, wrapper scripts the flake lint
    # cannot see into). sudo resets the environment, so a human running
    # `sudo lab-update ...` is unaffected.
    manual_only() {
      if [[ -n "''${INVOCATION_ID:-}" ]]; then
        echo "$1 is manual-only and refused inside a systemd unit" >&2
        exit 2
      fi
    }
    [[ $# -le 2 ]] || usage
    case "$mode" in
      check) [[ -z "''${2:-}" ]] || usage ;;
      apply)
        case "''${2:-}" in
          "") ;;
          --allow-non-ff)
            # Manual override for a reviewed history rewrite.
            manual_only "$2"
            allow_non_ff=1
            ;;
          *) usage ;;
        esac
        ;;
      approve)
        [[ "''${2:-}" =~ ^[0-9a-f]{40}$ ]] || usage
        manual_only approve
        ;;
      spec) [[ $# -eq 1 || -n "$2" ]] || usage ;;
      *) usage ;;
    esac

    store_dir=/nix/store
    store_re="$store_dir/[0-9a-z]{32}-[^[:space:]:,;\"']+"
    vw_data=/srv/containers/vaultwarden/data
    vw_snapshots=/var/backup/vaultwarden-vor-update
    approval=/var/lib/lab-update/approved

    # Content of a store path. An unreadable file, a dead link or an empty directory is an error.
    path_sum() {
      local sums
      if [[ -d "$1" ]]; then
        sums="$(cd "$1" && find -L . ! -type d -print0 | sort -z | xargs -0 -r sha256sum)" || return 1
        [[ -n "$sums" ]] || return 1
        sha256sum <<<"$sums" | cut -c1-64
      else
        sha256sum <"$1" | cut -c1-64
      fi
    }
    # Two ways to compare text from stdin that names store paths. By content: a path that was only
    # rebuilt stays equal.
    vw_by_content() {
      local line p sum
      while IFS= read -r line; do
        while [[ "$line" =~ $store_re ]]; do
          p="''${BASH_REMATCH[0]}"
          sum="$(path_sum "$p")" || return 1
          [[ -n "$sum" ]] || return 1
          # Only this occurrence: another path may start with the same text.
          line="''${line/"$p"/"<''${p#"$store_dir"/*-}@$sum>"}"
        done
        printf '%s\n' "$line"
      done
    }
    # By package name without hash and version, so an ordinary package update stays equal. The quadlet
    # hash repeats the container file with its store paths; that file is compared itself.
    vw_by_name() {
      sed -E \
        -e '/^X-QuadletNixConfigHash=/d' \
        -e "s#$store_dir/[0-9a-z]{32}-([A-Za-z0-9+._?=]+(-[A-Za-z+._?=][A-Za-z0-9+._?=]*)*)(-[0-9][A-Za-z0-9+._?=-]*)?#<\1>#g"
    }
    # The tmpfiles rules whose path is, contains or lies in the vault's directory. Globs are matched per
    # path component; a component with other special characters (brackets, braces, specifiers, escapes)
    # counts as a match. Fails without a rule for the directory itself.
    vw_tmpfiles() { # <system>
      ${pkgs.gawk}/bin/awk -v dir="''${vw_data%/data}" '
        function glob(p, s, c) {
          if (p == "") return s == ""
          c = substr(p, 1, 1)
          if (c == "*") return glob(substr(p, 2), s) || (s != "" && glob(p, substr(s, 2)))
          return s != "" && (c == "?" || c == substr(s, 1, 1)) && glob(substr(p, 2), substr(s, 2))
        }
        function hits(p, a, b, i, n, m) {
          gsub(/["\047]/, "", p)
          gsub(/\/+/, "/", p)
          sub(/\/$/, "", p)
          if (p == "") return 1
          if (p !~ /^\//) return 1
          n = split(p, a, "/")
          m = split(dir, b, "/")
          for (i = 2; i <= n && i <= m; i++) {
            if (a[i] ~ /[][{}%\\]/) return 1
            if (!glob(a[i], b[i])) return 0
          }
          if (n >= m) own = 1
          return 1
        }
        NF && $1 !~ /^#/ && hits($2)
        END { exit !own }
      ' "$1"/etc/tmpfiles.d/*.conf | sort -u
    }
    # The scripts NixOS writes for a unit (`script`, `preStart`, ...), named in the unit's text on stdin,
    # each with the files of the store it names directly (restic's backupPrepareCommand is one).
    vw_scripts() {
      local paths p q body
      paths="$(grep -oE "$store_dir/[0-9a-z]{32}-unit-script-[^/[:space:]:;\"']+")" || return 0
      while IFS= read -r p; do
        body="$(find -L "$p" ! -type d -print0 | sort -z | xargs -0 -r cat)" || return 1
        [[ -n "$body" ]] || return 1
        printf '### %s\n%s\n' "$p" "$body"
        while IFS= read -r q; do
          [[ -f "$q" ]] || continue
          printf '#### %s\n' "$q"
          cat "$q" || return 1
          # In the order of the script: sorted by hash, any rebuilt package could swap two files and count as a change.
        done < <(grep -oE "$store_dir/[0-9a-z]{32}-[^/[:space:]:;\"']+" <<<"$body" | ${pkgs.gawk}/bin/awk '!seen[$0]++')
      done <<<"$paths"
    }
    # Says why a system cannot be read; always fails.
    vw_unreadable() {
      echo "Vaultwarden configuration of ''${s:-(no system)}: $1" >&2
      return 1
    }
    # What decides over the vault's data in a built system: the container unit with its drop-ins, the
    # environment template, the tmpfiles rules of its directory, and every unit that names the vault,
    # itself or in its scripts. Fails when any part is missing, empty or unreadable.
    vw_spec() { # <system>
      local s="$1" unit env part files f text scripts units=0
      # An empty path would read the running /etc.
      [[ -n "$s" && -d "$s/etc" ]] || vw_unreadable "no such system" || return 1
      unit="$s/etc/containers/systemd/vaultwarden.container"
      env="$s/etc/lab-update/vaultwarden-env"

      echo "# container"
      ${pkgs.gawk}/bin/awk '/^\[/ {on = ($0 == "[Container]")} on && /^Image=./ {found = 1} END {exit !found}' "$unit" \
        || vw_unreadable "vaultwarden.container has no [Container] section with an image" || return 1
      part="$(grep -v '^[[:space:]]*$' "$unit")" || vw_unreadable "vaultwarden.container" || return 1
      vw_by_content <<<"$part" || vw_unreadable "a store path in vaultwarden.container" || return 1

      echo "# environment"
      grep -q '[^[:space:]]' "$env" || vw_unreadable "the environment template is missing or empty" || return 1
      cat "$env" || vw_unreadable "the environment template" || return 1

      echo "# tmpfiles"
      part="$(vw_tmpfiles "$s")" || vw_unreadable "no tmpfiles rule for the vault's directory" || return 1
      vw_by_content <<<"$part" || vw_unreadable "a store path in a tmpfiles rule" || return 1

      echo "# units"
      files="$(cd "$s/etc" && find -L containers/systemd systemd/system systemd/user ! -type d | sort)" \
        || vw_unreadable "the unit directories" || return 1
      while IFS= read -r f; do
        [[ "$f" != containers/systemd/vaultwarden.container ]] || continue
        if [[ -f "$s/etc/$f" ]]; then
          text="$(<"$s/etc/$f")" || vw_unreadable "$f" || return 1
          if [[ "$text" == *-unit-script-* ]]; then
            scripts="$(vw_scripts <<<"$text")" || vw_unreadable "a script of $f" || return 1
            text+=$'\n'"$scripts"
          fi
        else
          # A masked unit, or a link to what a generator writes at boot.
          text="-> $(readlink -m "$s/etc/$f")" || vw_unreadable "$f" || return 1
        fi
        case "$f $text" in
          *vaultwarden* | *"''${vw_data%/data}"*) ;;
          # Drop-ins for every container or service apply to the vault too.
          containers/systemd/container.d/* | systemd/system/service.d/*) ;;
          *) continue ;;
        esac
        units=1
        echo "## $f"
        case "$f" in
          containers/systemd/vaultwarden.container.d/* | containers/systemd/container.d/*)
            vw_by_content <<<"$text" || vw_unreadable "a store path in $f" || return 1
            ;;
          *) vw_by_name <<<"$text" || vw_unreadable "$f" || return 1 ;;
        esac
      done <<<"$files"
      [[ "$units" == 1 ]] || vw_unreadable "no unit names the vault"
    }
    # One consistent, checked copy of the vault in <dir>: the database first, then the attachments.
    vw_copy() { # <dir>
      local rc=0
      # sqlite3 would create a missing database.
      [[ -s "$vw_data/db.sqlite3" ]] || return 1
      install -d -m 0700 "$1" || return 1
      ${pkgs.sqlite}/bin/sqlite3 -cmd ".timeout 10000" "$vw_data/db.sqlite3" ".backup '$1/db.sqlite3'" || return 1
      [[ "$(${pkgs.sqlite}/bin/sqlite3 "$1/db.sqlite3" 'PRAGMA integrity_check;')" == ok ]] || return 1
      [[ "$(${pkgs.sqlite}/bin/sqlite3 "$1/db.sqlite3" 'SELECT count(*) FROM users;')" -gt 0 ]] || return 1
      ${pkgs.rsync}/bin/rsync -a --exclude '/db.sqlite3*' --exclude /icon_cache "$vw_data/" "$1/" || rc=$?
      # 24: a file vanished while it was read (the server is running)
      [[ "$rc" == 0 || "$rc" == 24 ]]
    }
    # The copy is built next to its place and moved there only when it is complete. The newest three
    # complete ones of each kind stay; a failed try leaves nothing behind.
    vw_snapshot() {
      local kind=lauf base now dir
      [[ "$vw_changed" == 0 ]] || kind=freigabe
      base="''${vw_snapshots:?}/$kind"
      now="$(date -u +%Y%m%dT%H%M%SZ)" || return 1
      dir="$base/$now-''${after:0:12}"
      install -d -m 0700 "$vw_snapshots" "$base" || return 1
      rm -rf -- "''${vw_snapshots:?}"/{lauf,freigabe}/*.partial || return 1
      if ! vw_copy "$dir.partial" || ! mv -T "$dir.partial" "$dir"; then
        rm -rf -- "''${dir:?}.partial"
        return 1
      fi
      # The new copy stays, plus the two newest older ones. Names from the future (the clock was wrong)
      # neither count nor go; they count once their time has passed.
      find "''${base:?}" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*T[0-9]*Z-*' ! -name '*.partial' \
        | ${pkgs.gawk}/bin/awk -v now="$base/$now" '$0 < now' \
        | sort -r | tail -n +3 | xargs -r -d '\n' rm -rf -- || true
      echo "Vaultwarden snapshot: $dir"
    }
    # For Grafana: when a run last ended with main running and healthy. A selected but not yet booted
    # system writes nothing on purpose.
    mark_ok() {
      local f=/var/lib/node-exporter-textfile/lab_update.prom
      printf 'lab_update_last_ok_timestamp_seconds %s\n' "$(date +%s)" >"$f.tmp" && mv "$f.tmp" "$f"
    }

    if [[ "$mode" == spec ]]; then
      if ! spec="$(vw_spec "$(readlink -f "''${2:-/run/current-system}")")"; then
        echo "cannot read the Vaultwarden configuration of that system" >&2
        exit 1
      fi
      printf '%s\n' "$spec"
      exit 0
    fi

    # Concurrent runs must be a harmless no-op, never a failure: the apply
    # timer can fire while a manual apply (or an activation-started unit) is
    # mid-switch, and a failing second instance makes switch-to-configuration
    # return non-zero, which aborts the in-flight update.
    exec 9>/run/lab-update.lock
    if ! ${pkgs.util-linux}/bin/flock -n 9; then
      if [[ "$mode" == approve ]]; then
        echo "another lab-update run is in progress: nothing approved, try again when it has finished" >&2
        exit 1
      fi
      echo "another lab-update run is in progress; nothing to do"
      exit 0
    fi

    if [[ ! -d "$repo/.git" ]]; then
      install -d -m 0755 "$(dirname "$repo")"
      "$git" clone --no-tags --single-branch --branch main ${repositoryUrl} "$repo"
    fi

    # This repository is public. Keep unattended reads independent of a
    # host-local deploy key and never grant the updater push credentials.
    "$git" -c safe.directory="$repo" -C "$repo" remote set-url origin ${repositoryUrl}

    before=$("$git" -c safe.directory="$repo" -C "$repo" rev-parse HEAD)
    # Fetch with an explicit refspec and no tags, and resolve only the fully
    # qualified remote-tracking ref: a bare `origin/main` is ambiguous, and git
    # prefers a TAG of that name (refs/tags/origin/main) over the branch, which
    # would let a pushed tag steer what gets deployed. `^{commit}` peels it.
    "$git" -c safe.directory="$repo" -C "$repo" fetch --no-tags --quiet origin \
      '+refs/heads/main:refs/remotes/origin/main'
    after=$("$git" -c safe.directory="$repo" -C "$repo" rev-parse --verify --quiet \
      'refs/remotes/origin/main^{commit}')
    if [[ "$mode" == approve && "$2" != "$after" ]]; then
      echo "Refusing: $2 is not the tip of origin/main ($after)" >&2
      exit 1
    fi

    # Only fast-forwards are deployed. A signed but older commit (downgrade) or
    # rewritten history (force-push) is exactly what a compromised GitHub
    # account could offer, e.g. a commit from before a password rotation.
    update_kind=fast-forward
    if [[ "$before" != "$after" ]] \
      && ! "$git" -c safe.directory="$repo" -C "$repo" merge-base --is-ancestor "$before" "$after"; then
      if "$git" -c safe.directory="$repo" -C "$repo" merge-base --is-ancestor "$after" "$before"; then
        update_kind=downgrade
      else
        update_kind=diverged
      fi
    fi

    if [[ "$mode" == "check" ]]; then
      if [[ "$before" == "$after" ]]; then
        echo "Checkout matches $after; activation status is checked by lab-update apply"
      elif [[ "$update_kind" == fast-forward ]]; then
        echo "Checkout update available: $before -> $after"
      else
        echo "Non-fast-forward ($update_kind) update $before -> $after: lab-update apply will refuse it" >&2
      fi
      exit 0
    fi

    if ! "$git" -c safe.directory="$repo" -C "$repo" diff --quiet \
      || ! "$git" -c safe.directory="$repo" -C "$repo" diff --cached --quiet; then
      echo "Refusing to update a dirty checkout: $repo" >&2
      exit 1
    fi

    if [[ "$update_kind" != fast-forward && "$allow_non_ff" != 1 ]]; then
      echo "Refusing $update_kind update $before -> $after: not a fast-forward of the deployed commit." >&2
      echo "If this rewrite is intended and reviewed, run: lab-update apply --allow-non-ff" >&2
      exit 1
    fi

    # A candidate whose test switch failed (and was rolled back) is not tried again every hour: each
    # try restarts the changed units and disconnects the players (cutover 2026-10-31: five tries).
    # A fix is a new commit; this very commit is retried only after the owner removes the marker.
    failed_marker=/var/lib/lab-update/failed-candidate
    if [[ -f "$failed_marker" && "$(<"$failed_marker")" == "$after" ]]; then
      echo "Refusing $after: its activation failed and was rolled back (marker $failed_marker)." >&2
      echo "Push a fix, or to retry this very commit: sudo rm $failed_marker" >&2
      exit 1
    fi

    # The apply timer runs unattended as root, so only commits signed by the
    # owner's GPG key may be built and activated — a compromised GitHub
    # account alone must not be able to push code that runs here.
    export PATH="${pkgs.gnupg}/bin:$PATH"
    export GNUPGHOME
    GNUPGHOME="$(${pkgs.coreutils}/bin/mktemp -d)"
    rollback_needed=0
    rollback_failed=0
    cleanup() {
      status=$?
      trap - EXIT
      trap "" INT TERM # a second Ctrl-C must not stop the way back halfway
      if [[ "$rollback_needed" == 1 ]]; then
        echo "Restoring previous boot profile and running configuration" >&2
        if ! ${pkgs.nix}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$previous_profile"; then
          rollback_failed=1
          echo "ERROR: could not restore the system profile" >&2
        fi
        if ! "$previous_profile/bin/switch-to-configuration" boot; then
          rollback_failed=1
          echo "ERROR: could not restore the boot configuration" >&2
        fi
        if ! "$current_system/bin/switch-to-configuration" test; then
          rollback_failed=1
          echo "ERROR: could not restore the running configuration" >&2
        fi
        # The lab may be half switched: push it at once (monitoring/notify.nix), not only through the alert.
        [[ "$rollback_failed" == 0 ]] \
          || ${pkgs.systemd}/bin/systemctl start --no-block "notify-failure@lab-update-rollback.service" || true
        # Neither line may end the cleanup early.
        install -d -m 0755 "$(dirname "$failed_marker")" || true
        echo "$after" >"$failed_marker" || true
        status=1
      fi
      ${pkgs.coreutils}/bin/rm -rf "$GNUPGHOME"
      exit "$status"
    }
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    ${pkgs.gnupg}/bin/gpg --batch --quiet --import ${./lab-update-signing-key.asc} ${./lab-update-phone-signing-key.asc}

    printf '%s\n' "${signingKeyFingerprint}:6:" "${phoneSigningKeyFingerprint}:6:" | ${pkgs.gnupg}/bin/gpg --batch --quiet --import-ownertrust

    if ! "$git" -c safe.directory="$repo" -C "$repo" verify-commit "$after"; then
      echo "Refusing commit $after: not signed by a trusted deployment key" >&2
      exit 1
    fi

    vaultwarden_changes="$($git -c safe.directory="$repo" -C "$repo" diff --name-only "$before" "$after" -- hosts/bandit-lab/services/vaultwarden/)"

    # An approval passes every check above, like an apply.
    if [[ "$mode" == approve ]]; then
      install -d -m 0755 "$(dirname "$approval")"
      (umask 077 && echo "$after" >"$approval")
      echo "Approved: $after may change Vaultwarden. Deploy it with lab-apply (laptop) or wait for the timer."
      exit 0
    fi

    # The checkout is a clean read-only mirror, so an explicitly allowed
    # history rewrite (--allow-non-ff) must not wedge the updater: reset the
    # mirror to the deployed commit once the candidate has been activated.
    non_ff=0
    if [[ "$update_kind" != fast-forward ]]; then
      echo "Warning: $update_kind update $before -> $after allowed by --allow-non-ff; will hard-reset the mirror checkout after a successful switch" >&2
      non_ff=1
    fi

    current_system="$(readlink -f /run/current-system)"
    previous_profile="$(readlink -f /nix/var/nix/profiles/system)"
    candidate="git+file://$repo?rev=$after"
    # The private bandit-cluster input is fetched by this nix client with git and ssh (root ssh config below).
    export PATH="${lib.makeBinPath [pkgs.git pkgs.openssh]}:$PATH"
    echo "Building candidate $after"
    candidate_system="$(${pkgs.nix}/bin/nix build \
      --max-jobs 2 \
      --cores 4 \
      --no-link \
      --print-out-paths \
      "$candidate#nixosConfigurations.bandit-lab.config.system.build.toplevel")"

    # Vaultwarden gate: a rollback restores configuration, never data. The owner approves the exact commit
    # when the built configuration around the vault differs or cannot be read, or when its source directory
    # changed and the candidate is not the very system that already runs.
    if [[ -z "$candidate_system" ]]; then
      echo "Refusing $after: the build printed no system path." >&2
      exit 1
    fi
    vw_changed=0
    if ! old_spec="$(vw_spec "$current_system")"; then
      old_spec=UNREADABLE
      vw_changed=1
      echo "The Vaultwarden configuration of the running system cannot be read (line above): counts as changed." >&2
    fi
    if ! new_spec="$(vw_spec "$candidate_system")"; then
      new_spec=UNREADABLE
      vw_changed=1
      echo "The Vaultwarden configuration of the candidate system cannot be read (line above): counts as changed." >&2
    fi
    if [[ "$old_spec" != "$new_spec" ]]; then
      vw_changed=1
      ${pkgs.diffutils}/bin/diff <(printf '%s\n' "$old_spec") <(printf '%s\n' "$new_spec") >&2 || true
      echo "$after changes Vaultwarden: the built configuration differs (lines above)." >&2
    fi
    if [[ -n "$vaultwarden_changes" && "$candidate_system" != "$current_system" ]]; then
      vw_changed=1
      printf '%s\n' "$vaultwarden_changes" >&2
      echo "$after changes Vaultwarden: files in its source directory changed (lines above)." >&2
    fi
    if [[ "$vw_changed" == 1 ]]; then
      if [[ ! -f "$approval" || "$(<"$approval")" != "$after" ]]; then
        echo "Refusing $after: a Vaultwarden change needs the owner's approval." >&2
        echo "To approve exactly this commit: sudo lab-update approve $after" >&2
        exit 1
      fi
      echo "Vaultwarden change approved for $after"
    fi

    # A new kernel or new kernel modules (NVIDIA userspace must match the loaded module) cannot be
    # test-switched: its units fail, the run rolls back and marks the commit (2026-12-12). Select it
    # for the next boot instead; the owner reboots (no automatic reboot, players may be online).
    booted_system="$(readlink -f /run/booted-system)"
    if [[ "$(readlink -f "$booted_system/kernel")" != "$(readlink -f "$candidate_system/kernel")" \
      || "$(readlink -f "$booted_system/kernel-modules")" != "$(readlink -f "$candidate_system/kernel-modules")" ]]; then
      if [[ "$vw_changed" == 1 ]]; then
        echo "Refusing $after: it changes Vaultwarden and needs a reboot (new kernel or kernel modules)." >&2
        echo "Ship the two changes one after the other, or reboot first if one is pending." >&2
        exit 1
      fi
      # Already selected by an earlier run: do nothing until the reboot, so the hourly timer does not loop.
      if [[ "$candidate_system" != "$previous_profile" ]]; then
        if ! vw_snapshot; then
          echo "Refusing $after: the Vaultwarden snapshot failed; nothing was selected for boot." >&2
          exit 1
        fi
        rollback_needed=1
        ${pkgs.nix}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$candidate_system"
        "$candidate_system/bin/switch-to-configuration" boot
        rollback_needed=0
      fi
      echo "reboot needed to activate $after: new kernel or kernel modules, selected for the next boot (not activated now)"
      exit 0
    fi

    if [[ "$candidate_system" == "$current_system" && "$candidate_system" == "$previous_profile" ]]; then
      echo "Candidate is already running and selected for boot"
      "$candidate_system/sw/bin/bandit-lab-health"
    else
      if ! vw_snapshot; then
        echo "Refusing $after: the Vaultwarden snapshot before the switch failed; nothing was switched." >&2
        exit 1
      fi
      # From the first test onward, every exit (including signals and a
      # failed profile update) must restore both pre-update states.
      rollback_needed=1
      echo "Testing candidate configuration"
      "$candidate_system/bin/switch-to-configuration" test
      "$candidate_system/sw/bin/bandit-lab-health"

      echo "Activating candidate configuration"
      ${pkgs.nix}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$candidate_system"
      "$candidate_system/bin/switch-to-configuration" switch
      "$candidate_system/sw/bin/bandit-lab-health"
    fi

    if [[ "$non_ff" == "1" ]]; then
      if ! "$git" -c safe.directory="$repo" -C "$repo" reset --hard "$after"; then
        exit 1
      fi
    elif ! "$git" -c safe.directory="$repo" -C "$repo" merge --ff-only "$after"; then
      exit 1
    fi
    rollback_needed=0
    rm -f "$failed_marker" || true
    rm -f "$approval" || true
    mark_ok || true
    echo "bandit-lab activated and recorded at $after"
  '';

  # Forced command for the laptop's lab-apply key (nixos/lab-apply.nix: laptop sudo with the finger
  # unlocks a root-only key). It runs the deploy as its systemd unit, so a dropped connection cannot
  # abort it and roll it back (2026-10-12), and shows the unit's log meanwhile. A run already going
  # (the hourly timer) is joined, not doubled.
  labApplyRemote = pkgs.writeShellScript "lab-apply-remote" ''
    ${pkgs.systemd}/bin/journalctl -fu lab-update-apply.service -n0 -o cat &
    follow=$!
    status=0
    ${pkgs.systemd}/bin/systemctl start lab-update-apply.service || status=$?
    sleep 1
    kill "$follow" 2>/dev/null || true
    exit "$status"
  '';
in {
  environment.systemPackages = [labUpdate];

  # The text of Vaultwarden's environment template (sops placeholders, no secret) as part of the system,
  # so two built systems can be compared.
  environment.etc."lab-update/vaultwarden-env".text = config.sops.templates."vaultwarden.env".content;

  # The private flake input bandit-cluster (git+ssh): a read-only GitHub deploy key, for root only,
  # used by the self-build above. The owner adds the key to secrets/lab.yaml.
  sops.secrets.bandit-cluster-deploy-key = {};
  programs.ssh.knownHosts."github.com" = {
    hostNames = ["github.com"];
    # GitHub's published ed25519 host key (api.github.com/meta).
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  };
  programs.ssh.extraConfig = ''
    Match host github.com localuser root
      IdentityFile ${config.sops.secrets.bandit-cluster-deploy-key.path}
      IdentitiesOnly yes
    # Ends the block, so config merged after it applies to everyone again.
    Match all
  '';

  # Root takes this one key, from the laptop's tailnet address only, for this one command, with no
  # terminal or forwarding; ci/local-privilege.nix holds every root key to that.
  users.users.root.openssh.authorizedKeys.keys = [
    ''from="${repoConfig.lab.workstationTailscaleIp}",command="${labApplyRemote}",restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPuSCP6BRdqISR16YQCK0b3b4sYxlGC2AiJRtPB8cO8B lab-apply@bandit''
  ];

  systemd = {
    services = {
      lab-update-check = {
        description = "Check bandit-lab for available configuration updates";
        wants = ["network-online.target"];
        after = ["network-online.target" "sops-nix.service"];
        # Activation must never (re)start these units: a mid-switch start
        # races the in-flight update for the configuration lock and makes
        # switch-to-configuration fail. Only timers or manual runs start them.
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${labUpdate}/bin/lab-update check";
          # A hung fetch or build must not block every later run; SIGTERM runs the rollback trap.
          TimeoutStartSec = "3h";
          User = "root";
          Environment = ["HOME=/root"];
        };
      };

      # Unattended apply: the lab-update script builds the candidate,
      # activates it with switch-to-configuration test, gates on
      # bandit-lab-health, and rolls back on any failure, so running it from
      # a timer is safe. On NixOS `systemctl disable` fails (read-only
      # /etc/systemd/system); pause with
      # `systemctl mask --runtime --now lab-update-apply.timer` until reboot,
      # or persistently via the timer's `enable` option below.
      lab-update-apply = {
        description = "Apply available bandit-lab configuration updates";
        wants = ["network-online.target"];
        after = ["network-online.target" "sops-nix.service"];
        # See lab-update-check: never start on unit-file change.
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${labUpdate}/bin/lab-update apply";
          # A hung fetch or build must not block every later run; SIGTERM runs the rollback trap.
          TimeoutStartSec = "3h";
          # The rollback trap runs after SIGTERM; the default 90 s would SIGKILL it mid-switch.
          TimeoutStopSec = "20min";
          User = "root";
          Environment = ["HOME=/root"];
        };
      };
    };

    timers = {
      lab-update-apply = {
        # Resumed 2026-10-08 at the owner's request: signed fast-forward
        # commits on main are applied hourly (test, health check, switch).
        # enable = false removes the unit again, and activation also stops an
        # already-running timer.
        enable = true;
        description = "Automatically apply bandit-lab configuration updates";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnActiveSec = "10min";
          OnUnitActiveSec = "1h";
          RandomizedDelaySec = "10min";
          Persistent = true;
        };
      };
    };
  };
}
