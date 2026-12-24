# DeepSeek Harness for bandit and bandit-lab (docs/runbooks/dsh.md). Not in cli-tools.nix:
# the closure is 1.3 GB and bandit-linux imports that file.
{pkgs, ...}: {
  environment.systemPackages = [(pkgs.callPackage ../../pkgs/dsh {})];
}
