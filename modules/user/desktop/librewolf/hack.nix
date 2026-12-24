# LibreWolf profile "hack" for authorized web tests: every request goes through the intercepting
# proxy on 127.0.0.1:8080 (Burp, Caido, mitmproxy) or nowhere. Start it with hack-browser.
# Policies would reach every profile, so everything here goes through the profile only.
{
  bandit,
  config,
  lib,
  pkgs,
  ...
}: let
  # home-manager links share/mozilla/extensions/{firefox}/<id>.xpi into the profile.
  addon = id: xpi:
    pkgs.runCommand "librewolf-hack-${lib.strings.sanitizeDerivationName id}" {} ''
      install -Dm444 ${xpi} "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/${id}.xpi"
    '';
  # Own extension, plain files; bandit-hack/werkzeuge.js explains how to add a tool.
  bandit-hack = pkgs.runCommand "bandit-hack.xpi" {nativeBuildInputs = [pkgs.zip];} ''
    cp -r ${./bandit-hack} src
    chmod -R u+w src
    cd src
    rm ./*.test.mjs
    find . -exec touch -d 1980-01-01T00:00:00Z {} +
    find . -type f | LC_ALL=C sort | TZ=UTC zip -X "$out" -@
  '';

  hack-browser = pkgs.writeShellApplication {
    name = "hack-browser";
    runtimeInputs = [config.programs.librewolf.finalPackage pkgs.coreutils pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.libnotify pkgs.nss.tools pkgs.openssl];
    text = ''
      profil="$HOME/${config.programs.librewolf.profilesPath}/${config.programs.librewolf.profiles.hack.path}"
      ${builtins.readFile ./hack-browser.sh}
    '';
  };
in {
  config = lib.mkIf bandit.hackBrowser.enable {
    programs.librewolf.profiles.hack = {
      id = 2;
      isDefault = false;
      settings = import ./hack-einstellungen.nix;
      userChrome = builtins.readFile ./hack-userchrome.css;
      # Same search as the daily profile; it is plain http on localhost, so it works through the proxy too.
      search = {
        inherit (config.programs.librewolf.profiles.default.search) force default privateDefault order engines;
      };
      extensions.packages = [
        (addon "bandit-hack@bandit" bandit-hack)
        # User-Agent Switcher and Manager 0.7.3 (MPL-2.0)
        (addon "{a6c4a591-f1b2-4f03-b3ff-767e5bedf4e7}" (pkgs.fetchurl {
          url = "https://addons.mozilla.org/firefox/downloads/file/5275336/user_agent_string_switcher-0.7.3.xpi";
          hash = "sha256-srz8mnVCMaGsL971RSEnqMPqd08vP6XCK45IWyUAnFw=";
        }))
        # retire.js 3.1.1 (Apache-2.0). Reads the page's scripts a second time and loads its database
        # once a day from raw.githubusercontent.com, both through the proxy.
        (addon "@retire.js" (pkgs.fetchurl {
          url = "https://addons.mozilla.org/firefox/downloads/file/5201288/retire_js-3.1.1.xpi";
          hash = "sha256-YxlANImHKjKXVwF63Z3aq8Dmax3LhYPkX8Yg2UCFbc0=";
        }))
      ];
    };

    home.packages = [hack-browser];

    xdg.desktopEntries.librewolf-hack = {
      name = "LibreWolf (Hack)";
      comment = "Browser für Web-Tests, alles läuft über den Proxy 127.0.0.1:8080";
      exec = "${lib.getExe hack-browser} %U";
      icon = "librewolf";
      terminal = false;
      categories = ["Network" "WebBrowser"];
    };
  };
}
