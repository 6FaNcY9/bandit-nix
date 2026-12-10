# labdash: read-only terminal dashboard for the lab (Python + Textual), copied from ~/src/labdash.
# Use from the laptop: `ssh -t bandit-lab labdash`. No service, nothing restarts.
# services.labdash.console (labdash on the physical screen via kmscon) stays OFF: untested on the real
# screen, and it would show IPs, service names and logs to anyone at the machine.
{pkgs, ...}: {
  imports = [./module.nix];
  services.labdash = {
    enable = true;
    package = pkgs.python3Packages.callPackage ./package.nix {};
  };
}
