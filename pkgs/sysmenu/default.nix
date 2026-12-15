# sysmenu: the owner's own system menus (Textual TUIs). Phase 2: bt-menu (Bluetooth).
# Plan: docs/specs/2026-12-15-system-menus-plan.md. checkPhase: event translation, BlueZ
# client against python-dbusmock, UI flows with Textual's pilot.
{
  lib,
  stdenvNoCC,
  python3,
  makeWrapper,
  dbus,
}: let
  py = python3.withPackages (ps: [ps.textual ps.dbus-fast]);
  pyTest = python3.withPackages (ps: [ps.textual ps.dbus-fast ps.python-dbusmock]);
in
  stdenvNoCC.mkDerivation {
    pname = "sysmenu";
    version = "0-unstable-2026-12-15";
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [./sysmenu ./tests];
    };
    nativeBuildInputs = [makeWrapper];
    nativeCheckInputs = [dbus]; # dbus-daemon for the mock system bus

    dontBuild = true;
    # Tests run in checks.test-sysmenu (overrideAttrs doCheck), not on every laptop rebuild.
    doCheck = false;
    checkPhase = ''
      runHook preCheck
      HOME=$TMPDIR ${pyTest.interpreter} -m unittest discover -s tests -t .
      runHook postCheck
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p $out/share/sysmenu $out/bin
      cp -r sysmenu $out/share/sysmenu/
      makeWrapper ${py.interpreter} $out/bin/bt-menu \
        --add-flags "-m sysmenu.bt" \
        --prefix PYTHONPATH : $out/share/sysmenu
      runHook postInstall
    '';

    meta = {
      description = "Bluetooth TUI with a plain-language event timeline";
      mainProgram = "bt-menu";
      platforms = lib.platforms.linux;
    };
  }
