# The repository's shell and Python test scripts as flake checks, so a stale test
# fails `nix flake check`. Each test runs on a writable copy of its directory;
# `/usr/bin/env` (absent in the build sandbox) is rewritten to coreutils' env in
# every copied file, which also covers the stub scripts the tests write at runtime.
{
  pkgs,
  hyprCockpit,
  cockpit,
  # hmScript <name>: the laptop's built ~/.local/bin/<name> (a home.file text).
  hmScript,
  # the laptop's built tmux.conf
  tmuxConf,
}: let
  env = "${pkgs.coreutils}/bin/env";
  tools = with pkgs; [bash coreutils findutils gnugrep gnused gawk diffutils procps util-linux jq git python3];
  # scriptTest <name> <dir> <command run inside the copy> [extra inputs]
  scriptTest = name: dir: cmd: extra:
    pkgs.runCommand "test-${name}" {nativeBuildInputs = extra ++ tools;} ''
      cp -r ${dir} src
      chmod -R u+w src
      find src -type f -exec sed -i 's|/usr/bin/env|${env}|g' {} +
      # C.UTF-8: tests count characters such as … by string length.
      export HOME=$TMPDIR LC_ALL=C.UTF-8
      cd src
      ${cmd}
      touch "$out"
    '';
  services = ../hosts/bandit-lab/services;
  # builtTest <name> [extra inputs]: tools/<name>.test.sh against the built home.file script.
  builtTest = name:
    scriptTest name ../tools ''
      cp ${hmScript name} ${name}
      chmod u+w ${name}
      sed -i 's|/usr/bin/env|${env}|' ${name}
      bash ${name}.test.sh ${name}
    '';
in {
  test-ship-claude = scriptTest "ship-claude" ../tools "CI_WORKFLOW=${../.github/workflows/test-nixos-config.yml} FLAKE_NIX=${../flake.nix} bash ship-claude.test.sh" [];
  test-memory-save = scriptTest "memory-save" ../tools "bash memory-save.test.sh" [];
  test-bm = scriptTest "bm" ../tools "bash bm.test.sh" [];
  # The lab side of the hand-over (pause.sh) and the image digest come from services/memory.
  test-gedaechtnis = scriptTest "gedaechtnis" ../tools ''
    cp ${services + "/memory"}/{pause.sh,default.nix} .
    bash gedaechtnis.test.sh "$PWD"
  '' [pkgs.gnutar];
  # Only the stubs; the root test on image files (uebergangsplatte.pc-test.sh) is run by hand on the PC.
  test-uebergangsplatte = scriptTest "uebergangsplatte" ../tools "bash uebergangsplatte.test.sh" [];
  test-firma = scriptTest "firma" (services + "/firma") "python3 -B tests/test_firma.py" [pkgs.typst];
  test-dns-guard = scriptTest "dns-guard" ../tools "bash dns-guard.test.sh" [];
  # The build log may be a terminal; lage colours a terminal, and the test expects plain stdout.
  test-lage = scriptTest "lage" ../tools "bash lage.test.sh >../lage.out; cat ../lage.out" [pkgs.tmux];
  test-liefern = scriptTest "liefern" ../tools "bash liefern.test.sh" [];
  test-aufraeumen = scriptTest "aufraeumen" ../tools "bash aufraeumen.test.sh" [];
  test-arbeit = scriptTest "arbeit" ../tools "${pkgs.runtimeShell} arbeit.test.sh" [pkgs.fzf pkgs.tmux];
  test-arbeit-messen = scriptTest "arbeit-messen" ../tools "python3 arbeit-messen.test.py" [];
  test-tmux-conf = scriptTest "tmux-conf" ../tools "bash tmux-conf.test.sh ${../modules/shared/tmux.conf}" [pkgs.tmux];
  test-gleich = scriptTest "gleich" ../tools "bash gleich.test.sh" [];
  test-tmux-leiste = scriptTest "tmux-leiste" ../tools "bash tmux-leiste.test.sh ${tmuxConf}" [pkgs.tmux];
  test-wie = scriptTest "wie" ../tools "bash wie.test.sh" [];
  test-los = scriptTest "los" ../tools "bash los.test.sh" [];
  test-tafel = scriptTest "tafel" ../tools "bash tafel.test.sh" [pkgs.fzf pkgs.tmux pkgs.less];
  test-zsh-compinit = scriptTest "zsh-compinit" ../modules/user/terminal "bash zsh-compinit.test.sh" [pkgs.zsh];
  test-farbe = scriptTest "farbe" ../tools "bash farbe.test.sh" [];
  test-palette = scriptTest "palette" ../tools "bash palette.test.sh" [];
  test-kdeconnect-bild = scriptTest "kdeconnect-bild" ../tools "bash kdeconnect-bild.test.sh" [];
  test-launcher = scriptTest "launcher" ../tools "bash launcher.test.sh" [];
  test-waybar = scriptTest "waybar" ../tools "bash waybar.test.sh" [];
  # The desktop bar: data scripts, its logic in node, qmllint over the QML (tools/desktop-probe runs it for real).
  test-leiste =
    scriptTest "leiste" (pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [../modules/user/desktop/leiste ../tools/leiste.test.sh ../modules/user/desktop/hyprland/kacheln.lua ../tools/leiste-arbeit.sh ../tools/leiste-los.sh ../tools/leiste-netz.sh ../tools/leiste-ports.py ../tools/leiste-ports.test.sh ../tools/leiste-ruhe.sh ../tools/leiste-vpn.sh ../tools/leiste-warnungen.sh ../tools/leiste-zu.sh];
    }) ''
      bash tools/leiste.test.sh
      bash tools/leiste-ports.test.sh
      cd modules/user/desktop/leiste
      node --test logik.test.js
      # Quickshell finds its singletons by itself; qmllint needs them listed, and the files with full path.
      printf 'singleton %s 1.0 %s.qml\n' Daten Daten Funk Funk Konfig Konfig Meldungen Meldungen Programme Programme >qmldir
      qmllint --max-warnings 0 -I ${pkgs.quickshell}/lib/qt-6/qml -I ${pkgs.qt6.qtdeclarative}/lib/qt-6/qml "$PWD"/*.qml
    '' [pkgs.nodejs pkgs.python3 pkgs.qt6.qtdeclarative pkgs.git];
  test-bnet = scriptTest "bnet" ../tools/bnet "sh test_bnet.sh" [];
  test-auslagern = scriptTest "auslagern" ../tools/auslagern "sh test_auslagern.sh" [pkgs.gnutar];
  test-auslagern-gate = scriptTest "auslagern-gate" ../tools/auslagern "sh test_gate.sh" [pkgs.gnutar pkgs.gzip pkgs.powershell];
  # hypr-cockpit is a home.file text; the test takes the built script.
  test-hypr-cockpit = scriptTest "hypr-cockpit" ../tools ''
    cp ${hyprCockpit} hypr-cockpit
    chmod u+w hypr-cockpit
    sed -i 's|/usr/bin/env|${env}|' hypr-cockpit
    bash hypr-cockpit.test.sh hypr-cockpit
  '' [];
  # cockpit too; a real tmux on a private socket dir, stubs for the rest.
  test-cockpit = scriptTest "cockpit" ../tools ''
    cp ${cockpit} cockpit
    chmod u+w cockpit
    sed -i 's|/usr/bin/env|${env}|' cockpit
    bash cockpit.test.sh cockpit
  '' [pkgs.tmux];
  test-netwatch = scriptTest "netwatch" (services + "/monitoring") "bash netwatch.test.sh" [];
  test-aiia-stats = scriptTest "aiia-stats" (services + "/aiia-create") "bash stats.test.sh" [pkgs.redis pkgs.curl];
  test-aiia-deploy-gate = scriptTest "aiia-deploy-gate" (services + "/aiia-create") "bash deploy-gate.test.sh" [];
  test-aiia-deploy-root = scriptTest "aiia-deploy-root" (services + "/aiia-create") "bash deploy-root.test.sh" [];
  test-memory-mirror = scriptTest "memory-mirror" (services + "/memory") "bash mirror.test.sh" [];
  test-memory-summarise = scriptTest "memory-summarise" (services + "/memory") "bash summarise.test.sh && python3 vorschlaege.test.py" [pkgs.jq pkgs.python3];
  test-lagebericht = scriptTest "lagebericht" (services + "/lagebericht") "python3 -c 'import lagebericht; lagebericht.selftest()'" [];
  test-schlange = scriptTest "schlange" (services + "/schlange") "bash schlange.test.sh" [];
  test-memory-index = scriptTest "memory-index" (services + "/memory") "bash index.test.sh" [];
  test-memory-ui = scriptTest "memory-ui" (services + "/memory/ui") "for f in *.test.js; do node --test \"$f\"; done" [pkgs.nodejs];
  test-bandit-hack = scriptTest "bandit-hack" ../modules/user/desktop/librewolf/bandit-hack "node --test werkzeuge.test.mjs" [pkgs.nodejs];
  test-hack-browser = scriptTest "hack-browser" ../modules/user/desktop/librewolf "bash hack-browser.test.sh" [pkgs.nss.tools pkgs.openssl];
  test-bnet-router = scriptTest "bnet-router" (services + "/bnet") "python3 -m pytest -q test_router.py" [(pkgs.python3.withPackages (ps: [ps.pytest]))];
  test-pong-api = scriptTest "pong-api" ../hosts/pong/api "python3 -I -m unittest discover -s ." [];
  # pkt runs its unittest suite in checkPhase.
  test-pkt = pkgs.callPackage ../pkgs/pkt {};
  test-bt-log = scriptTest "bt-log" ../tools "bash bt-log.test.sh" [];
  test-mc-archive = scriptTest "mc-archive" ../tools "bash mc-archive.test.sh" [pkgs.gnutar pkgs.zstd];
  test-ki = builtTest "ki" [];
  test-lage-zeile = builtTest "lage-zeile" [];
  test-werkbank = builtTest "werkbank" [];
  # sysmenu (bt-menu) runs its unittest suite in checkPhase: translator, dbusmock BlueZ, Textual pilot.
  test-sysmenu = (pkgs.callPackage ../pkgs/sysmenu {}).overrideAttrs {doCheck = true;};
}
