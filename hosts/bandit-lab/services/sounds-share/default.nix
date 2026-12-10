# Sounds drive: Albert's and Slayer's samples/MIDI, sorted once on the lab and
# mapped as S: "Sounds" on the PCs (spec docs/superpowers/specs/2026-12-10-sounds-share-design.md).
# Adds three shares to the Samba server from webhost (its global settings and
# `storage` stay as they are, so tailnet-only, SMB2+, signing apply here too):
#   Sounds        /srv/sounds/sortiert  read-only, user `sounds` (hardlink tree, built by sounds.py)
#   Eingang       /srv/sounds/eingang   writable, user `sounds` (new sounds; backed up)
#   Sounds-Import /srv/sounds/roh       writable, only `sounds-import` (raw copies pushed by robocopy)
#   Daten         /srv/daten            writable, user `sounds` (general lab drive L:, 2026-12-10;
#                                       one user per server name, Windows refuses a second one: error 1219)
# lan.nix opens SMB to Slayer and Albert on the home LAN (by MAC) and names the lab bandit-lab.local.
# Passwords are not in Nix: the owner's liefern script generates them on the lab into
# /var/lib/sounds-share/<user>.pw (root 0600) and runs `smbpasswd -a`.
# Undo: remove the import in hosts/bandit-lab/default.nix; data in /srv/sounds stays.
_: let
  common = {
    browseable = "yes";
    "guest ok" = "no";
  };
in {
  imports = [./lan.nix];

  users.groups.sounds = {};
  users.users = {
    sounds = {
      isSystemUser = true;
      group = "sounds";
    };
    sounds-import = {
      isSystemUser = true;
      group = "sounds";
    };
  };

  systemd.tmpfiles.rules = [
    "d /srv/sounds 0755 root root -"
    "d /srv/sounds/roh 0775 sounds-import sounds -"
    "d /srv/sounds/eingang 0775 sounds sounds -"
    "d /srv/daten 0775 sounds sounds -"
    "d /var/lib/sounds-share 0700 root root -"
  ];

  services.samba.settings = {
    Sounds =
      common
      // {
        path = "/srv/sounds/sortiert";
        "read only" = "yes";
        "valid users" = "sounds";
      };
    Eingang =
      common
      // {
        path = "/srv/sounds/eingang";
        "read only" = "no";
        "valid users" = "sounds";
        "force group" = "sounds";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
    Sounds-Import =
      common
      // {
        path = "/srv/sounds/roh";
        browseable = "no";
        "read only" = "no";
        "valid users" = "sounds-import";
        "force group" = "sounds";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
    Daten =
      common
      // {
        path = "/srv/daten";
        "read only" = "no";
        "valid users" = "sounds";
        "force group" = "sounds";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
  };
}
