# LibreWolf next to Firefox. Profile "default" for vino; profile "agent" is an empty
# profile an AI agent drives later (mozilla/firefox-mcp) via librewolf-agent.
{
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
in {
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
        settings = {
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "browser.compactmode.show" = true;
          "browser.uidensity" = 1;
          "network.trr.mode" = 5; # disable built-in DoH; use system resolver (enforces our DoT policy)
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

  xdg.desktopEntries.librewolf-agent = {
    name = "LibreWolf (Agent)";
    comment = "LibreWolf-Profil für KI-Agenten, Steuerung nur über localhost";
    exec = "${librewolf-agent}/bin/librewolf-agent";
    icon = "librewolf";
    terminal = false;
    categories = ["Network" "WebBrowser"];
  };
}
