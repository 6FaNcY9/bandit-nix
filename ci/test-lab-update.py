"""Exercise the generated updater with real Git and isolated activation endpoints."""

import fcntl
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

GIT_ENV = {
    **os.environ,
    "GIT_AUTHOR_NAME": "Test",
    "GIT_AUTHOR_EMAIL": "test@example.invalid",
    "GIT_COMMITTER_NAME": "Test",
    "GIT_COMMITTER_EMAIL": "test@example.invalid",
    "GIT_CONFIG_GLOBAL": "/dev/null",
    "GIT_CONFIG_NOSYSTEM": "1",
}


def git(*args, repo=None):
    cmd = ["git"] + (["-C", str(repo)] if repo else []) + list(args)
    return subprocess.run(
        cmd, env=GIT_ENV, check=True, capture_output=True, text=True
    ).stdout.strip()


def executable(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!{shutil.which('bash')}\nset -eu\n" + body)
    path.chmod(0o755)


def scenario(source, failure="", already_active=False, history="fresh",
             args=("apply",), expect="ok", env=None, failed_before=False,
             new_kernel=False, boot_selected=False, locked=False):
    """history: how the deployed checkout relates to the remote tip.
    fresh      no checkout yet (the updater clones)
    ff         remote is one commit ahead of the checkout
    downgrade  remote was force-moved back to an older commit
    diverged   remote history was rewritten (force-push)
    tagshadow  a tag named origin/main points at an off-main commit
    expect: ok | refused | usage | check-warns | manual-only | blocked | reboot | locked
            | rollback-failed
    failed_before: the remote tip is marked as a rolled-back candidate
    new_kernel: the candidate has other kernel modules than the booted system
    boot_selected: the candidate is already the boot profile (not running)
    locked: another run holds the updater's lock
    """
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        remote = root / "remote"
        git("init", "-q", "-b", "main", str(remote))
        git("commit", "-q", "--allow-empty", "-m", "fixture", repo=remote)
        checkout = root / "checkout"
        if history == "ff":
            git("clone", "-q", str(remote), str(checkout))
            git("commit", "-q", "--allow-empty", "-m", "next", repo=remote)
        elif history in ("downgrade", "diverged"):
            git("commit", "-q", "--allow-empty", "-m", "next", repo=remote)
            git("clone", "-q", str(remote), str(checkout))
            git("reset", "-q", "--hard", "HEAD~1", repo=remote)
            if history == "diverged":
                git("commit", "-q", "--allow-empty", "-m", "rewritten", repo=remote)
        elif history == "tagshadow":
            # A signed commit on a side branch, tagged with the ambiguous name
            # `origin/main`, present in the mirror because it was cloned after
            # the tag was pushed. `main` then advances normally.
            git("checkout", "-q", "-b", "wip", repo=remote)
            git("commit", "-q", "--allow-empty", "-m", "wip", repo=remote)
            git("tag", "origin/main", repo=remote)
            git("checkout", "-q", "main", repo=remote)
            git("clone", "-q", str(remote), str(checkout))
            git("commit", "-q", "--allow-empty", "-m", "next", repo=remote)
        deployed = git("rev-parse", "HEAD", repo=checkout) if checkout.exists() else None
        marker = root / "state/failed-candidate"
        if failed_before:
            marker.parent.mkdir()
            marker.write_text(git("rev-parse", "main", repo=remote) + "\n")
        old, candidate = root / "old", root / "candidate"
        current, profile = root / "current", root / "profile"
        for system in (old, candidate):
            executable(system / "bin/switch-to-configuration", f'''
echo "{system.name}:$1" >> "$FIXTURE/actions"
if [[ "$FAILURE" == rollback && "{system.name}:$1" == old:test ]]; then exit 1; fi
[[ "$1" == boot ]] || ln -sfn {shlex.quote(str(system))} "$FIXTURE/current"
if [[ "$FAILURE" == switch && "{system.name}:$1" == candidate:switch ]]; then exit 1; fi
''')
            executable(system / "sw/bin/bandit-lab-health", '''
[[ "$FAILURE" != health && "$FAILURE" != rollback ]]
''')
            (system / "kernel").symlink_to(root / "kernel")
            modules = "modules-new" if new_kernel and system == candidate else "modules"
            (system / "kernel-modules").symlink_to(root / modules)
        current.symlink_to(candidate if already_active else old)
        profile.symlink_to(candidate if already_active or boot_selected else old)
        booted = root / "booted"
        booted.symlink_to(candidate if already_active else old)
        commands = root / "commands"
        executable(commands / "git", f'''
for arg in "$@"; do
  if [[ "$arg" == verify-commit ]]; then echo "verify:${{@: -1}}" >> "$FIXTURE/actions"; [[ "$FAILURE" != signature ]]; exit; fi
done
exec {shlex.quote(shutil.which('git'))} "$@"
''')
        executable(commands / "gpg", "cat >/dev/null || true\n")
        executable(commands / "nix", '''
echo build >> "$FIXTURE/actions"
echo "$FIXTURE/candidate"
''')
        executable(commands / "nix-env", '''
if [[ "$FAILURE" == profile && "$4" == "$FIXTURE/candidate" ]]; then exit 1; fi
ln -sfn "$4" "$2"
''')
        script = source
        for original, replacement in {
            "/etc/nixos/bandit-nix": str(checkout),
            "https://github.com/6FaNcY9/bandit-nix.git": str(remote),
            "/run/lab-update.lock": str(root / "lock"),
            "/run/current-system": str(current),
            "/run/booted-system": str(booted),
            "/nix/var/nix/profiles/system": str(profile),
            "/var/lib/lab-update": str(root / "state"),
        }.items():
            # Fail loudly when the updater script stops containing a path we
            # redirect, instead of silently testing against real system paths.
            assert original in script, f"updater no longer references {original}"
            script = script.replace(original, replacement)
        for command in ("git", "gpg", "nix-env", "nix"):
            script, count = re.subn(r"/nix/store/[^/\s]+/bin/" + command + r"(?=[\s\"])",
                                    str(commands / command), script)
            assert count >= 1, f"updater no longer invokes {command} via a store path"
        updater = root / "updater"
        updater.write_text(script)
        with open(root / "lock", "w") as lock:
            if locked:
                fcntl.flock(lock, fcntl.LOCK_EX)
            result = subprocess.run(
                ["bash", str(updater), *args], text=True, capture_output=True,
                stdin=subprocess.DEVNULL,
                env={**{k: v for k, v in os.environ.items() if k != "INVOCATION_ID"},
                     "FIXTURE": str(root), "FAILURE": failure,
                     "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                     **(env or {})},
            )
        actions = (root / "actions").read_text() if (root / "actions").exists() else ""
        output = result.stdout + result.stderr
        detail = output + actions
        label = " ".join(args)
        if expect == "usage":
            assert result.returncode == 2 and "Usage:" in output, detail
            assert actions == "", detail
        elif expect == "manual-only":
            assert result.returncode == 2 and "manual-only" in output, detail
            assert actions == "", detail
        elif expect == "check-warns":
            assert result.returncode == 0, detail
            assert "Non-fast-forward (" in output and "will refuse" in output, detail
            assert actions == "", detail
        elif expect == "locked":
            assert result.returncode == 0, detail
            assert "another lab-update run is in progress" in output, detail
            assert actions == "" and not marker.exists(), detail
        elif expect == "rollback-failed":
            # The run reports that the old configuration did not come back, and still
            # marks the candidate so the timer does not try it again.
            assert result.returncode != 0, detail
            assert "ERROR: could not restore the running configuration" in output, detail
            assert "old:test" in actions, detail
            assert marker.read_text().strip() == git("rev-parse", "main", repo=remote), detail
        elif expect == "blocked":
            assert result.returncode != 0 and "rolled back (marker" in output, detail
            assert "build" not in actions and "switch" not in actions, detail
            assert marker.exists(), detail
        elif expect == "reboot":
            # Selected for the next boot only: no test switch, the running system and
            # the mirror stay, and no marker (the hourly timer must not block it).
            assert result.returncode == 0 and "reboot needed to activate" in output, detail
            assert "candidate:test" not in actions and "candidate:switch" not in actions, detail
            assert ("candidate:boot" in actions) != boot_selected, detail
            assert current.resolve() == old and profile.resolve() == candidate, detail
            if deployed:
                assert git("rev-parse", "HEAD", repo=checkout) == deployed, detail
            assert not marker.exists(), detail
        elif expect == "refused":
            assert result.returncode != 0 and f"Refusing {history} update" in output, detail
            # Refused before any signature check, build or activation, and the
            # mirror is untouched.
            assert "verify:" not in actions and "build" not in actions, detail
            assert "switch" not in actions, detail
            assert current.resolve() == old and profile.resolve() == old, detail
            assert git("rev-parse", "HEAD", repo=checkout) == deployed, detail
        elif failure:
            assert result.returncode != 0, detail
            assert current.resolve() == old and profile.resolve() == old, detail
            # A failed or rolled-back run must leave the mirror at the deployed commit.
            if deployed:
                assert git("rev-parse", "HEAD", repo=checkout) == deployed, detail
            if failure == "signature":
                assert "build" not in actions, detail
            # Only a rolled-back candidate is marked; a bad signature never reached the switch.
            rolled_back = failure in ("health", "profile", "switch")
            assert marker.exists() == rolled_back, detail
            if rolled_back:
                assert marker.read_text().strip() == git("rev-parse", "main", repo=remote), detail
        else:
            assert result.returncode == 0, detail
            assert "build" in actions, "Equal Git HEAD skipped deployment verification:\n" + detail
            assert current.resolve() == candidate and profile.resolve() == candidate, detail
            # The mirror always ends at the remote main tip (fast-forward or
            # reset), and exactly that commit was signature-checked.
            tip = git("rev-parse", "main", repo=remote)
            assert git("rev-parse", "HEAD", repo=checkout) == tip, detail
            assert f"verify:{tip}" in actions, detail
            if already_active:
                assert "candidate:test" not in actions, detail
            assert not marker.exists(), detail
        name = failure or ("already active" if already_active else history)
        outcome = "rolled back" if failure and expect == "ok" else expect
        print(f"PASS: {name} [{label}] -> {outcome}")


source = Path(sys.argv[1]).read_text()
scenario(source)
scenario(source, already_active=True)
for failure in ("signature", "health", "profile", "switch"):
    scenario(source, failure)

# Fast-forward only: a normal update moves the mirror forward ...
scenario(source, history="ff")
# ... but a signed older commit and a force-pushed rewrite are refused ...
scenario(source, history="downgrade", expect="refused")
scenario(source, history="diverged", expect="refused")
# ... the manual override still works for a reviewed rewrite ...
scenario(source, history="downgrade", args=("apply", "--allow-non-ff"))
scenario(source, history="diverged", args=("apply", "--allow-non-ff"))
# ... and `check` reports it without acting. Bad arguments are rejected.
scenario(source, history="downgrade", args=("check",), expect="check-warns")
scenario(source, args=("check", "--allow-non-ff"), expect="usage")
scenario(source, args=("apply", "--nope"), expect="usage")
# The override is refused inside a systemd unit (INVOCATION_ID), even through
# a wrapper script that the flake lint cannot read.
scenario(source, history="diverged", args=("apply", "--allow-non-ff"),
         env={"INVOCATION_ID": "x"}, expect="manual-only")
# A failed run leaves the mirror at the deployed commit (not only on fresh clones).
scenario(source, failure="health", history="ff")
scenario(source, failure="switch", history="ff")
# A tag named origin/main must not steer the deployment away from main.
scenario(source, history="tagshadow")
# A rolled-back candidate is not tried again (the timer would restart the units hourly);
# a new commit clears the block, and a successful run removes the marker.
scenario(source, history="ff", failed_before=True, expect="blocked")
# New kernel modules (NVIDIA, 2026-12-12) are selected for the next boot instead of a test switch
# that would fail and roll back; a later run with the boot already selected does nothing.
scenario(source, history="ff", new_kernel=True, expect="reboot")
scenario(source, history="ff", new_kernel=True, boot_selected=True, expect="reboot")
# A second run while one is going is a harmless no-op.
scenario(source, history="ff", locked=True, expect="locked")
# A rollback that fails itself is reported, and the candidate is still marked.
scenario(source, failure="rollback", history="ff", expect="rollback-failed")
