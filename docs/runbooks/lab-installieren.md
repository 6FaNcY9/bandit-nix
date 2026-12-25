# bandit-lab neu installieren

Aus der README hierher verschoben (2026-12-25), unverändert.

## bandit-lab Live ISO Install

> **Note:** the installer scripts live in the gitignored `script/` directory
> (local-only, not published). Copy them from an existing checkout onto the
> live ISO alongside the cloned repo.

From the NixOS live installer, connect to the network, clone this repo, and run:

```bash
git clone https://github.com/6FaNcY9/bandit-nix.git
cd bandit-nix
sudo ./script/install-bandit-lab.sh \
  --root-dev /dev/disk/by-id/<root-partition> \
  --boot-dev /dev/disk/by-id/<efi-partition> \
  --age-key /run/media/nixos/USB/key.txt
```

The installer formats the root partition as BTRFS, creates subvolumes for `/`,
`/home`, `/nix`, `/var/log`, and `/.snapshots`, installs the age key to
`/mnt/var/lib/sops-nix/key.txt`, and runs `nixos-install --flake .#bandit-lab`.

Resume modes exist to recover from network failures without reformatting:

```bash
# Only run install after a previous prepare/format
sudo ./script/install-bandit-lab.sh \
  --root-dev /dev/disk/by-id/<root-partition> \
  --boot-dev /dev/disk/by-id/<efi-partition> \
  --age-key /tmp/sops-age-key.txt \
  --mode install

# Mount existing subvolumes after a reboot
sudo ./script/install-bandit-lab.sh \
  --root-dev /dev/disk/by-id/<root-partition> \
  --boot-dev /dev/disk/by-id/<efi-partition> \
  --age-key /tmp/sops-age-key.txt \
  --mode mount
```

For other hosts, use the generic installer:

```bash
sudo ./script/install-nixos.sh \
  --host <flake-host> \
  --root-dev /dev/disk/by-id/<root-partition> \
  --boot-dev /dev/disk/by-id/<efi-partition> \
  --age-key /path/to/key.txt
```

## Post-Install (bandit-lab)

- Tailscale: `sudo tailscale up`
- Samba password: `sudo smbpasswd -a vino`
- Provision Cloudflare Tunnel credentials in `secrets/lab.yaml` as
  `cloudflare-tunnel-credentials`.
- Rebuild: `sudo nixos-rebuild switch --flake .#bandit-lab`

## WAN Access

`bandit-lab` exposes public HTTP services through Cloudflare Tunnel for:

```text
bandit-lab.mrija.org
*.bandit-lab.mrija.org
```

SSH is reachable over Tailscale only (`ssh bandit-lab`; client config in
`modules/user/ssh.nix`). It is no longer published through the Cloudflare tunnel.

Admin services (Cockpit, Samba) are not port-forwarded. Access them
via SSH/Tailscale tunnels:

```bash
ssh -L 9090:127.0.0.1:9090 vino@bandit-lab.mrija.org
```

Then open `https://127.0.0.1:9090`.

