# dsh (DeepSeek Harness)

`pkgs/dsh` packages the unmodified npm release and runs it on the official Node
binary, because its addon loader rejects Node builds from nixpkgs.

| Device | Installed by | API key |
| --- | --- | --- |
| bandit, bandit-lab | `modules/system/cli-tools.nix` | sops secret `deepseek_api_key` |
| pong | `hosts/pong/home.nix` | enter it once in the dsh settings (not in `secrets/pong.yaml`) |

The wrapper exports `DEEPSEEK_API_KEY` from `/run/secrets/deepseek_api_key` when the
variable is unset. A key saved in the dsh settings wins over it.
Usage telemetry is off by default; `DSH_TELEMETRY_MODE` in the environment overrides that.

Profiles, plugins and sessions stay in `~/.dsh` on each device; Nix does not manage them.
Plugins that patch the dsh installation cannot work here: the Nix store is read-only.

## Use

- `dsh web`: browser UI on `127.0.0.1`
- `dsh headless "task"`: one task, prints the answer (costs API credit)

## Laptop: retire the npm install

`~/.local/share/npm-global/bin` comes first in `PATH`, so an npm-installed dsh hides this
one. After the switch: `npm uninstall -g @deepseek-ai/dsh`, then `whence -a dsh` must show
only the Nix path.

## Update

Change the version in `pkgs/dsh/package.json`, then in `pkgs/dsh`:

```bash
npm install --package-lock-only --ignore-scripts
nix shell nixpkgs#prefetch-npm-deps -c prefetch-npm-deps package-lock.json
```

Put the printed hash into `npmDepsHash` and build. When the new version needs another Node
release, change `nodeVersion` and both hashes from its `SHASUMS256.txt`.
