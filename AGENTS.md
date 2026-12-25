# bandit-nix — Agent Guide

NixOS flake for `bandit` (Framework 13 AMD laptop) and `bandit-lab` (headless server), with Home Manager for `vino`.

## Working approach

- Inspect the current diff and relevant code before editing. Preserve unrelated user changes and keep the patch scoped to the requested task.
- Treat `flake.lock`, imported modules, and current host observations as evidence of versions and deployed state. Documentation can be stale; reconcile relevant conflicts without auditing the whole repository.
- Use `rg` and targeted reads. Read a referenced runbook only when its subject is relevant. Reuse evidence already gathered; repeat a check when inputs changed or a concrete uncertainty remains.
- Make routine, reversible implementation decisions autonomously. Respect the user's inspection-only, propose-first, no-restart, or no-deploy boundaries. Ask only for missing information or authority that materially blocks the next action.
- Finish with a concise summary of changes, checks and their outcomes, and any remaining blocker. Distinguish evaluated, built, activated, and runtime-verified results.

## Branches and worktrees

- Start every branch with `wt new <name>` (`tools/wt`, on the laptop's PATH as `wt`; it works in any repo). It creates the branch from `origin/main` in `<repo>/.worktrees/<name>` and prints the path. Work there and leave the main checkout alone.
- Worktrees live only under `.worktrees/` (gitignored; `wt new` adds the rule to `.git/info/exclude` where a repo lacks it), never next to the repo in `~/src`: one directory per repo.
- Shipped branches are swept automatically: `tools/ship-claude --deploy` runs `wt sweep --apply` after the push. A branch goes with its worktree once nothing of its own is left (ancestor of `origin/main`, or every commit patch-equal on it). Kept: branches with own commits, branches that never got a commit, worktrees with uncommitted or untracked files, and worktrees a running process stands in. Ignored files in a removed worktree go with it.
- By hand: `wt list` shows every branch with its state, `wt sweep` what would go, `wt sweep --apply` removes it.
- The tip of every removed branch stays as the local ref `refs/archive/<date>/<branch>`; `wt restore <name>` brings the branch back.

## Agent routing

- Routing is automatic: the main agent picks the cheapest capable route without the user naming a role. Follow the role definitions configured for the tool in use (Codex: `codex-usage-routes`; Claude Code: subagents). Consult them once when routing is needed; do not assume model names, prices, or capabilities from this file.
- The main agent handles small, bounded tasks directly, including targeted inspection, straightforward edits, documentation, and checks.
- Use `scout` for substantial exploration that benefits from a separate context. Use `worker` for a bounded implementation task when delegation is expected to reduce total effort. Do not require a scout-to-worker handoff for every edit.
- Use `architect` for a specific difficult design, security, migration, or debugging decision when cheaper investigation is insufficient. For a high-impact design decision, obtain that guidance before attempting a risky implementation.
- Delegate only when the expected benefit justifies startup, context, and coordination costs. A delegated agent starts cold and re-reads context, so one delegation can cost as much as a long session: do small and medium changes inline, run at most one delegated writer at a time, and tell the owner before starting one. Give writers distinct ownership. Never perform the same investigation in both parent and child.
- Give each delegated task its goal, relevant paths/evidence, scope, and expected output. Request concise findings with file references, decisions, checks, and blockers. Reuse an existing agent when its context remains relevant.
- If a configured role is unavailable, use an available capable route and briefly report any material limitation. Routing does not expand permissions.

## Repository entry points

| Concern | Start here |
| --- | --- |
| Inputs, outputs, formatter | `flake.nix`, `flake.lock` |
| Shared paths, username, theme, unfree policy | `lib/repository.nix` |
| Host configuration and hardware | `hosts/<host>/default.nix`, `hosts/<host>/hardware.nix` |
| Shared options (`options.bandit.*`, defaults from `lib/repository.nix`) | `modules/options.nix` |
| Laptop system modules | `modules/system/`, `modules/desktop/` |
| Headless server base | `modules/server/` (shares `modules/system/` base files with the laptop) |
| Podman, quadlet-nix and their hardening defaults | `modules/server/containers.nix`; checks `ci/lab-containers.nix`, `ci/lab-vm.nix` |
| Server services and assets | `hosts/bandit-lab/services/<name>/`; containers are quadlet units (pods `monitoring`, `aiia`; `mrija-archive`, `vaultwarden`) on the podman `proxy` network (Minecraft, mcbots, comfyui and ARTEX still run under Docker via `oci-containers`/compose), each published on a `127.0.0.1` port that Traefik routes through its file provider (no container socket) |
| Minecraft server, bots, Andy, gaming PCs | the flake input `bandit-craft` ([github:6FaNcY9/bandit-craft](https://github.com/6FaNcY9/bandit-craft), split out 2026-10-12): its modules are imported in `hosts/bandit-lab/default.nix`; the contract checks `ci/lab-minecraft.nix`, `ci/lab-mcbots.nix` stay here |
| User environment | `modules/user/` (`desktop/`, `terminal/`, `editor/`) |
| Secrets wiring and encrypted data | `modules/system/sops.nix`, `.sops.yaml`, `secrets/` |
| Checks and CI | `ci/`, `.github/workflows/` |
| Operational procedures | `docs/runbooks/`; security roadmap: `docs/SECURITY-PLAN.md`; operator helpers: `tools/` |

Follow imports to establish what is active; a directory's presence does not mean its service is deployed.

## Nix conventions and project constraints

- Use the repository's pinned Alejandra formatter. Format changed Nix files; avoid unrelated repository-wide formatting.
- Opt-in pre-commit check (`alejandra --check`, `statix check` on staged `*.nix`): `git config core.hooksPath .githooks`; self-check `.githooks/pre-commit.test.sh`.
- Extend the existing owning module. Keep `flake.nix` focused on host roots/aggregators and check definitions; avoid adding leaf configuration there.
- Reuse `lib/repository.nix` constants. Keep unfree packages scoped through `allowUnfreePredicate`; do not enable unfree packages globally.
- Preserve existing `system.stateVersion` and `home.stateVersion` unless an explicitly scoped migration requires changes. These values are not the installed NixOS release.
- nixvim follows the system nixpkgs (one nixpkgs in the lock). If a nixpkgs bump breaks nixvim, drop its `follows` again instead of patching around it. Do not change `flake.lock` during unrelated work.
- Edit declarative sources rather than generated files under `/etc` or `~/.config`.
- Hyprland is owned by the system module; Home Manager configuration under `modules/user/desktop/hyprland/` uses native Lua and structured bindings/rules. Preserve its `package = null` and `portalPackage = null` arrangement. Check local examples before editing.
- Preserve explicit Stylix target ownership; hand-maintained Hyprland, Rofi, and Mako settings must not gain conflicting generated settings.
- Keep PipeWire properties that require dotted names as literal keys (for example, `"default.clock.rate"`).
- bandit-lab opens firewall ports on `tailscale0` only. Docker-published container ports bypass the NixOS firewall, so every `ports` entry must bind `127.0.0.1` or the tailnet address (`repoConfig.lab.tailscaleIp`); the `lab-surface` flake check enforces it. Quadlet `publishPorts` are checked like Docker ports.
- Container privilege and deployment models differ between hosts. Inspect the affected host's modules before changing them. Quadlet containers: an image loaded by hand with `podman load` must match the unit's `image` name exactly (an unqualified Docker tag loads as `docker.io/library/<name>`; re-tag it), and `notify = "healthy"` needs an explicit `healthCmd` because Podman drops the HEALTHCHECK of OCI images.

## Verification

Select checks based on the changed behavior and affected outputs. Preserve required CI gates; avoid repeating successful checks against unchanged inputs.

- Documentation-only changes: review accuracy, paths, examples, and the diff. Run relevant documentation checks if defined; a full Nix build is unnecessary unless executable/configuration content changed.
- Nix changes: format changed files and evaluate the affected configuration. Run relevant repository or service tests. Build the checks that cover the change one by one (`ci/`, names in `flake.nix`), never the full `nix flake check` on the laptop; report any skipped or blocked checks.
- Before deployment: build the affected output and follow its deployment/health procedure. Evaluation or a dry run alone does not establish runtime correctness.

Run from the repository root:

```bash
# Format only the changed Nix files (substitute actual paths)
nix fmt -- path/to/changed.nix

# One check; the full `nix flake check` runs out of memory on the laptop, CI builds the checks one by one
nix build .#checks.x86_64-linux.<name> --no-link --no-update-lock-file

# A restructuring must not change what gets built: compares two commits host by host (evaluates only, one at a time)
tools/gleich origin/main

# Evaluate and preview the affected host's build plan; substitute the host
nix build .#nixosConfigurations.bandit-lab.config.system.build.toplevel --dry-run --no-update-lock-file

# Build without activating
nix build .#nixosConfigurations.bandit-lab.config.system.build.toplevel --no-link --no-update-lock-file
```

Inspect `flake.nix` for targeted checks and the `bandit-ci` configuration when host keys are unavailable. Diagnose SOPS errors from the actual message; do not assume every failure means a missing age key.

## Secrets and host operations

- Never commit or print plaintext credentials, decrypted secret files, private keys, or secret-bearing environment dumps. Use SOPS and existing secret delivery mechanisms; redact diagnostic output.
- Changes to `.sops.yaml` recipients require a recovery and re-encryption plan. Preserve host key provisioning and secret permissions.
- Confirm the target host before activation. `nixos-rebuild test` also changes the running system; it is not a read-only test.
- Respect deployment authority already granted by the task. A code edit alone does not authorize a restart, activation, disk operation, or service removal.
- `lab-update-apply.timer` is enabled: a signed fast-forward push to `main` is deployed to bandit-lab within about an hour, so pushing to `main` is deploying. The owner can deploy at once from the laptop with `lab-apply` instead of waiting for the timer. Build the committed revision (`nix build "git+file://$PWD?rev=<sha>#nixosConfigurations.bandit-lab.config.system.build.toplevel"`) before pushing, so uncommitted work in the tree cannot hide a broken commit. A no-deploy boundary includes pushing. Changes that restart `docker-minecraft` disconnect players and orphan Jarvis NPCs; prefer pushing those when nobody is online.
- `lab-update apply` deploys fast-forwards only: a signed but older commit or rewritten history is refused (see `docs/runbooks/bandit-lab-updates.md`). `--allow-non-ff` is a manual override for a reviewed rewrite and must never appear in a systemd unit; the `lab-update` flake check enforces that.
- Inspecting bandit-lab from the laptop: `ssh -o BatchMode=yes bandit-lab '<cmd>'` works without a password, so read-only checks (`systemctl status`, `journalctl`, `docker ps`, `ls`) need no owner. `sudo` on the lab asks for the owner's password: hand root commands to the owner as short single lines (long pasted lines break in zsh), each labelled with the host it runs on: the laptop and the lab prompts look alike. The lab has no working checkout of this repo or bandit-craft (`/etc/nixos/bandit-nix` is the root-owned lab-update anchor: read it, never edit it) and no `python3`; copy a needed script over with `scp` and use `nix shell nixpkgs#<pkg> -c ...` for missing tools. Changes on the lab still go through the signed deploy, never by hand.
- Preserve remote access, application data, volumes, and rollback options during host/service changes. Use the affected service's runbook and health checks; verify affected services after activation (`bandit-health` or `bandit-lab-health`, as appropriate).
- For Cloudflare routing, read `docs/runbooks/cloudflare-access.md`; reconcile remote configuration with the repository mirror.
- For encryption, installation, or recovery, read the relevant runbook and verify the actual disks/layout. Start with `docs/runbooks/bandit-luks-in-place.md` for laptop encryption. Never infer disk targets or migration status from historical notes.

## External research

Use local code and pinned inputs for repository facts. When external evidence is needed, prefer Firecrawl and primary/official sources. If Firecrawl is unavailable or cannot retrieve the needed source, use another available provider. Honor explicit user provider preferences. Keep research bounded to the unresolved question and distinguish upstream guidance from the version actually pinned here.
