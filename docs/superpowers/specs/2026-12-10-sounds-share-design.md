# Sounds-Laufwerk im Lab (Design, 2026-12-10)

## Intent
All music samples and MIDI files from Albert's PC (and Slayer's) live once, sorted, on bandit-lab and show up
as a network drive ("S: Sounds") on Albert, Slayer and the owner's laptop. The folder names must be so plain
that someone with no music knowledge ("Albert's grandma") finds kicks, bass or chords without asking.
Approved by the owner 2026-12-10 ("passt").

## Goals
- One sorted, read-only tree in the lab: `Schlagzeug\Kick\<Paket>\…`, `Bass\`, `Gesang\`, `Effekte\`,
  `Flächen\`, `Melodien\`, `Loops\`, `MIDI\Akkorde\`, `MIDI\Melodien\`, `MIDI\Drums\`,
  `Instrumente und Presets\`, `Unsortiert\`, plus `LIES MICH.txt` (5 plain German sentences).
- Under each type the pack name, so producers still find their packs.
- A separate writable `Eingang` share for new sounds.
- Reachable only over the tailnet (Albert, Slayer, laptop).

## Non-goals / anti-goals
- Never delete or change anything on Albert's or Slayer's PCs. Copy only.
- No junk (Steam game files, `._*`, NKS previews, plugin-internal ProgramData/Program Files content) and no
  duplicate copies in the sorted tree.
- Nobody but the owner can change the sorted tree (read-only share), so nothing breaks by accident.
- Later, separate projects (not here): owner drive on Slayer, Yassin video storage 100–200 GB.

## Constraints
- Lab: NixOS (bandit-nix, `hosts/bandit-lab/services/<name>/`), `/` is btrfs with 3 TB free. Deploy only via the
  owner's `liefern` queue; signed merges; secrets via sops, created by the owner, never by Claude.
- Albert is on powerline LAN: first copy of ~400–500 GB takes a night or more and must resume after breaks.
- PC access only via `pc-admin run <pc> <folder> <script.ps1>` (owner fingerprint, Windows PowerShell 5.1, admin).
- Windows 11 refuses SMB guest access by default, so the share needs a user + password.
- Source of truth for what to copy and where it goes: the sample DB (`~/cluster/albert-samples-db/to_db.py`,
  columns `junk`, `is_primary`, `type_guess`, `kind`, `pack`, `pc`, `path`).

## Approaches
1. **Samba share in the lab, PCs push with robocopy, lab sorts with hardlinks (picked).** PCs copy the selected
   files 1:1 into a raw mirror; the lab builds the sorted tree from the DB as hardlinks into the mirror (no extra
   space, re-sortable any time). Standard Windows drive, robust resume.
2. Nextcloud/WebDAV: rejected; the homecloud Nextcloud is a demo not to touch, and WebDAV drives on Windows are
   slow and flaky with 500k files.
3. Sorting on the PCs before copying: rejected; sorting logic would run in PowerShell 5.1 on two PCs, and every
   re-sort would need the owner's finger.

## Design
- **Storage:** `/srv/sounds/roh/<pc>/<drive letter>/<original path>` (raw mirror, only primary non-junk sound,
  instrument and preset files), `/srv/sounds/sortiert/` (hardlink tree, built in a new dir and swapped in),
  `/srv/sounds/eingang/`.
- **Samba** (`services.samba`, bind to `tailscale0` only, SMB3 only, no guest):
  - `Sounds` → `sortiert`, read-only for user `sounds`.
  - `Eingang` → `eingang`, writable for `sounds`.
  - `Sounds-Import` → `roh`, writable only for user `sounds-import` (used by the copy job).
  - Passwords from sops; owner creates them in a liefern script that asks hidden.
- **Firewall:** port 445 only on `tailscale0`; tailnet policy grant for albert/slayer/laptop to the lab on tcp:445.
- **Copy job (per PC):** the lab/laptop writes a file list from the DB; `pc-admin run <pc> …` runs a script that
  maps `\\bandit-lab\Sounds-Import` with the import user, robocopies folder by folder (`/XO /R:2 /W:5`, background
  priority, log), and reports counts. Re-running continues.
- **Sorter (lab):** reads the DB and the mirror, creates `sortiert.new/<Typ-Ordner>/<pack>/<name>` hardlinks
  (name clash → append ` (2)`), writes `LIES MICH.txt`, then swaps `sortiert.new` → `sortiert` (old one kept as
  `sortiert.alt` until the next run). Type → folder mapping is one table in the script.
- **Drive on the PCs:** `pc-admin` script stores the `sounds` credential (cmdkey) and maps `S:` persistently for
  the logged-in user (scheduled task at logon), named "Sounds".

## Decisions after the builder check (Claude, full-auto, 2026-12-10)
- **Samba already runs** in `hosts/bandit-lab/services/webhost/default.nix` (share `storage`, SMB2 min, signing
  mandatory, tailnet-only hosts allow, 139/445 open on `tailscale0` only). Global settings stay untouched; the new
  module only adds the shares `Sounds`, `Eingang`, `Sounds-Import` with `guest ok = no` and `valid users`.
  "SMB3 only" is dropped (would hit `storage`).
- **Passwords:** two system users `sounds` and `sounds-import` (no shell). The owner's liefern script generates
  random passwords on the lab, stores them root-only in `/var/lib/sounds-share/<user>.pw` and runs `smbpasswd`.
  Claude never sees them. Owner-run wrapper scripts read them with `ssh -t bandit-lab sudo cat …` and hand them
  to `pc-admin run` as an argument.
- **Windows account:** `pc-admin` runs as an admin over SSH, not as the person at the desk. So the drive is set up
  machine-wide: a script in `C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp` runs
  `net use S: \\bandit-lab\Sounds /user:sounds <pw> /persistent:no` at every logon, plus a desktop link "Sounds".
  The `sounds` password is therefore readable by users of that PC; acceptable, it only grants read + Eingang.
  The import password is only passed during a copy run and never stored on the PC.
- **Slayer is in the first build:** the DB already holds Slayer's scan (`pc='slayer'`, same `scan.ps1`).
- **Backup:** only `/srv/sounds/eingang` goes into the backup; `roh` and `sortiert` can be copied again.
- **Eingang** files stay where they are; no automatic sorting.
- **Type → folder table** is Claude's call (in the sorter). Plugin-internal content (EZkeys, Ableton Core Library)
  counts as junk in the DB and is not copied (the plugins ship it anyway).

## Left to the builder
- Exact pack rule (from the DB's `pack` column), Samba tuning, whether `Unsortiert` keeps original sub-folders.
