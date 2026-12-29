"""Exercise the generated updater with real Git and isolated activation endpoints."""

import fcntl
import os
from pathlib import Path
import re
import shlex
import shutil
import sqlite3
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


# Changes to the files around the vault. For those in UNREADABLE the running and the candidate system
# get the same broken part, which must never count as "equal"; the others change only the candidate.
UNREADABLE = ("absent", "nosection", "emptyenv", "blankenv", "noenv", "notmpfiles", "deadlink",
              "emptystore", "nounits", "noscript")


def vault_files(root, system, change=""):
    """The files of a built system that the Vaultwarden gate reads."""
    etc = system / "etc"
    quadlet, units = etc / "containers/systemd", etc / "systemd/system"
    for path in (quadlet, units / "vaultwarden.service.d", etc / "systemd/user",
                 etc / "lab-update", etc / "tmpfiles.d"):
        path.mkdir(parents=True, exist_ok=True)
    data = root / "vault/data"

    def store(name, content, letter):
        path = root / "store" / f"{letter * 32}-{name}"
        path.mkdir(parents=True, exist_ok=True)
        if content is not None:
            (path / "user.scss").write_text(content)
        return path

    templates = store("tpl", "x\n", "a")
    if change == "store":  # rebuilt: another hash, the same content
        templates = store("tpl", "x\n", "b")
    elif change == "content":
        templates = store("tpl", "y\n", "c")
    elif change == "emptystore":
        templates = store("tpl", None, "d")
    elif change == "deadlink":
        templates = store("tpl", "x\n", "e")
        if not (templates / "dead").is_symlink():
            (templates / "dead").symlink_to(root / "gone")
    image = "img@sha256:bb" if change == "image" else "img@sha256:aa"
    service = "Restart=always\n"
    if change == "service":
        service += f"ExecStartPre=/bin/rm -rf {data}\n"
    container = f"[Container]\nImage={image}\nVolume={data}:/data\nVolume={templates}:/templates:ro\n\n"
    if change == "nosection":
        container = ""
    if change != "absent":
        (quadlet / "vaultwarden.container").write_text(f"{container}[Service]\n{service}")
    if change == "dropin":
        (quadlet / "vaultwarden.container.d").mkdir()
        (quadlet / "vaultwarden.container.d/x.conf").write_text("[Container]\nImage=other\n")
    elif change == "alldropin":
        (quadlet / "container.d").mkdir()
        (quadlet / "container.d/x.conf").write_text("[Container]\nImage=other\n")
    # What NixOS generates next to it; an ordinary package update changes hashes and versions.
    letter, version = ("h", "9.13") if change == "packages" else ("g", "9.12")
    if change != "nounits":
        (units / "vaultwarden.service").symlink_to(root / "generator/vaultwarden.service")
        (units / "vaultwarden.service.d/overrides.conf").write_text(
            f"[Unit]\nX-QuadletNixConfigHash={letter}\n[Service]\n"
            f'Environment="PATH={root}/store/{letter * 32}-coreutils-{version}/bin"\n'
            + ("User=root\n" if change == "unitdropin" else ""))
        # A unit that names the vault, with a script that does not.
        name = {"packages": "i", "scriptcontent": "j", "noscript": "k", "nested": "r"}.get(change, "l") * 32 + "-unit-script-backup-start"
        (units / "backup.service").write_text(
            f"[Unit]\nAfter=vaultwarden.service\n[Service]\nExecStart={root}/store/{name}/bin/backup-start\n")
        # The script only calls other files, as restic's backupPrepareCommand does. A package update turns the order of
        # their hashes around.
        nested = root / "store" / ({"packages": "n", "nested": "o"}.get(change, "p") * 32 + "-prepare")
        executable(nested, "copy the vault" + (" without its database\n" if change == "nested" else "\n"))
        paths = root / "store" / ("f" * 32 + "-paths" if change == "packages" else "s" * 32 + "-paths")
        executable(paths, "/srv\n")
        if change != "noscript":
            executable(root / "store" / name / "bin/backup-start",
                       f"{nested}\n{paths}\n{root}/store/{letter * 32}-restic-{version}/bin/restic backup"
                       + (" --option\n" if change == "scriptcontent" else "\n"))
    if change in ("script", "nestedscript"):  # only the script names the vault, or only a file it calls
        name = "m" * 32 + "-unit-script-cleanup-start"
        (units / "cleanup.service").write_text(f"[Service]\nExecStart={root}/store/{name}/bin/cleanup-start\n")
        called = root / "store" / ("q" * 32 + "-clean")
        executable(called, f"rm -rf {data}\n")
        executable(root / "store" / name / "bin/cleanup-start",
                   f"rm -rf {data}\n" if change == "script" else f"{called}\n")
    (units / "other.service").write_text(f"[Service]\nExecStart=/bin/other {letter}\n")
    if change == "unit":
        (units / "cleanup.service").write_text(f"[Service]\nExecStart=/bin/rm -rf {data}\n")
    elif change == "userunit":
        (etc / "systemd/user/cleanup.service").write_text(f"[Service]\nExecStart=/bin/rm -rf {data}\n")
    if change != "noenv":
        (etc / "lab-update/vaultwarden-env").write_text(
            {"env": "A=2\n", "emptyenv": "", "blankenv": "\n \n\n"}.get(change, "A=1\n"))
    rules = f"# {data} in a comment\nd /elsewhere 0755 root root -\n"
    if change != "notmpfiles":
        rules += f"d {data.parent} 0750 vino users -\nd {data} 0750 vino users -\n"
    rules += {
        "otherrule": "R /elsewhere/* - - - -\n",
        "glob": f"R {root}/vau* - - - -\n",
        "globbelow": f"R {data}/*.sqlite3 - - - -\n",
        "brace": f"R! {root}/{{vault,other}} - - - -\n",
        "quoted": f'z "{root}/v?ult/data" 0777 root root -\n',
        "parent": f"e {root} - - - 1d\n",
    }.get(change, "")
    (etc / "tmpfiles.d/00-nixos.conf").write_text(rules)


def vault_data(root, state="ok"):
    """The live vault, with a real database."""
    data = root / "vault/data"
    (data / "attachments").mkdir(parents=True)
    (data / "attachments/file").write_text("attachment\n")
    (data / "icon_cache").mkdir()
    if state == "nodb":
        return
    if state == "emptydb":
        (data / "db.sqlite3").touch()
        return
    database = sqlite3.connect(data / "db.sqlite3")
    database.execute("CREATE TABLE users (name TEXT)")
    if state != "nousers":
        database.execute("INSERT INTO users VALUES ('test')")
    if state == "corrupt":
        database.execute("CREATE TABLE filler (text TEXT)")
        database.executemany("INSERT INTO filler VALUES (?)", [("x" * 500,)] * 100)
    database.commit()
    database.close()
    if state == "corrupt":  # the last page belongs to the filler; the users stay readable
        with open(data / "db.sqlite3", "r+b") as file:
            file.seek(-4096, os.SEEK_END)
            file.write(b"\xff" * 4096)


def scenario(source, failure="", already_active=False, history="fresh",
             args=("apply",), expect="ok", env=None, failed_before=False,
             new_kernel=False, boot_selected=False, locked=False,
             vault="", data="ok", approved=None, folder=False, seeded=False, message="",
             candidate_only=False, textfile=True):
    """history: how the deployed checkout relates to the remote tip.
    fresh      no checkout yet (the updater clones)
    ff         remote is one commit ahead of the checkout
    downgrade  remote was force-moved back to an older commit
    diverged   remote history was rewritten (force-push)
    tagshadow  a tag named origin/main points at an off-main commit
    expect: ok | refused | usage | check-warns | manual-only | blocked | reboot | locked
            | rollback-failed | gate (stopped with `message` before anything was switched)
            | approved | spec
    vault: a change to the files around the vault, see vault_files
    candidate_only: the running system stays readable with a vault of UNREADABLE
    data: the state of the live vault, see vault_data
    approved: the commit in the approval file, `tip` or `other`
    folder: the new commit changes a file in the Vaultwarden module
    seeded: older snapshots, unfinished ones and a folder of the owner exist
    textfile: the directory for the node-exporter value exists
    args: TIP is replaced by the remote tip, OLD by the running system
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
            if folder:
                module = remote / "hosts/bandit-lab/services/vaultwarden/default.nix"
                module.parent.mkdir(parents=True)
                module.write_text("# comment\n")
                git("add", ".", repo=remote)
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
        tip = git("rev-parse", "main", repo=remote)
        args = tuple({"TIP": tip, "OLD": str(old)}.get(arg, arg) for arg in args)
        approval, snapshots = root / "state/approved", root / "snapshots"
        if approved:
            approval.parent.mkdir(exist_ok=True)
            approval.write_text((tip if approved == "tip" else "0" * 40) + "\n")
        kept = ["20260101T000001Z-x", "20260101T000002Z-x", "20260101T000003Z-x"]
        future = ["29990101T000001Z-z", "29990101T000002Z-z"]  # copies made while the clock was wrong
        if seeded:
            for name in (*kept, *future, "20260101T000004Z-y.partial", "20260101T000005Z-y.partial", "mine"):
                (snapshots / "lauf" / name).mkdir(parents=True)
        vault_data(root, data)
        vault_files(root, old, vault if vault in UNREADABLE and not candidate_only else "")
        vault_files(root, candidate, vault)
        for system in (old, candidate):
            executable(system / "bin/switch-to-configuration", f'''
echo "{system.name}:$1" >> "$FIXTURE/actions"
if [[ "$FAILURE" == rollback && "{system.name}:$1" == old:test ]]; then exit 1; fi
if [[ "$FAILURE" == interrupt && "{system.name}:$1" == old:boot ]]; then kill -INT $PPID; kill -TERM $PPID; fi
[[ "$1" == boot ]] || ln -sfn {shlex.quote(str(system))} "$FIXTURE/current"
if [[ "$FAILURE" == switch && "{system.name}:$1" == candidate:switch ]]; then exit 1; fi
''')
            executable(system / "sw/bin/bandit-lab-health", '''
[[ "$FAILURE" != health && "$FAILURE" != rollback && "$FAILURE" != interrupt ]]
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
  if [[ "$FAILURE" == diff && "$arg" == --name-only ]]; then exit 128; fi
done
exec {shlex.quote(shutil.which('git'))} "$@"
''')
        executable(commands / "gpg", "cat >/dev/null || true\n")
        executable(commands / "nix", '''
echo build >> "$FIXTURE/actions"
[[ "$FAILURE" == nooutput ]] || echo "$FIXTURE/candidate"
''')
        real_rsync = re.search(r"/nix/store/[^/\s]+/bin/rsync(?=\s)", source)
        assert real_rsync, "updater no longer invokes rsync via a store path"
        executable(commands / "rsync", f'{real_rsync.group()} "$@"\nexit "${{RSYNC_STATUS:-0}}"\n')
        # First in PATH: a marker or approval that cannot be removed (MARKER=stuck).
        executable(root / "path/rm", f'''
if [[ "${{MARKER:-}}" == stuck && "${{@: -1}}" == "$FIXTURE"/state/* ]]; then echo stuck >> "$FIXTURE/actions"; exit 1; fi
exec {shlex.quote(shutil.which('rm'))} "$@"
''')
        if (env or {}).get("MARKER") == "blocked":  # the state directory cannot be created
            (root / "state").write_text("")
        # The real sqlite3 of the updater. The backup is noted, and that no attachment was copied before it.
        real_sqlite = re.search(r"/nix/store/[^/\s]+/bin/sqlite3(?=\s)", source)
        assert real_sqlite, "updater no longer invokes sqlite3 via a store path"
        executable(commands / "sqlite3", f'''
echo call >> "$FIXTURE/sqlite-calls"
last="${{@: -1}}"
if [[ "$last" == .backup* ]]; then
  [[ "$FAILURE" != snapshot ]] || exit 1
  target="${{last#*\\'}}"
  [[ ! -e "$(dirname "$target")/attachments" ]] || exit 1
  echo snapshot >> "$FIXTURE/actions"
fi
exec {real_sqlite.group()} "$@"
''')
        executable(commands / "nix-env", '''
if [[ "$FAILURE" == profile && "$4" == "$FIXTURE/candidate" ]]; then exit 1; fi
ln -sfn "$4" "$2"
''')
        # The push goes out before the marker is written.
        executable(commands / "systemctl", '''
[[ ! -e "$FIXTURE/state/failed-candidate" ]] || exit 1
echo "systemctl $*" >> "$FIXTURE/actions"
''')
        metric = root / "textfile/lab_update.prom"
        if textfile:
            metric.parent.mkdir()
        script = source
        for original, replacement in {
            "/etc/nixos/bandit-nix": str(checkout),
            "https://github.com/6FaNcY9/bandit-nix.git": str(remote),
            "/run/lab-update.lock": str(root / "lock"),
            "/run/current-system": str(current),
            "/run/booted-system": str(booted),
            "/nix/var/nix/profiles/system": str(profile),
            "/var/lib/lab-update": str(root / "state"),
            "store_dir=/nix/store": f"store_dir={root}/store",
            "/srv/containers/vaultwarden/data": str(root / "vault/data"),
            "/var/backup/vaultwarden-vor-update": str(snapshots),
            "/var/lib/node-exporter-textfile": str(metric.parent),
            # An empty system path would read the running /etc: here a readable one, equal to the old system.
            '"$s/etc': f'"${{s:-{old}}}/etc',
            '"$1"/etc/tmpfiles.d': f'"${{1:-{old}}}"/etc/tmpfiles.d',
        }.items():
            # Fail loudly when the updater script stops containing a path we
            # redirect, instead of silently testing against real system paths.
            assert original in script, f"updater no longer references {original}"
            script = script.replace(original, replacement)
        for command in ("git", "gpg", "nix-env", "nix", "sqlite3", "rsync", "systemctl"):
            script, count = re.subn(r"/nix/store/[^/\s]+/bin/" + command + r"(?=[\s\"])",
                                    str(commands / command), script)
            assert count >= 1, f"updater no longer invokes {command} via a store path"
        updater = root / "updater"
        updater.write_text(script)
        temp = root / "tmp"
        temp.mkdir()
        with open(root / "lock", "w") as lock:
            if locked:
                fcntl.flock(lock, fcntl.LOCK_EX)
            result = subprocess.run(
                ["bash", str(updater), *args], text=True, capture_output=True,
                stdin=subprocess.DEVNULL,
                env={**{k: v for k, v in os.environ.items() if k != "INVOCATION_ID"},
                     "PATH": f"{root}/path:{os.environ['PATH']}", "TMPDIR": str(temp),
                     "FIXTURE": str(root), "FAILURE": failure,
                     "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                     **(env or {})},
            )
        actions = (root / "actions").read_text() if (root / "actions").exists() else ""
        output = result.stdout + result.stderr
        detail = output + actions
        label = " ".join(args)
        complete = {kind: sorted(p.name for p in (snapshots / kind).glob("*Z-*")) for kind in ("lauf", "freigabe")}
        # The cleanup always gets to its end: the temporary GnuPG directory is gone.
        assert not list(temp.iterdir()), detail
        for parent in (snapshots, snapshots / "lauf", snapshots / "freigabe"):
            if parent.exists() and "snapshot\n" in actions:
                assert parent.stat().st_mode & 0o777 == 0o700, detail
        if data == "nodb":
            assert not (root / "vault/data/db.sqlite3").exists(), detail
            assert not (root / "sqlite-calls").exists(), detail
        if expect == "gate":
            # Nothing was switched, selected or marked, and the mirror stays.
            assert result.returncode not in (0, 2) and message in output, detail
            assert "candidate:" not in actions and "old:" not in actions, detail
            if "snapshot" not in message:
                assert "snapshot" not in actions, detail
            assert current.resolve() == old, detail
            assert profile.resolve() == (candidate if boot_selected else old), detail
            assert git("rev-parse", "HEAD", repo=checkout) == deployed, detail
            assert not marker.exists(), detail
            assert complete == {"lauf": kept + future if seeded else [], "freigabe": []}, detail
            assert approval.exists() == bool(approved), detail
        elif expect == "approved":
            assert result.returncode == 0 and approval.read_text().strip() == tip, detail
            assert f"verify:{tip}" in actions and "build" not in actions, detail
            assert git("rev-parse", "HEAD", repo=checkout) == deployed, detail
            assert not marker.exists(), detail
        elif expect == "spec":
            assert result.returncode == 0 and actions == "", detail
            for part in ("# container", "# environment", "# tmpfiles", "# units"):
                assert f"{part}\n" in result.stdout, detail
            assert f"d {root}/vault/data 0750" in result.stdout and "/elsewhere" not in result.stdout, detail
            assert "<tpl@" in result.stdout and "<coreutils>/bin" in result.stdout, detail
        elif expect == "usage":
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
            assert ("snapshot" in actions) != boot_selected, detail
            if not boot_selected:
                assert actions.index("snapshot") < actions.index("candidate:boot"), detail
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
            rolled_back = failure in ("health", "profile", "switch", "interrupt")
            blocked = (env or {}).get("MARKER") == "blocked"
            assert marker.exists() == (rolled_back and not blocked), detail
            assert not blocked or "install: " in output and str(marker) in output, detail
            if marker.exists():
                assert marker.read_text().strip() == git("rev-parse", "main", repo=remote), detail
        else:
            assert result.returncode == 0, detail
            assert "build" in actions, "Equal Git HEAD skipped deployment verification:\n" + detail
            assert current.resolve() == candidate and profile.resolve() == candidate, detail
            # The mirror always ends at the remote main tip (fast-forward or
            # reset), and exactly that commit was signature-checked.
            assert git("rev-parse", "HEAD", repo=checkout) == tip, detail
            assert f"verify:{tip}" in actions, detail
            if already_active:
                assert "candidate:test" not in actions and "snapshot" not in actions, detail
            else:
                assert actions.index("snapshot") < actions.index("candidate:test"), detail
                # One new complete copy, next to the newest two older ones of its kind.
                kind = "freigabe" if approved == "tip" else "lauf"
                new = [name for name in complete[kind] if name.endswith(tip[:12])]
                assert len(new) == 1, detail
                assert complete[kind] == (kept[1:] + new + future if seeded else new), detail
                assert complete["lauf" if kind == "freigabe" else "freigabe"] == [], detail
                copy = snapshots / kind / new[0]
                assert sorted(p.name for p in copy.iterdir()) == ["attachments", "db.sqlite3"], detail
                assert (copy / "attachments/file").read_text() == "attachment\n", detail
                rows = sqlite3.connect(copy / "db.sqlite3").execute("SELECT name FROM users").fetchall()
                assert rows == [("test",)], detail
            assert not marker.exists() and not approval.exists(), detail
        # The value is written by complete runs only, the push goes out for a failed rollback only.
        assert metric.exists() == (expect == "ok" and not failure and textfile), detail
        if metric.exists():
            assert re.fullmatch(r"lab_update_last_ok_timestamp_seconds \d+\n", metric.read_text()), detail
            assert list(metric.parent.iterdir()) == [metric], detail
        pushed = "systemctl start --no-block notify-failure@lab-update-rollback.service\n" in actions
        assert pushed == (expect == "rollback-failed"), detail
        if seeded:
            assert (snapshots / "lauf/mine").is_dir(), detail
            assert not list(snapshots.glob("*/*.partial")), detail
        name = failure or ("already active" if already_active else history)
        name += "".join(f" {key}={value}" for key, value in
                        {"vault": vault, "data": "" if data == "ok" else data, "approved": approved,
                         "folder": folder, "seeded": seeded, "kernel": new_kernel}.items() if value)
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
# Ctrl-C and SIGTERM during the way back do not stop it halfway.
scenario(source, failure="interrupt", history="ff")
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
# A value that cannot be written does not fail a finished deployment.
scenario(source, history="ff", textfile=False)

# The Vaultwarden gate. No approval for a rebuilt store path, an ordinary package update or a
# tmpfiles rule elsewhere ...
for vault in ("store", "packages", "otherrule"):
    scenario(source, history="ff", vault=vault)
# ... but for every difference in what decides over the vault's data ...
DIFFERS = "the built configuration differs"
for vault in ("image", "content", "env", "service", "dropin", "alldropin", "unitdropin", "unit",
              "userunit", "script", "scriptcontent", "nested", "nestedscript", "glob", "globbelow", "brace", "quoted", "parent"):
    scenario(source, history="ff", vault=vault, expect="gate", message=DIFFERS)
# ... and a part that is missing, empty or unreadable on both sides is never "equal".
RUNNING, CANDIDATE = (f"of the {side} system cannot be read" for side in ("running", "candidate"))
for vault in UNREADABLE:
    scenario(source, history="ff", vault=vault, expect="gate", message=RUNNING)
    scenario(source, history="ff", vault=vault, candidate_only=True, expect="gate", message=CANDIDATE)
# It counts as a change, so the owner can approve it, but not together with a new kernel.
for candidate_only in (False, True):
    scenario(source, history="ff", vault="noenv", candidate_only=candidate_only, approved="tip")
    scenario(source, history="ff", vault="noenv", candidate_only=candidate_only, approved="tip",
             new_kernel=True, expect="gate", message="needs a reboot")
# No system path is never read as the running /etc, and never approved.
scenario(source, "nooutput", history="ff", approved="tip", expect="gate", message="printed no system path")
scenario(source, history="ff", args=("spec", "/nonexistent/system"), expect="gate", message="no such system")
# Files in the module's directory: fine when the system stays the same, else to be approved.
FILES = "files in its source directory changed"
scenario(source, history="ff", folder=True, already_active=True)
scenario(source, history="ff", folder=True, expect="gate", message=FILES)
scenario(source, history="ff", folder=True, approved="tip")
scenario(source, "diff", history="ff", folder=True, expect="gate")
# An approval counts for exactly one commit and is used up by its deployment.
scenario(source, history="ff", vault="image", approved="other", expect="gate", message=DIFFERS)
scenario(source, history="ff", vault="image", approved="tip")
scenario(source, history="ff", new_kernel=True, vault="image", approved="tip", expect="gate",
         message="needs a reboot")
# Without a complete copy of the vault nothing is switched or selected for the next boot.
scenario(source, history="ff", seeded=True)
for new_kernel in (False, True):
    scenario(source, "snapshot", history="ff", new_kernel=new_kernel, expect="gate", message="snapshot")
scenario(source, "snapshot", history="ff", seeded=True, expect="gate", message="snapshot")
for data in ("nodb", "emptydb", "nousers", "corrupt"):
    scenario(source, history="ff", data=data, expect="gate", message="snapshot before the switch failed")
# rsync 24: a file vanished while the server was running. Any other error is no copy.
scenario(source, history="ff", env={"RSYNC_STATUS": "24"})
scenario(source, history="ff", env={"RSYNC_STATUS": "23"}, expect="gate", message="snapshot before the switch failed")
# A marker that cannot be written or removed changes neither the rollback nor a finished deployment.
scenario(source, "health", history="ff", env={"MARKER": "blocked"})
scenario(source, history="ff", env={"MARKER": "stuck"})
# Approving: only the tip, only by hand, never while another run is going.
scenario(source, history="ff", args=("approve", "TIP"), expect="approved")
scenario(source, history="ff", args=("approve", "0" * 40), expect="gate", message="not the tip")
scenario(source, "signature", history="ff", args=("approve", "TIP"), expect="gate", message="not signed")
scenario(source, history="ff", args=("approve", "TIP"), locked=True, expect="gate", message="nothing approved")
scenario(source, history="ff", args=("approve", "TIP"), env={"INVOCATION_ID": "x"}, expect="manual-only")
for args in (("approve",), ("approve", "main"), ("spec:/x",), ("spec", ""), ("apply:", "--allow-non-ff")):
    scenario(source, history="ff", args=args, expect="usage")
scenario(source, history="ff", args=("spec", "OLD"), expect="spec")
