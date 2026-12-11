{
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  username = repoConfig.workstation.username;
  musicDir = "/srv/music";
  stateDir = "/var/lib/musik";
  # beets config for musik-import / musik-beet: copies into /srv/music, the source folder stays untouched.
  beetsConfig = (pkgs.formats.yaml {}).generate "beets.yaml" {
    directory = musicDir;
    library = "${stateDir}/beets.db";
    # Genres come from MusicBrainz: lastgenre's built-in last.fm key answers "Pro Required" (2026-12-07).
    plugins = ["musicbrainz" "fetchart" "embedart" "scrub"];
    musicbrainz.genres = true;
    import = {
      copy = true;
      move = false;
      write = true;
      quiet_fallback = "skip"; # uncertain matches are skipped and logged, never tagged wrong
      log = "${stateDir}/import.log";
    };
    paths.default = "$albumartist/$album%aunique{}/$track $title";
  };
  # beet with this config, e.g. `musik-beet modify mood=ruhig <query>`.
  musikBeet = pkgs.writeShellScriptBin "musik-beet" ''
    exec ${lib.getExe pkgs.beets} -c ${beetsConfig} "$@"
  '';
  musikImport = pkgs.writeShellApplication {
    name = "musik-import";
    runtimeInputs = [musikBeet pkgs.coreutils pkgs.gnugrep];
    text = ''
      [ $# -ge 1 ] || {
        echo "usage: musik-import <ordner>..." >&2
        exit 2
      }
      log=${stateDir}/import.log
      before=0
      [ -f "$log" ] && before=$(wc -l <"$log")
      musik-beet import -q "$@"
      skipped=$(tail -n +"$((before + 1))" "$log" 2>/dev/null | grep -c '^skip ' || true)
      echo "Übersprungen: $skipped (Log: $log)"
    '';
  };
in {
  services.navidrome = {
    enable = true;
    settings = {
      Address = "127.0.0.1";
      Port = 4534;
      MusicFolder = musicDir;
      DefaultLanguage = "de";
      EnableSharing = false;
      Scanner.Schedule = "@every 1h"; # the file watcher picks up imports at once, this catches anything it missed
    };
  };

  # The navidrome module creates the music folder for its own user; we want the owner's btrfs subvolume
  # (kept out of root snapshots) that navidrome reads through "other" permissions.
  systemd.tmpfiles.settings.navidromeDirs.${musicDir} = lib.mkForce {
    v = {
      user = username;
      group = "users";
      mode = "0775";
    };
  };
  systemd.tmpfiles.rules = [
    "d /srv/music-eingang 0775 ${username} users -"
    # beets library and import log, outside the music folder.
    "d ${stateDir} 0750 ${username} users -"
  ];

  environment.systemPackages = [musikImport musikBeet];

  # Weekly: YouTube Music likes (/var/lib/musik/musik-likes.tsv, copied from the laptop) against the library.
  # Writes /srv/music/_playlists/Likes.m3u (Navidrome auto-imports playlists in the music folder)
  # and fehlt.tsv/fehlt.html with shop search links. Manual run: systemctl start musik-likes.
  systemd.services.musik-likes = {
    description = "Build the Likes playlist from the beets library";
    unitConfig.ConditionPathExists = "${stateDir}/musik-likes.tsv";
    path = [musikBeet];
    serviceConfig = {
      Type = "oneshot";
      User = username;
      Group = "users";
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./musik_likes.py} ${stateDir}/musik-likes.tsv ${musicDir}/_playlists";
    };
  };
  systemd.timers.musik-likes = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "Mon 04:00";
      Persistent = true;
    };
  };
}
