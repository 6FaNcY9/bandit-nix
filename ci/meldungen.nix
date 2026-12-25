# Exactly one program owns the D-Bus name org.freedesktop.Notifications, with the desktop bar and on the way back to mako
# (desktop.meldungen); the second setting is evaluated nowhere else.
{
  pkgs,
  lib,
  bandit,
  user,
}: let
  home = system: system.config.home-manager.users.${user};
  mako = bandit.extendModules {modules = [{home-manager.users.${user}.desktop.meldungen = "mako";}];};
  datei = "dbus-1/services/org.freedesktop.Notifications.service";
  besitzer = h:
    lib.optional (h.xdg.dataFile ? ${datei}) "leiste"
    ++ lib.optional (lib.any (p: lib.getName p == "mako") h.dbus.packages) "mako";
  dienst = h: (builtins.fromJSON (builtins.unsafeDiscardStringContext h.xdg.configFile."leiste/konfig.json".source.text)).meldungen;
  pruefe = name: h:
    assert lib.assertMsg (h.desktop.meldungen == name) "desktop.meldungen is ${h.desktop.meldungen}, expected ${name}";
    assert lib.assertMsg (besitzer h == [name]) "${name}: org.freedesktop.Notifications belongs to [${toString (besitzer h)}]";
    assert lib.assertMsg (h.services.mako.enable == (name == "mako")) "${name}: services.mako.enable is wrong";
    assert lib.assertMsg (dienst h == (name == "leiste")) "${name}: the bar's own notification service is wrong";
    # the whole home evaluates; nothing of it is built
      builtins.unsafeDiscardStringContext h.home.activationPackage.drvPath;
in
  pkgs.writeText "bandit-nix-meldungen.json" (builtins.toJSON {
    leiste = pruefe "leiste" (home bandit);
    mako = pruefe "mako" (home mako);
  })
