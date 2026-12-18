# Laptop side of the phone link (system side: modules/desktop/phone-link.nix).
{
  pkgs,
  bandit,
  ...
}: let
  ip = bandit.workstation.phoneTailscaleIp;
  phone = "${ip}:5555";
  hyprctl = "/run/current-system/sw/bin/hyprctl";

  # `handy`: the phone's screen as a window, over the tailnet (LAN fallback).
  # handy2 greps the adb and scrcpy store paths out of this script: keep both literal.
  handy = pkgs.writeShellScriptBin "handy" ''
    if [[ $# -eq 1 && $1 =~ ^(--hilfe|hilfe|-h|--help)$ ]]; then
      cat <<'EOF'
    handy – zeigt den Bildschirm vom Handy als Fenster (scrcpy).

      handy                  verbindet übers Tailnet, sonst übers WLAN
      HANDY_DPI=300 handy    kleinere Schrift am Handy, nur solange das Fenster offen ist

    Geht nicht? Am Handy "USB-Debugging erlauben" antippen oder einmal per USB: adb tcpip 5555
    Beispiel: handy
    EOF
      exit 0
    fi
    adb=${pkgs.android-tools}/bin/adb
    # adb connect exits 0 even on failure: trust only get-state
    up() { out=$(timeout 5 $adb connect "$1" 2>&1); st=$(timeout 5 $adb -s "$1" get-state 2>&1); [ "$st" = device ]; }
    s=${phone}
    if ! up $s; then
      lan=$(${pkgs.tailscale}/bin/tailscale status | awk '$1=="${ip}" { for (i = 1; i < NF; i++) if ($i == "direct") { split($(i+1), x, ":"); print x[1] } }')
      if [ -n "$lan" ] && up $lan:5555; then s=$lan:5555
      elif [[ $st == *unauthorized* ]]; then echo 'Am Handy "USB-Debugging erlauben" antippen.' >&2; exit 1
      elif [[ $out == *refused* ]]; then echo 'ADB am Handy ist aus. Einmal per USB anstecken: adb tcpip 5555' >&2; exit 1
      else echo 'Handy nicht erreichbar. Ist es an und im WLAN?' >&2; exit 1
      fi
    fi
    # HANDY_DPI: smaller phone scaling only while the window is open, old value back on close
    if [ -n "''${HANDY_DPI:-}" ]; then
      old=$($adb -s $s shell wm density | awk '/Override/ { print $3 }')
      $adb -s $s shell wm density "$HANDY_DPI"
      trap '$adb -s $s shell wm density ''${old:-reset}' EXIT
      ${pkgs.scrcpy}/bin/scrcpy -s $s --stay-awake --window-title Handy "$@"
      exit
    fi
    exec ${pkgs.scrcpy}/bin/scrcpy -s $s --stay-awake --window-title Handy "$@"
  '';

  # `handy-finden`: ring the lost phone. At home adb starts a 1 s timer that rings and
  # vibrates until wiped away (no volume change: it would stay for the morning alarm).
  # Otherwise an urgent ntfy alert over the tailnet, which also works outside the WLAN.
  # The token is the lab's ntfy writer token, placed by the owner (see ntfy/default.nix).
  handyFinden = pkgs.writeShellApplication {
    name = "handy-finden";
    runtimeInputs = [pkgs.android-tools pkgs.jq pkgs.curl pkgs.coreutils pkgs.gnugrep];
    text = ''
      ip=${bandit.workstation.phoneTailscaleIp}
      # The LAN address first: on 2026-12-07 adb answered there but not on the tailnet IP.
      ts=/run/current-system/sw/bin/tailscale
      timeout 10 "$ts" ping -c 3 "$ip" >/dev/null 2>&1 || true # wakes a direct path, fills CurAddr
      lan=$("$ts" status --json 2>/dev/null |
        jq -r --arg ip "$ip" '.Peer[] | select(.TailscaleIPs[0] == $ip) | .CurAddr' | cut -d: -f1) || lan=
      for host in $lan "$ip"; do
        if timeout 8 adb connect "$host:5555" 2>/dev/null | grep -qE '^(connected|already connected)'; then
          if timeout 15 adb -s "$host:5555" shell am start -a android.intent.action.SET_TIMER \
            --ei android.intent.extra.alarm.LENGTH 1 --ez android.intent.extra.alarm.SKIP_UI true \
            --es android.intent.extra.alarm.MESSAGE Hier >/dev/null; then
            echo "Handy klingelt und vibriert (Timer). Am Handy wegwischen."
            exit 0
          fi
        fi
      done
      token_file=''${XDG_CONFIG_HOME:-$HOME/.config}/handy-finden/ntfy-token
      [ -s "$token_file" ] || { echo "adb geht nicht und $token_file fehlt." >&2; exit 1; }
      curl -fsS --max-time 20 -H "Authorization: Bearer $(cat "$token_file")" \
        -H "Title: Handy finden" -H "Priority: urgent" -H "Tags: rotating_light" \
        -d "Hier bin ich" "https://${bandit.lab.tailnetFqdn}:8447/handy" >/dev/null
      echo "ntfy-Alarm gesendet. Das Handy klingelt, sobald es Netz und Tailscale hat."
    '';
  };

  # Half the phone's landscape resolution, so the phone shows it at 2x.
  createOutput = pkgs.writeShellScript "phone-screen-create" ''
    ${hyprctl} output create headless PHONE
    ${hyprctl} eval 'hl.monitor({output="PHONE", mode="1206x540@60", position="auto", scale=1})'
  '';
in {
  home.packages = [handy handyFinden];

  # Started on demand from the phone (`pc-screen`): a phone-sized virtual
  # monitor, served on localhost only and reached through the SSH tunnel.
  systemd.user.services.phone-screen = {
    Unit.Description = "Phone-sized virtual screen for the phone link";
    Service = {
      ExecStartPre = "${createOutput}";
      ExecStart = "${pkgs.wayvnc}/bin/wayvnc -o PHONE 127.0.0.1 5900";
      ExecStopPost = "${hyprctl} output remove PHONE";
    };
  };

  # The real screen for the phone's VNC app, which connects through its own SSH tunnel
  # (AVNC profile "bandit – Bildschirm"): up whenever Hyprland runs, localhost only.
  # Own control socket, so it does not clash with phone-screen's wayvnc.
  systemd.user.services.laptop-screen = {
    Unit = {
      Description = "The laptop's own screen for the phone (VNC on 127.0.0.1:5901)";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${pkgs.wayvnc}/bin/wayvnc -S %t/wayvncctl-laptop -o eDP-1 127.0.0.1 5901";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
