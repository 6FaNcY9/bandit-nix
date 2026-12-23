{
  config,
  pkgs,
  ...
}: {
  programs.npm = {
    enable = true;
    package = pkgs.nodejs;
    settings = {
      prefix = "${config.xdg.dataHome}/npm-global";
      cache = "${config.xdg.cacheHome}/npm";
    };
  };

  home.packages = [
    pkgs.bun # required by claude-mem worker runtime
    pkgs.unzip # required by bun installer scripts
    pkgs.pnpm
    pkgs.biome
  ];

  # pnpm's own installer (get.pnpm.io) appends a PATH block to .zshrc, which
  # Home Manager owns and replaces on the next switch. Own the entry here so it
  # survives. sessionPath comes before the profile, so a standalone pnpm wins;
  # pkgs.pnpm above stays as the fallback on hosts without one.
  home.sessionVariables.PNPM_HOME = "${config.xdg.dataHome}/pnpm";

  home.sessionPath = [
    # Make npm-global bins (e.g. from npm install -g) available in PATH
    "${config.xdg.dataHome}/npm-global/bin"
    "${config.xdg.dataHome}/pnpm/bin"
  ];
}
