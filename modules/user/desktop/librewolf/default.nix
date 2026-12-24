# LibreWolf, the daily browser. Profile "default" for vino (prefs in einstellungen.nix, look in
# userchrome.css); profile "agent" is an empty profile an AI agent drives later
# (mozilla/firefox-mcp) via librewolf-agent; profile "hack" for web tests is in hack.nix.
{
  bandit,
  config,
  lib,
  pkgs,
  ...
}: let
  amo = slug: "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
  # Marionette (2828) and the remote agent bind to 127.0.0.1 unless --remote-allow-hosts is given.
  librewolf-agent = pkgs.writeShellScriptBin "librewolf-agent" ''
    exec ${lib.getExe config.programs.librewolf.finalPackage} -P agent --no-remote --marionette --remote-debugging-port 9223 "$@"
  '';
  # Local search page, served by bsearch-web.service below. Hosts without bandit.bsearch.enable
  # keep DuckDuckGo.
  hasBsearch = bandit.bsearch.enable;
  mainEngine =
    if hasBsearch
    then "bsearch"
    else "ddg";
  bsearch = "http://127.0.0.1:8899";
  engine = name: aliases: path: params: {
    inherit name;
    definedAliases = aliases;
    urls = [
      {
        template = "${bsearch}/${path}";
        params = lib.mapAttrsToList lib.nameValuePair ({q = "{searchTerms}";} // params);
      }
    ];
  };
in {
  imports = [./hack.nix];

  programs.librewolf = {
    enable = true;
    # uBlock Origin ships with LibreWolf; these come from AMO on first start.
    # shortcut: unpinned AMO downloads, switch to rycee firefox-addons if a flake input is added.
    policies.ExtensionSettings = {
      "@testpilot-containers" = {
        installation_mode = "normal_installed";
        install_url = amo "multi-account-containers";
      };
      "foxyproxy@eric.h.jung" = {
        installation_mode = "normal_installed";
        install_url = amo "foxyproxy-standard";
      };
    };
    profiles = {
      default = {
        id = 0;
        isDefault = true;
        extensions.force = true; # stylix colorTheme writes extension settings
        settings = import ./einstellungen.nix;
        userChrome = builtins.readFile ./userchrome.css;
        search = {
          force = true; # LibreWolf replaces the symlink on every start
          default = mainEngine;
          privateDefault = mainEngine;
          order = lib.optionals hasBsearch ["bsearch" "bsearch-tief" "bsearch-payload" "bsearch-news" "bsearch-code" "bsearch-akte"] ++ ["ddg"];
          engines =
            lib.optionalAttrs hasBsearch {
              bsearch = engine "bsearch" [] "suche" {};
              bsearch-tief = engine "bsearch tief" ["t"] "tief" {};
              bsearch-payload = engine "bsearch Payloads" ["p"] "tief" {art = "payload";};
              bsearch-news = engine "bsearch News" ["n"] "tief" {art = "news";};
              bsearch-code = engine "bsearch Code" ["c"] "tief" {art = "code";};
              bsearch-akte = engine "bsearch Akte" ["a"] "tief" {art = "akte";};
            }
            // {ddg.metaData.alias = "d";};
        };
      };
      agent = {
        id = 1;
        isDefault = false;
      };
    };
  };

  stylix.targets.librewolf.profileNames = ["default"];

  home.packages = [librewolf-agent];

  # The search page. The program is a hand-made link into the bandit-search worktree (like
  # ~/.local/bin/bsearch); without the link the unit is skipped. That worktree is locked with
  # `git worktree lock`, so `wt sweep` keeps it.
  systemd.user.services.bsearch-web = lib.mkIf hasBsearch {
    Unit = {
      Description = "bsearch search page on 127.0.0.1:8899";
      ConditionPathExists = "%h/.local/bin/bsearch-web";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
      StartLimitIntervalSec = 300;
      StartLimitBurst = 5;
    };
    Service = {
      ExecStart = "%h/.local/bin/bsearch-web";
      # ssh reaches bandit-lab, pdftotext (poppler-utils) reads PDF hits.
      Environment = ["PATH=${lib.makeBinPath [pkgs.python3 pkgs.openssh pkgs.poppler-utils pkgs.coreutils]}"];
      Restart = "on-failure";
      RestartSec = 5;
      UMask = "0077";
      # Only options without a user namespace: ProtectSystem, PrivateTmp and the like make ssh
      # reject the store-owned ~/.ssh/config ("Bad owner or permissions").
      NoNewPrivileges = true;
      LockPersonality = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK"];
      SystemCallArchitectures = "native";
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  xdg.desktopEntries.librewolf-agent = {
    name = "LibreWolf (Agent)";
    comment = "LibreWolf-Profil für KI-Agenten, Steuerung nur über localhost";
    exec = "${librewolf-agent}/bin/librewolf-agent";
    icon = "librewolf";
    terminal = false;
    categories = ["Network" "WebBrowser"];
  };
}
