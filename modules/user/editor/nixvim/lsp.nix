{bandit, ...}: {
  # LSP — language servers. Keys are Neovim's defaults (K, grr, gra, [d, ]d) plus gd in keymaps.nix.
  programs.nixvim.plugins.lsp = {
    enable = true;
    servers = {
      nixd = {
        enable = true;
        settings = {
          nixpkgs.expr = "import <nixpkgs> {}";
          options = {
            nixos.expr = "(builtins.getFlake \"${bandit.workstation.repoPath}\").nixosConfigurations.bandit.options";
            home_manager.expr = "(builtins.getFlake \"${bandit.workstation.repoPath}\").nixosConfigurations.bandit.options.home-manager.users.type.getSubOptions {}";
          };
        };
      };
      pyright.enable = true;
      bashls.enable = true;
      lua_ls.enable = true;
      ts_ls.enable = true;
      marksman.enable = true;
    };
  };
}
