# Daily sweep of loose files in ~ into ~/Eingang/<date> (tools/aufraeumen; spec
# docs/specs/2026-12-18-werkbank-arbeit-design.md, section 4.5). Files only, never
# folders; more than 40 candidates in one run: nothing moves (ZU VIELE in pult).
# Every run leaves a manifest and an undo script in ~/.local/state/aufraeumen.
{
  config,
  lib,
  ...
}: let
  bin = config.home.file.".local/bin/aufraeumen".source;
in {
  # Written once, not linked from the store: the owner edits this list.
  home.activation.aufraeumenBleibt = lib.hm.dag.entryAfter ["writeBoundary"] ''
    f=${config.xdg.configHome}/aufraeumen/bleibt.txt
    if [ ! -e "$f" ]; then
      run mkdir -p "$(dirname "$f")"
      run install -m 644 ${../../../tools/aufraeumen.bleibt.txt} "$f"
    fi
  '';

  systemd.user.services.aufraeumen = {
    Unit.Description = "aufraeumen: loose files in ~ into ~/Eingang";
    Service = {
      Type = "oneshot";
      ExecStart = "${bin} --apply --tage 3";
      Nice = 10;
    };
  };
  systemd.user.timers.aufraeumen = {
    Unit.Description = "aufraeumen daily";
    Timer = {
      OnCalendar = "daily";
      Persistent = true;
    };
    Install.WantedBy = ["timers.target"];
  };
}
