# bandit-pi: Tailscale + sops-nix

Goal: the Pi (Raspberry Pi 3 Model B, `hosts/bandit-pi`, LAN 192.168.0.167) joins the tailnet
without any manual login and gets its secrets through sops-nix, like the lab.

## Decisions

- **Age key = the Pi's SSH host key.** `sops.age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"]`.
  Nothing has to be copied onto the card (the lab instead uses `/var/lib/sops-nix/key.txt`,
  `modules/system/sops.nix`; that module is deliberately not imported on the Pi).
  Recipient `host_bandit_pi = age1g2y8hlyrru8we7kmysl0jasq9mdp6he4ufd20cy0gyyttz9ujdgqwtaf9f`
  was derived with `ssh-to-age` from the host key the Pi serves on 2026-12-14.
  If the card is ever re-flashed, the host key changes: derive the recipient again and
  `sops updatekeys secrets/pi.yaml`.
- **Own file `secrets/pi.yaml`** (`user` + `host_bandit_pi`), per docs/runbooks/sops-split.md;
  the Pi never sees lab or laptop secrets.
- **Tailscale auth key from sops** (`services.tailscale.authKeyFile`), used once at first login;
  tailscaled then keeps its state in `/var/lib/tailscale`.
- **Tailscale is always on; the secret is optional.** First login with `sudo tailscale up` and the
  printed URL (approved in the admin console). Only the auth key and sops are gated by
  `builtins.pathExists ../../secrets/pi.yaml`, for an unattended login after a re-flash.
- SSH stays open on the LAN for now. Locking sshd to `tailscale0` (like the lab,
  `modules/server/default.nix`) is a later step, once Tailscale has been seen running.

## Steps for the owner (laptop, needs your age key)

1. Tailscale admin console → Settings → Keys → *Generate auth key*: one-off, pre-approved,
   optionally tag `tag:server`. Copy it.
2. In the repo: `sops secrets/pi.yaml`, enter `tailscale-authkey: <key>`, save.
   (`.sops.yaml` already encrypts `secrets/pi.yaml` to `user` + `host_bandit_pi`.)
3. Commit the encrypted file, ship branch `pi-tailscale` with `tools/ship-claude`.
4. Deploy to the Pi like `~/liefern-pi-slim.sh` (build on the lab, `nix copy --no-check-sigs`,
   `switch-to-configuration switch`).

## Checks

| Step | Check | Result |
| --- | --- | --- |
| Without `secrets/pi.yaml` | `nix eval` Pi drvPath; `services.tailscale.enable` | evaluates, `false` |
| Lab untouched | `nix eval` lab drvPath | unchanged (`8sknj2wd…`) |
| With a plaintext placeholder `secrets/pi.yaml` (never committed) + `sops.validateSopsFiles = false` | eval + aarch64 build on the lab | `true`, secret path `/run/secrets/tailscale-authkey`, built, closure 1139 MB (was 1024 MB) |
| After deploy | `ssh vino@192.168.0.167 tailscale status`; `systemctl status sops-install-secrets tailscaled-autoconnect` | open |

## Recovery

- Wrong or expired auth key: tailscaled stays logged out, LAN SSH still works; fix the value
  with `sops secrets/pi.yaml` and redeploy.
- sops cannot decrypt (host key changed): activation logs the error, Tailscale stays down,
  the rest of the Pi boots. Re-derive the recipient (see above).
