# Lab drives over the home LAN — design

Date: 2026-12-10. Status: waiting for owner approval.

## Intent

The lab is the big shared store. Slayer and Albert open data straight from the lab at
full LAN speed, so their own NVMe stays free for games and GPU work (models, renders,
projects that need local speed). Data should feel "like a local disk", not a copy job.

## Goals

- Slayer and Albert reach the lab's Samba shares over the home LAN (192.168.0.x), not
  through Tailscale/WireGuard. Target: the slower NIC's line rate (1 GbE ≈ 110 MB/s,
  2.5 GbE ≈ 280 MB/s for large files).
- One new general share `Daten` (drive `L:` = "Lab") next to the existing `Sounds` (S:)
  and `Eingang` (T:).
- Measured before/after: one large file and one folder of many small files.

## Non-goals (now)

- Games installed on the lab (needs iSCSI, way 2; later, own design).
- Sync/caching tools (Syncthing, rclone VFS): they copy data locally, the opposite of the goal.
- Laptop and phone access (they keep using Tailscale).

## Anti-goals

- Opening Samba to the whole home network. Only Slayer and Albert, by MAC, plus the tailnet as today.
- IPv4 addresses on the PCs (owner, 2026-12-10): PCs use names only, on the LAN and on Tailscale.
- Changing which person sees which share.

## Facts found

- All three machines are on 192.168.0.x; lab cable `enp44s0` 2.5 GbE (192.168.0.160),
  preferred route (metric 100 vs. wifi 600). Albert = 192.168.0.226. Slayer IPv4 unknown
  (Tailscale talks to it over IPv6).
- Albert copy ran via Tailscale at 35 MB/s, < 1 MB/s for tiny MIDI files.
- Samba today: `hosts allow = 127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48`, port 445
  open on `tailscale0` only; `ci/lab-surface.nix` asserts exactly that. This design
  deliberately changes that guarantee.

## Approaches

1. **SMB directly over the LAN** — chosen by owner. Builds on the running shares; many
   PCs at once. Limit: Steam dislikes network drives.
2. iSCSI disk per PC — real local-looking disk, games work; one PC per disk. Later.
3. Both — most work. Later, if games on the lab are wanted.

## Design

- Lab (bandit-nix):
  - Name: avahi publishes `bandit-lab.local` (A record only) on `enp44s0` only, so it resolves
    to 192.168.0.160, never wifi .45 or the tailnet address. Windows 10/11 resolve `.local` via mDNS.
  - Firewall: TCP 445 and UDP 5353 on `enp44s0` and `wlo1` only from the MACs of Slayer
    (bc:fc:e7:06:32:55) and Albert (60:cf:84:cc:7d:2a) (iptables `-m mac` rules in extraCommands,
    not a blanket `allowedTCPPorts`). The MAC is the gate, so IPs may change.
  - Samba `hosts allow` += `192.168.0.0/24` (defense in depth behind the MAC gate).
  - `server smb encrypt = desired`, so Windows 11 encrypts on the LAN (AES-NI, cheap).
  - New share `Daten` → `/srv/daten` (lab NVMe btrfs, 3 TB free), user `sounds` like `Sounds`:
    Windows allows one user per server name (a second fails with error 1219).
  - Update `ci/lab-surface.nix` to assert the new exact allow list, the MAC-gated rules and avahi on the cable only.
- Router: nothing (no DHCP reservation needed, the MAC gate does not depend on IPs).
- Windows: extend `~/cluster/sounds-laufwerk/laufwerk.ps1` to map S:/T:/L: to
  `\\bandit-lab.local\…` (LAN) instead of the Tailscale name, print what the name resolves to;
  run via `pc-admin`.
- Check: robocopy test before/after (1 × 5 GB file, 1 × 10 000 small files), both PCs.

## Left to the builder

Samba tuning knobs beyond encryption (only if the measurement says so); the exact firewall syntax.

## Open (owner)

- Games on the lab: yes/no → decides whether way 2 follows.
