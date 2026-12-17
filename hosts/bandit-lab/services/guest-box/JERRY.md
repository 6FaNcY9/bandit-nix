# Jerry's box: the config in plain words

This folder builds Jerry's box on the server `bandit-lab`. It is written in Nix.
You do not need to know Nix: this page says what every part does.
The technical runbook for the owner is `docs/runbooks/guest-box.md`.

## The short version

- Your box is a small **Debian 13** computer inside the server (a container).
- You are **root** inside the box. You can install anything with `apt`.
- You log in with **SSH**, only with your key (no passwords), over **Tailscale**.
- Your files live in **`/data`** (up to 50 GB). Keep everything important there.
- The box has **1 CPU core** and **2 GB RAM**, no swap.
- `/tmp` lives in that RAM and is small (512 MB); put big temporary files in **`/data/tmp`** (`export TMPDIR=/data/tmp`).
- The box can reach the **internet**, but not the home network, not the
  server itself, and not the other guest box.
- The server **logs every program** that runs in the box and sends the owner a
  short report every hour, plus a message on every SSH login.

## What is yours and what is the owner's

| Yours (inside the box) | The owner's (this folder) |
| --- | --- |
| Packages, tools, programs | CPU, RAM, disk limits |
| Everything in `/data` | Network walls, firewall |
| Users and settings inside | Your SSH key, Tailscale login |

The files here only set up the box from the outside. After the first start,
nothing here touches what you install inside.

## Read Nix in 5 rules

1. `name = value;` sets a setting. Example: `memory = "2G";`
2. `{ ... }` is a group of settings. `jerry = { ... };` means "settings for jerry".
3. `[ a b c ]` is a list.
4. `# text` is a comment. The computer ignores it.
5. `"${g.net}.2"` puts a value into a text. If `g.net` is `"10.251.0"`, the
   result is `"10.251.0.2"`. `g` always means "this guest's settings".

## The files

| File | What it does |
| --- | --- |
| `guests.nix` | **Start here.** Your values: name, size, address, SSH key. |
| `default.nix` | Builds the box from those values: limits, network, firewall. |
| `debian-init.sh` | Runs once to create the Debian system (with `debootstrap`). |
| `watch.nix`, `watch.sh` | Sends a message on each SSH login. |
| `report.nix`, `report.sh` | Hourly list of programs that ran in the box. |
| `*-test.nix` | Automatic tests for the files above. |

## guests.nix, line by line (the `jerry = { ... }` part)

| Line | Meaning |
| --- | --- |
| `uid = 524288;` | Inside, you are user 0 (root). On the server this is user 524288 and has no power there. |
| `os = "debian";` | The box runs Debian, not NixOS. |
| `net = "10.251.0";` | Private cable between server and box: server is `10.251.0.1`, box is `10.251.0.2`. |
| `memory = "2G";` | At most 2 GB RAM. If a program uses more, it gets stopped. |
| `key = "ssh-ed25519 ...";` | Your public SSH key. Only this key can log in as root. |
| `hostAccept = [ ... ];` | One port the box may reach on the server: UDP 41641, used by Tailscale for your backups. |

## default.nix, the important parts

Line numbers are from 2026-12-07 and may move a bit.

- **Lines 25-33, network walls.** The box may only go out to the internet.
  Everything to private addresses (home network, other boxes, the server) is
  dropped. IPv6 is off for the box.
- **Lines 97-109, the Debian box settings.**
  `PrivateUsers` = the user number trick from above.
  `ResolvConf = "off"` = the box keeps its own DNS file.
  `Bind = ["/srv/jerry/box:/data" ...]` = the server folder `/srv/jerry/box`
  shows up as `/data` inside your box.
- **Lines 112-153, the start files.** Copied into the box once, at creation:
  - `sshd_config.d/10-guest.conf`: SSH with key only, no passwords.
  - `authorized_keys`: your SSH key.
  - `10-host0.network`: the box address `10.251.0.2`.
  - `resolv.conf`: DNS servers 9.9.9.9 (Quad9) and 1.1.1.1 (Cloudflare).
  - `tailscale-up.service`: joins Tailscale as `tag:jerry-box` at boot,
    retries every 30 s if it fails.

  After that these files are yours. You may change them inside the box.
- **Lines 158-164, limits.** `CPUQuota = "100%"` = 1 CPU core.
  `MemorySwapMax = "0"` = no swap. `TasksMax = 512` = at most 512 programs
  and threads at the same time.
- **Lines 166-176, Tailscale key.** Puts the one-time Tailscale login key
  into the box before it starts. The key itself is encrypted, not in this repo.
- **Lines 179-195, start rules.** The box starts with the server.
  `restartIfChanged = false` = a config update does **not** restart your box.
  `DeviceAllow` = the box only gets the network tunnel device and terminals.
- **Lines 222-227, shared pool.** Both guest boxes together get at most
  2 CPU cores and 6 GB. When the server is busy, its own services go first.

## What you can reach

- The internet.
- Over Tailscale: your box (SSH, port 22), the backup server
  (`100.125.161.81`, port 8000) and ComfyUI (`svc:comfyui`, port 443).
- Your backups go into your own repository on the server. It is
  append-only: you can add backups but not delete old ones.

## Want something changed?

Ask the owner. Things only the owner can change: more RAM, CPU or disk,
another open port, another SSH key, restarting or pausing the box.
