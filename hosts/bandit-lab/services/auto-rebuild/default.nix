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

    mode="''${1:-check}"
    allow_non_ff=0
    repo="${repoDir}"
    git="${pkgs.git}/bin/git"

    usage() {
      echo "Usage: lab-update [check|apply [--allow-non-ff]]" >&2
      exit 2
    }
    [[ $# -le 2 ]] || usage
    case "$mode" in
      check|apply) ;;
      *) usage ;;
    esac
    case "''${2:-}" in
      "") ;;
      --allow-non-ff)
        # Manual override for a reviewed history rewrite. Never used by the
        # systemd units, and a flake check keeps it out of every ExecStart.
        [[ "$mode" == apply ]] || usage
        # systemd sets INVOCATION_ID for every unit (timers, systemd-run,
        # wrapper scripts the flake lint cannot see into). sudo resets the
        # environment, so a human running `sudo lab-update apply --allow-non-ff`
        # is unaffected.
        if [[ -n "''${INVOCATION_ID:-}" ]]; then
          echo "--allow-non-ff is manual-only and refused inside a systemd unit" >&2
          exit 2
        fi
        allow_non_ff=1
        ;;
      *) usage ;;
    esac

    # Concurrent runs must be a harmless no-op, never a failure: the apply
    # timer can fire while a manual apply (or an activation-started unit) is
    # mid-switch, and a failing second instance makes switch-to-configuration
    # return non-zero, which aborts the in-flight update.
    exec 9>/run/lab-update.lock
    if ! ${pkgs.util-linux}/bin/flock -n 9; then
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
    cleanup() {
      status=$?
      trap - EXIT
      if [[ "$rollback_needed" == 1 ]]; then
        echo "Restoring previous boot profile and running configuration" >&2
        if ! ${pkgs.nix}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$previous_profile"; then
          echo "ERROR: could not restore the system profile" >&2
        fi
        if ! "$previous_profile/bin/switch-to-configuration" boot; then
          echo "ERROR: could not restore the boot configuration" >&2
        fi
        if ! "$current_system/bin/switch-to-configuration" test; then
          echo "ERROR: could not restore the running configuration" >&2
        fi
        install -d -m 0755 "$(dirname "$failed_marker")"
        echo "$after" >"$failed_marker"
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
    if [[ -n "$vaultwarden_changes" ]]; then
      echo "Refusing automatic activation of $after: hosts/bandit-lab/services/vaultwarden/ changed." >&2
      echo "Automatic rollback does not restore persistent Vaultwarden data; supervised maintenance with a consistent, verified backup is required." >&2
      exit 1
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

    # A new kernel or new kernel modules (NVIDIA userspace must match the loaded module) cannot be
    # test-switched: its units fail, the run rolls back and marks the commit (2026-12-12). Select it
    # for the next boot instead; the owner reboots (no automatic reboot, players may be online).
    booted_system="$(readlink -f /run/booted-system)"
    if [[ "$(readlink -f "$booted_system/kernel")" != "$(readlink -f "$candidate_system/kernel")" \
      || "$(readlink -f "$booted_system/kernel-modules")" != "$(readlink -f "$candidate_system/kernel-modules")" ]]; then
      # Already selected by an earlier run: do nothing until the reboot, so the hourly timer does not loop.
      if [[ "$candidate_system" != "$previous_profile" ]]; then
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
    rm -f "$failed_marker"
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
