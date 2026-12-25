# bandit-lab updates and rollback

Automatic updates are **on** (resumed 2026-10-08): `lab-update-apply.timer` in
`hosts/bandit-lab/services/auto-rebuild/default.nix` applies a signed
fast-forward `origin/main` hourly (up to ten minutes of randomized delay). A
deploy that restarts Minecraft disconnects players; ask everyone to
`/jarvis dismiss` first (see minecraft/ADMIN.md). To pause again, set
`enable = false` and deploy, or mask the timer at runtime as below.

Until a pause (`enable = false`) has been deployed, a timer that is already running on the
host keeps firing. `systemctl disable` does not work on NixOS (the unit links
live in the read-only Nix store), so stop it with a runtime mask, which lasts
until the next reboot:

```bash
sudo systemctl mask --runtime --now lab-update-apply.timer
# undo before re-enabling the timer without a reboot:
sudo systemctl unmask --runtime lab-update-apply.timer
```

The `lab-update-check.service` unit still exists for on-demand checks
(`sudo lab-update check` or `sudo systemctl start lab-update-check`); only its
timer was removed.

## Review and apply

From the laptop, with the finger instead of the lab's sudo password:

```bash
lab-apply
```

Laptop sudo (pam_fprintd, password as fallback) unlocks the root-only key in
`/var/lib/lab-apply` (`modules/system/lab-apply.nix`). bandit-lab accepts it for root only from the
laptop's tailnet address and only to start `lab-update-apply.service`, whose log `lab-apply`
shows; a dropped connection leaves the deploy running instead of rolling it back. On the lab
itself, or as a fallback:

```bash
sudo lab-update check
sudo git -C /etc/nixos/bandit-nix log --oneline HEAD..origin/main
sudo lab-update apply
sudo bandit-lab-health
```

The apply path refuses a dirty checkout and requires a commit signed by one of
the configured deployment keys. It builds the fetched commit directly with at
most two concurrent jobs and four cores per job. It then test-activates the
candidate, runs the lab health check, switches, and checks health again. The
checkout advances only after those steps succeed. Only fast-forward updates
are applied (see below). Public HTTPS is read-only and requires no deploy key.

The headless health policy intentionally excludes `getty@tty1.service`.

## Fast-forward only (downgrade protection)

`lab-update apply` deploys a new `origin/main` only if the commit the lab
currently has checked out is an ancestor of it. Two cases are refused before any
build or activation, even when the commit is validly signed:

- **downgrade**: `origin/main` was moved back to an older commit, for example
  one from before a password rotation;
- **diverged**: history was rewritten (rebase or force-push).

`sudo lab-update check` reports these as `Non-fast-forward (downgrade|diverged)
... lab-update apply will refuse it` and changes nothing. Refusals exit with
status 1 and the message `Refusing downgrade update ...`.

If a rewrite is intended and you have reviewed it (for example you really did
rebase `main` yourself), run the explicit override by hand:

```bash
sudo lab-update apply --allow-non-ff
```

It warns, builds, activates and health-checks as usual, then hard-resets the
mirror checkout to the deployed commit. The flag only works with `apply`, no
systemd unit may pass it (the `lab-update` flake check fails if one does), and
it must never be added to a timer.

The updater fetches `main` with an explicit refspec and no tags and resolves
only `refs/remotes/origin/main`. (A bare `origin/main` is ambiguous and git
prefers a *tag* of that name, which would let a pushed tag pick what is
deployed; a regression test covers this.) `--allow-non-ff` is refused whenever
`INVOCATION_ID` shows the updater runs inside a systemd unit, so even a wrapper
script cannot enable it unattended. Check once on the lab that a normal sudo
session is unaffected: `sudo env | grep -c INVOCATION_ID` must print `0`.

Residual risks, stated honestly:

- The gate enforces ancestry, not "was on `main`". Any commit signed by a
  trusted key that descends from the deployed commit is accepted, including a
  signed revert, a signed merge that brings old content back, or an unmerged
  side-branch commit force-pushed onto `main`. Only the tip signature is
  checked, not the commits between the deployed one and the tip. The signing
  keys and GitHub access therefore remain the root of trust; see the key
  sections below.
- The anchor is the checkout at `/etc/nixos/bandit-nix`. Never move its HEAD by
  hand (`git pull`, `git reset`): that is equivalent to `--allow-non-ff`.
  Deleting or re-cloning the checkout is trust-on-first-use with no anchor, and
  the Vaultwarden gate then compares only the built systems (the diff of its
  source directory is empty), so treat it as a manual, reviewed action.
- If the machine loses power between the final `switch` and the checkout
  fast-forward, the system runs the new commit while the anchor is one step
  behind until the next successful run.
- `sudo lab-update check` exits 0 even for a refused non-fast-forward; the
  refusal shows up when `apply` runs.

## GitHub branch protection (manual, owner only)

Make GitHub refuse the history rewrite in the first place. This is a one-time
setting that cannot be done from this repository. Steps, using GitHub's rulesets
([documentation](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository)):

1. Open the repository on GitHub and click **Settings**.
2. In the left sidebar, under "Code, planning, and automation", click
   **Rulesets**, then **New ruleset**, then **New branch ruleset**.
3. Name it, for example `protect main`. Set **Enforcement status** to
   **Active**.
4. Under **Target branches**, click **Add a target** and choose
   **Include default branch**.
5. Leave the **Bypass list** empty so that nobody, including you, can push
   around the rules.
6. Tick **Restrict deletions** and **Block force pushes**.
7. Optional but recommended: tick **Require signed commits**. Your commits are
   signed with `4D8770567A65FE1369E2BCC1611871842A8C1619`, which GitHub accepts
   once the key is on your account. Web merges made on github.com carry
   GitHub's own signature, which the lab does not trust, so merge locally and
   push.
8. Click **Create**.

To confirm it works, try a harmless force-push to a scratch branch name that the
ruleset does not cover (it will succeed) and then to `main` (it must be
rejected); do not test with real history.

## If the phone signing key is lost or exposed

The lab trusts two keys (see `auto-rebuild/default.nix`): the laptop key and a
phone key. The phone key is the more exposed one. If the phone is lost, stolen
or compromised:

1. **Stop deployments from the phone key at once.** On the laptop, remove the
   phone key from the updater:
   - delete `hosts/bandit-lab/services/auto-rebuild/lab-update-phone-signing-key.asc`;
   - remove `phoneSigningKeyFingerprint`, the second `--import` argument and the
     phone line of the `--import-ownertrust` printf in
     `hosts/bandit-lab/services/auto-rebuild/default.nix`.
   Commit signed with the laptop key, push to `main`, then run
   `sudo lab-update apply` on the lab. Until that apply finishes the lab still
   trusts the phone key.
2. **Cut off GitHub access from the phone.** On github.com open **Settings**,
   then **SSH and GPG keys**, and delete the phone's SSH and GPG keys. Under
   **Settings**, **Applications**, revoke authorised apps and tokens used from
   the phone, and sign out its sessions.
3. **Revoke the key.** Use the revocation certificate you made when creating
   the key and publish the revoked key to GitHub. If no certificate exists the
   lost key cannot be revoked, but steps 1 and 2 already remove its power
   (generate and store an offline revocation certificate for every signing key
   you keep).
4. **Review what was pushed.** Compare `git log origin/main` against what you
   remember pushing since the phone was last under your control. A fast-forward
   commit signed by the phone key would have been accepted by the lab.
5. Pause automatic apply until this is done: `sudo systemctl mask --runtime
   --now lab-update-apply.timer`.

## If Tailscale is down (SSH recovery)

sshd, SMB and Minecraft are reachable over the tailnet only, and the public
Cloudflare SSH route is gone. `bandit-lab-health` fails a deployment (and
`lab-update` rolls back) when `tailscale status` is not `Running`, so a bad
update cannot silently lock you out. If Tailscale breaks anyway (account
expiry, outage, broken state), recover at the machine itself:

1. Log in on the lab's own keyboard and screen (it is a laptop).
2. Look at the service: `systemctl status tailscaled` and `tailscale status`.
3. Restart it: `sudo systemctl restart tailscaled`. If it reports that the
   machine needs to log in, run `sudo tailscale up` and open the printed link
   on another device.
4. Confirm from the laptop: `ssh bandit-lab`.
5. If a configuration change caused it, roll back: `sudo nixos-rebuild switch
   --rollback`, then `bandit-lab-health`.

Do not add a LAN or public SSH route as a workaround; decision D6 chose
Tailscale only.

Prevent the commonest cause, node-key expiry: in the Tailscale admin console
(machines list, the menu of `bandit-lab`) choose **Disable key expiry**, and
check it with `tailscale status --json | jq .Self.KeyExpiry` (empty or null
means no expiry). Also keep an eye on ACL changes, which can cut the laptop off
without any change on the lab.

## Vaultwarden changes

A rollback restores configuration and services, never the data under
`/srv/containers/vaultwarden/data`. So the updater asks the owner before it
deploys anything that decides over that data, and keeps a checked copy of the
vault before every switch.

An approval is needed when one of these two triggers fires; the refusal in the
log names which one and shows the lines or files:

- **The built configuration differs** between the running and the candidate
  system: the whole `vaultwarden.container` with its drop-ins, the text of the
  environment template (placeholders, no secrets), the tmpfiles rules whose path
  is, contains or lies in `/srv/containers/vaultwarden` (globs included), and
  every other unit whose text names `vaultwarden` or that path. Today these are
  the two restic backup units and `node-exporter.container`, so a new
  node-exporter image asks for an approval too.
- **Files in `hosts/bandit-lab/services/vaultwarden/` changed**, unless the
  candidate is exactly the system that already runs. A comment-only commit in
  that directory therefore passes when it ships alone; bundled with other
  changes it needs `approve`.

Store paths in the container unit count by their content, in the other units by
package name without version. The scripts NixOS writes for a unit
(`unit-script-*`) are compared with their text and that of the files they call, and a
unit whose scripts name the vault is compared too. So a change to the shared backup
script needs an approval. New package versions or a kernel need none, nor does Podman
unless it generates different units.

A part that is missing, empty or unreadable, in the running or the candidate
system, counts as changed and needs `approve` as well. The log says which side
and which part; look at that before approving.

See what is compared (no root needed; it prints no secrets):

```bash
lab-update spec                  # the running system
lab-update spec /nix/store/...   # any built bandit-lab system
```

### Approve a change

1. Push the signed commit to `main`. The hourly run refuses it and prints the
   difference (`journalctl -u lab-update-apply -n 60`).
2. On the lab: `sudo lab-update approve <full commit id>`. It takes only the
   current tip of `main` and runs the same checks as an apply. It deploys nothing.
3. On the laptop: `lab-apply`, or wait for the timer.

The approval (`/var/lib/lab-update/approved`) counts for exactly this commit and
is removed after its deployment. A newer commit on `main` needs its own. The
command is refused inside a systemd unit and while another run is going.

A Vaultwarden change together with a new kernel (or kernel modules) is refused
even with an approval. If the kernel is already selected and only the reboot is
missing, reboot first. If both came in together, push a commit that takes the
Vaultwarden change back, deploy, reboot, and ship the change again.

### Take the gate back

Revert in this order, so that every step can be deployed: first the commit
"lab-update: record the last complete run, push when a rollback fails" (if it is
on `main`), then "lab-update: compare what decides over the vault's data, keep a
checked copy". Push and deploy these. Only then revert "lab-update: put the text
of Vaultwarden's environment template into the system", because the gate reads
that file.

### Copies of the vault

Before each switch, and before a system is selected for the next boot, the
updater writes the database (checked with `PRAGMA integrity_check` and a user
count) and then the attachments to `/var/backup/vaultwarden-vor-update/lauf`, or
to `.../freigabe` for an approved Vaultwarden change. The newest three of each
stay; names dated in the future (the clock was wrong) are kept and not counted.
With a new kernel the copy is taken when the system is selected, not at the
reboot. The copies are on the lab's own disk and do not replace the nightly
restic backup.

If the copy fails, nothing is switched or selected, no marker is written, and the
timer tries again every hour. Usual causes: the disk is full
(`df -h /var/backup`), the database stays locked for more than ten seconds, it is
missing or damaged, or it has no users.

Nothing restores them automatically. By hand, on the lab: stop
`vaultwarden.service`, set the current data directory aside, copy the chosen
snapshot into a fresh `/srv/containers/vaultwarden/data` without the old
`db.sqlite3-wal` and `db.sqlite3-shm`, give it to the container's user with
`chown -R 1000:100`, start the service and run `bandit-lab-health`. Everything
saved in the vault after the snapshot is missing then.

## Inspect failures

```bash
systemctl status lab-update-check.service
journalctl -u lab-update-apply.service -b --no-pager
journalctl -u lab-update-check.service -b --no-pager
systemctl --failed
sudo bandit-lab-health
```

If activation or health validation fails, `lab-update` re-tests or restores the
previous system configuration automatically. Confirm the live system and
profile history with:

```bash
readlink -f /run/current-system
sudo nix-env --profile /nix/var/nix/profiles/system --list-generations
```

A candidate that was rolled back is written to `/var/lib/lab-update/failed-candidate`
and not tried again. A new commit on `main` gets past it; to retry the very same
commit, remove the marker with `sudo rm /var/lib/lab-update/failed-candidate`.

`reboot needed to activate <sha>` means a new kernel or new kernel modules: the
system is selected for the next boot and not activated. The owner reboots when
nobody is online; the next run after that records the commit as deployed.

For a later manual rollback, choose a known-good generation with
`sudo nixos-rebuild switch --rollback`, then rerun `bandit-lab-health`.
