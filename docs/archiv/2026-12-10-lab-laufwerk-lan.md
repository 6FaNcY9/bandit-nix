# Lab drives over the home LAN Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Slayer and Albert reach the lab's Samba shares directly over the home LAN, plus a new share `Daten` (L:).

**Architecture:** Branch `feat/lab-laufwerk-lan` is based on `origin/feat/sounds-share` (what the lab runs). Samba stays one server (webhost); we widen `hosts allow` by the home /24 and add iptables accept rules for TCP 445 and UDP 5353 from the two PCs' MACs only, following `hosts/bandit-lab/services/bnet/model-share.nix`. avahi publishes `bandit-lab.local` on the cable only. The Windows logon script maps by that name (owner: names only, never IPv4).

**Tech Stack:** NixOS (services.samba, services.avahi, iptables firewall extraCommands), PowerShell.

**Spec:** `docs/superpowers/specs/2026-12-10-lab-laufwerk-lan-design.md`

## Global Constraints

- Slayer LAN IP `192.168.0.100` (MAC bc:fc:e7:06:32:55), Albert `192.168.0.226` (MAC 60:cf:84:cc:7d:2a). Lab cable `enp44s0` 192.168.0.160.
- Gate is the MAC (`-m mac --mac-source`), for 445 and 5353, on `enp44s0` and `wlo1`; `hosts allow` may add 192.168.0.0/24 behind that gate. No DHCP reservation needed. Tailnet access stays as today.
- PCs use names only: `\\bandit-lab.local\<share>` (avahi on `enp44s0` only, A record only).
- iptables firewall (nftables off); no `allowedTCPPorts` on non-tailscale interfaces (ci/lab-surface.nix line 84 forbids it) → use `extraCommands`/`extraStopCommands` like model-share.nix, on `enp44s0` and `wlo1`.
- `server smb encrypt = desired`.
- Commits unsigned: `git commit --no-gpg-sign`. Never push to main.

## Review Focus

- Laptop/phone over Tailscale must still reach `storage` and `Sounds` (tailnet ranges unchanged in `hosts allow`).
- A third LAN device (e.g. 192.168.0.241) must NOT reach 445/5353: every such rule carries `--mac-source`, asserted in ci.
- Stop/reload of the firewall must remove the rules (extraStopCommands mirror, `-D … || true`).
- PC IP changes: harmless, the gate is the MAC and the drive script uses the name. A changed MAC (new NIC) needs a Nix change.
- `Daten` writable only by user `sounds` (the PCs' one SMB user, error 1219 forbids a second); not guest.

---

### Task 1: Lab — LAN SMB for two PCs + share `Daten`

**Files:**
- Create: `hosts/bandit-lab/services/sounds-share/lan.nix` (imported from `sounds-share/default.nix`; Samba globals, avahi, MAC firewall rules)
- Modify: `hosts/bandit-lab/services/sounds-share/default.nix` (imports, `Daten` share for user `sounds`, tmpfiles `/srv/daten` 0775 sounds sounds, comment)
- Modify: `ci/lab-surface.nix:89` assertion
- Modify: `hosts/bandit-lab/services/backup/shared.nix` only if `/srv/sounds/eingang` style backup applies — `/srv/daten` is NOT backed up by default (big data); add a one-line comment saying so in lan.nix.

**Interfaces:**
- Produces: shares `\\bandit-lab.local\Daten` (user `sounds`, same password: Windows allows one user per server name, a second one fails with error 1219), existing `Sounds`, `Eingang`.

- [ ] Step 1: Change ci/lab-surface.nix line 89 to expect `"127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48 192.168.0.0/24"`, and assert that every `tcp --dport 445` and `udp --dport 5353` line in `extraCommands` carries `-m mac --mac-source` with one of the two MACs (4 lines each); `server smb encrypt == "desired"`; avahi `allow-interfaces == ["enp44s0"]`, `openFirewall` off, IPv6 off.
- [ ] Step 2: Run the lab-surface check (`nix build .#checks.x86_64-linux.lab-surface` or the name in flake.nix; NOT full `nix flake check`, it OOMs). Expected: FAIL on hosts allow.
- [ ] Step 3: Implement lan.nix: `services.samba.settings.global."hosts allow" = lib.mkForce "<string above>"`; `"server smb encrypt" = "desired"`; avahi (publish addresses, `enp44s0` only, no AAAA, `openFirewall = false`); firewall rules for each MAC × {445/tcp, 5353/udp} × {enp44s0, wlo1} with `-w -I/-D nixos-fw … -j nixos-fw-accept` in extraCommands / extraStopCommands (`|| true`). Add `Daten` share in default.nix (common + path /srv/daten, read only no, valid users sounds, force group sounds, masks 0664/0775).
- [ ] Step 4: Re-run the check → PASS. Build the lab system: `nix build .#nixosConfigurations.bandit-lab.config.system.build.toplevel --no-link` → success.
- [ ] Step 5: Commit `bandit-lab: SMB over the home LAN for slayer and albert, share Daten`.

### Task 2: liefern script + Windows drive script

**Files:**
- Modify: `~/cluster/sounds-laufwerk/laufwerk.ps1` (outside repo): map S:, T:, L: to `\\bandit-lab.local\Sounds|Eingang|Daten`, then print `Resolve-DnsName bandit-lab.local` (must be 192.168.0.160, not 100.x); all three as user `sounds`; keep its letter-taken check (now incl. L:) and its delete-before-map lines; desktop link `Lab-Daten.lnk` (links use the name too).
- Create: `~/lab-laufwerk-lan-liefern.sh` (outside repo), modelled on `~/.local/state/liefern/fertig/2026-12-10-1600-sounds-share-liefern.sh`: deploy the commits to the lab the same way that script does (pinned sha, `tools/ship-claude --deploy`), then verify: `testparm -s | grep -A3 '^\[Daten\]'`, `iptables -S nixos-fw | grep -E '445|5353'` (all with `--mac-source`), avahi active and `avahi-resolve -n bandit-lab.local` → 192.168.0.160; then run the PC part like `~/sounds-laufwerk.sh` (password file copied with the script, pc-admin per PC). A non-listed LAN source cannot be tested from the lab itself (say so).
- Write the speed test commands into the script's final echo: robocopy 5 GB + 10 000 small files from `\\bandit-lab.local\Daten` (owner runs via pc-admin later).

- [ ] Step 1: `bash -n` + `shellcheck` on the liefern script → clean.
- [ ] Step 2: PowerShell syntax check if `pwsh` is available via `nix shell nixpkgs#powershell -c pwsh -NoProfile -Command "[ScriptBlock]::Create((Get-Content -Raw laufwerk.ps1))"` → no error.
- [ ] Step 3: Commit nothing outside the repo; report paths.
