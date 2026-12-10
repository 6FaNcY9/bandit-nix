# Sounds-Laufwerk Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Albert's and Slayer's samples/MIDI sorted once on bandit-lab and visible as drive `S:` "Sounds" on the PCs.

**Architecture:** Samba shares on the lab (module in bandit-nix). PCs push selected files with robocopy into a raw
mirror; a Python sorter on the lab builds a hardlink tree by type from the sample DB.

**Tech Stack:** NixOS `services.samba`, Python 3 stdlib (sqlite3, os.link), Windows PowerShell 5.1 + robocopy.

**Spec:** `docs/superpowers/specs/2026-12-10-sounds-share-design.md`

## Global Constraints
- Never delete or change files on the PCs; robocopy only copies (no `/MIR`, no `/MOV`, no `/PURGE`).
- Lab paths: `/srv/sounds/roh/<pc>/<drive letter without colon>/<path without drive>`, `/srv/sounds/sortiert`, `/srv/sounds/eingang`.
- Shares: `Sounds` (read-only, user `sounds`), `Eingang` (writable, `sounds`), `Sounds-Import` (writable, only `sounds-import`). No change to Samba `global` or share `storage`.
- Passwords never in the repo, never printed, never seen by Claude: `/var/lib/sounds-share/<user>.pw`, root 0600.
- Only rows from DB view `sounds` (primary, non-junk midi/audio) plus `kind in ('instrument','preset')` with `junk=0 and is_primary=1` are copied. No `project` files.
- Folder names German, exactly: `Schlagzeug\Kick`, `Schlagzeug\Snare`, `Schlagzeug\HiHat`, `Schlagzeug\Clap`, `Schlagzeug\808`, `Schlagzeug\Becken`, `Schlagzeug\Percussion`, `Schlagzeug\Loops`, `Bass`, `Gesang`, `Effekte`, `Flächen`, `Melodien`, `Akkorde und Piano`, `Loops`, `MIDI\Akkorde`, `MIDI\Melodien`, `MIDI\Drums`, `MIDI\Sonstiges`, `Instrumente und Presets`, `Unsortiert`.
- PowerShell must run on Windows PowerShell 5.1 (no `??`, no `-Parallel`), background priority like `~/cluster/albert-samples/scan.ps1`.

## Review Focus
- File names that clash inside one target folder → second gets ` (2)` suffix, never overwrites (test in Task 1).
- A DB row whose raw file was not copied (copy unfinished) → skipped and counted, not an error (test in Task 1).
- Paths over 260 chars and umlauts in robocopy → `\\?\`-safe handling, UTF-8 list file read with `-Encoding UTF8` (Task 3).
- Re-running the copy after a break → continues, does not recopy finished files (`/XO`, Task 3).
- Sorter run while Samba serves the old tree → build in `sortiert.new`, swap by rename, keep `sortiert.alt` (test in Task 1).

---

### Task 1: Copy lists + sorter (Python, laptop `~/cluster/sounds/`)

**Files:**
- Create: `~/cluster/sounds/sounds.py`, `~/cluster/sounds/test_sounds.py`

**Interfaces:**
- Produces: `python3 -I sounds.py liste DB PC OUT.txt` → UTF-8 file, one Windows path per line (rows to copy for that PC, sorted by path).
- Produces: `python3 -I sounds.py sortieren DB ROH ZIEL` → builds `ZIEL.new`, swaps to `ZIEL`, old to `ZIEL.alt`; prints `linked=N missing=M`.
- `target_folder(kind: str, type_guess: str|None, form: str|None) -> str` (one of the German folders above).
- `raw_path(roh: str, pc: str, path: str) -> str` (`C:\a\b.wav` → `roh/<pc>/C/a/b.wav`).

- [ ] **Step 1: Tests** (`unittest`, temp dirs, a tiny SQLite with the DB columns `pc,kind,path,name,type_guess,form,pack,junk,is_primary`):
  - `test_target_folder`: `("audio","kick",None)→"Schlagzeug/Kick"`, `("audio","drumloop",None)→"Schlagzeug/Loops"`, `("audio","keys",None)→"Akkorde und Piano"`, `("midi","chord",None)→"MIDI/Akkorde"`, `("midi","kick",None)→"MIDI/Drums"`, `("preset",None,None)→"Instrumente und Presets"`, `("audio",None,None)→"Unsortiert"`, `("audio","other",None)→"Unsortiert"`.
  - `test_liste_filters`: junk, non-primary, `project` and other-PC rows are not in the list.
  - `test_sort_links_and_clash`: two files named `Kick 1.wav` from different packs in the same pack folder name → `Kick 1.wav` and `Kick 1 (2).wav`; both are hardlinks (`os.stat(...).st_ino` equal to raw).
  - `test_sort_missing_counted`: DB row without raw file → `missing=1`, no exception.
  - `test_swap_keeps_alt`: second run leaves `ZIEL.alt` = first tree, `ZIEL` = new.
  - `test_readme_written`: `ZIEL/LIES MICH.txt` exists and names `Schlagzeug` and `Eingang`.
- [ ] **Step 2:** `cd ~/cluster/sounds && nix shell nixpkgs#python3 -c python3 -I -m unittest test_sounds -v` → FAIL.
- [ ] **Step 3:** Implement. Target = `<folder>/<pack or "Ohne Paket">/<name>`. `LIES MICH.txt` = 5 plain German sentences (what is where, "Eingang" for new sounds, nothing can be deleted here, ask nobody). Type map is one dict at the top; unknown types → `Unsortiert`.
- [ ] **Step 4:** Tests PASS. Then real run: `liste /tmp/samples-v2.db albert /tmp/liste-albert.txt` and `slayer`; print line counts and total bytes (sum `size_bytes`) per PC.
- [ ] **Step 5:** Not a git repo; no commit. Report counts.

### Task 2: Samba module (bandit-nix `feat/sounds-share`)

**Files:**
- Create: `hosts/bandit-lab/services/sounds-share/default.nix`
- Modify: `hosts/bandit-lab/default.nix` (or wherever services are imported; follow `samples`), backup paths file (find with `git grep -n "/srv/storage\|paths" hosts/bandit-lab/services/backup`) to add `/srv/sounds/eingang`.

**Interfaces:**
- Produces: system users `sounds`, `sounds-import` (group `sounds`, `isSystemUser`, no shell); dirs via `systemd.tmpfiles`: `/srv/sounds` 0755 root, `roh` 0775 `sounds-import:sounds`, `eingang` 0775 `sounds:sounds`, `/var/lib/sounds-share` 0700 root.
- Shares in `services.samba.settings`: `Sounds` (path `/srv/sounds/sortiert`, `read only = yes`, `valid users = sounds`, `guest ok = no`, `browseable = yes`), `Eingang` (`/srv/sounds/eingang`, writable, `valid users = sounds`, `force group = sounds`), `Sounds-Import` (`/srv/sounds/roh`, writable, `valid users = sounds-import`, `browseable = no`).

- [ ] **Step 1:** Write the module; header comment like other services (what, why, how to undo).
- [ ] **Step 2:** Build the lab config the same way `ship-claude` does (read `~/.local/bin/ship-claude` or the previous `~/.local/state/liefern/fertig/*samples-suche-liefern.sh` for the exact command). Expected: build succeeds.
- [ ] **Step 3:** `nix eval` the generated `smb.conf` text (`config.services.samba.settings`) and assert the three shares and that `global` and `storage` are unchanged versus `origin/main`.
- [ ] **Step 4:** `git commit --no-gpg-sign -m "bandit-lab: Sounds share (Samba) for sorted samples"`; push the branch (never main).

### Task 3: Copy script for the PCs (`~/cluster/sounds-kopie/kopie.ps1`)

**Interfaces:**
- Consumes: list file from Task 1 copied into the same folder as `liste.txt`.
- Produces: `kopie.ps1 -Pc albert -Passwort <pw>`: `net use \\bandit-lab\Sounds-Import /user:sounds-import <pw>`, groups list lines by folder, per folder `robocopy <src folder> \\bandit-lab\Sounds-Import\<pc>\<drive>\<rest> <file names…> /XO /R:2 /W:5 /NP /NJH /NJS` (batch file names so a command line stays < 8000 chars), background priority, prints `ordner=N dateien_ok=… fehler=…` at the end, `net use /delete` in `finally`. robocopy exit codes < 8 are success.

- [ ] **Step 1:** Write it. Syntax check: `nix shell nixpkgs#powershell -c pwsh -NoProfile -Command "[void][System.Management.Automation.Language.Parser]::ParseFile('kopie.ps1',[ref]$null,[ref]$e); $e"` → no errors.
- [ ] **Step 2:** Owner wrapper `~/sounds-kopie-<pc>.sh`: copies `/tmp/liste-<pc>.txt` into `~/cluster/sounds-kopie/liste.txt`, reads the password with `ssh -t bandit-lab sudo cat /var/lib/sounds-share/sounds-import.pw` into a variable (never echoed), runs `pc-admin run <pc> ~/cluster/sounds-kopie kopie.ps1 -Pc <pc> -Passwort "$pw"` with output to `~/sounds-kopie-<pc>.log`. shellcheck clean.

### Task 4: Drive script for the PCs (`~/cluster/sounds-laufwerk/laufwerk.ps1`)

- Produces: `laufwerk.ps1 -Passwort <pw>`: writes `C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\Sounds-Laufwerk.cmd` containing `net use S: \\bandit-lab\Sounds /user:sounds <pw> /persistent:no` and `net use T: \\bandit-lab\Eingang /user:sounds <pw> /persistent:no` (only if letters are free; otherwise print which letter is taken and stop), and a Public-Desktop shortcut "Sounds" → `\\bandit-lab\Sounds`. Prints what it wrote (password masked).
- [ ] **Step 1:** Write + parse check like Task 3. Owner wrapper `~/sounds-laufwerk.sh` runs it for albert and slayer with the `sounds` password.

### Task 5: Delivery scripts (liefern)

- [ ] **Step 1:** `~/sounds-share-liefern.sh`: ship branch `feat/sounds-share` like the samples script (signed, `ship-claude --deploy`), then on the lab with sudo: generate both passwords (`openssl rand -base64 18`) only if the `.pw` file is missing, `smbpasswd -a -s`, check `systemctl is-active samba-smbd`, `smbclient -L //127.0.0.1 -U sounds` with the password file lists `Sounds` and `Eingang`. shellcheck clean. Queue with `liefern add`.
- [ ] **Step 2:** `~/sounds-kopie-liefern.sh`: runs the two copy wrappers one after another (Albert first), then on the lab `nix shell nixpkgs#python3 -c python3 -I sounds.py sortieren <DB> /srv/sounds/roh /srv/sounds/sortiert` (as root, DB copied to the lab first), then the drive wrapper. Queue after Step 1 is delivered.
