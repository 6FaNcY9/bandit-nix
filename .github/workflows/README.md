# GitHub Actions Workflows

This directory contains automated workflows for testing and validating the NixOS configuration.

## Test NixOS Configuration (`test-nixos-config.yml`)

**Triggers:** Push to main/master, Pull Requests, Manual dispatch, Weekly schedule (Monday 6am UTC)

### Jobs

- **lint-commits**: Enforces conventional commit messages on PRs.
- **label-pr**: Auto-labels PRs by changed files.
- **build**: Builds every flake check except the ones that evaluate `bandit-lab` (it imports the private input `bandit-cluster`, which CI cannot fetch; run those with `nix flake check` on the laptop) and dry-run-evaluates the `bandit-ci` system closure.
- **build-vm**: Builds a QEMU VM of `bandit-ci` and runs a 90-second boot smoke test.
- **update-flake**: Manually triggered; updates `flake.lock` (all inputs but the private `bandit-cluster`) and opens a PR.

**build-vm** also runs the vulnix CVE scan over the `bandit-ci` closure (allowlist: `ci/vulnix-whitelist.toml`).

## Local Testing

Run these from the repository root in a Nix-enabled environment:

```bash
nix flake check --no-update-lock-file
nix run nixpkgs#alejandra -- --check .
nix run nixpkgs#deadnix -- --fail .
nix run nixpkgs#statix -- check .
nix build .#nixosConfigurations.bandit.config.system.build.toplevel --print-build-logs --no-update-lock-file --fallback
nix build .#nixosConfigurations.bandit.config.system.build.vm --print-build-logs --no-update-lock-file --fallback
```
