{pkgs, ...}: let
  signingKey = "4D8770567A65FE1369E2BCC1611871842A8C1619";
in {
  programs = {
    gh = {
      enable = true;
      gitCredentialHelper.enable = true;
      settings = {
        git_protocol = "ssh";
        prompt = "enabled";
      };
    };

    delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        navigate = true;
        side-by-side = true;
        line-numbers = true;
        # The 16 terminal colours: follows every palette, also in open windows.
        syntax-theme = "ansi";
      };
    };

    git = {
      enable = true;

      settings = {
        user = {
          name = "6FaNcY9";
          email = "29282675+6FaNcY9@users.noreply.github.com";
        };

        alias = {
          st = "status -sb";
          lg = "log --oneline --graph --decorate";
          undo = "reset --soft HEAD~1";
          wip = "commit -m 'wip'";
        };

        init.defaultBranch = "main";
        pull.rebase = true;
        push.autoSetupRemote = true;
        merge.conflictstyle = "diff3";
        rerere.enabled = true;
        core = {
          autocrlf = "input";
          editor = "nvim";
        };

        commit.gpgsign = true;
        user.signingkey = signingKey;
      };
    };
  };

  services.gpg-agent = {
    enable = true;
    enableSshSupport = false;
    pinentry.package = pkgs.pinentry-gnome3;
    # 8 h (owner's choice, 2026-10-08): unlock once a day, commits are signed
    # all day. Was 1 h / 4 h.
    defaultCacheTtl = 28800;
    maxCacheTtl = 28800;
  };
}
