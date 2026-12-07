# Laptop side of the phone link (system side: modules/desktop/phone-link.nix).
{
  pkgs,
  bandit,
  ...
}: let
  phone = "${bandit.workstation.phoneTailscaleIp}:5555";
  hyprctl = "/run/current-system/sw/bin/hyprctl";

  # `handy`: the phone's screen as a window, over the tailnet.
  handy = pkgs.writeShellScriptBin "handy" ''
    ${pkgs.android-tools}/bin/adb connect ${phone} >/dev/null
    exec ${pkgs.scrcpy}/bin/scrcpy -s ${phone} --stay-awake --window-title Handy "$@"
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
