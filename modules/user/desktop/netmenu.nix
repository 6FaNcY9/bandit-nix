{
  config,
  pkgs,
  ...
}: {
  home.file = {
    # ── Network rofi menu (waybar network module on-click) ─────────
    ".local/bin/net-menu" = {
      executable = true;
      text = ''
        #!/usr/bin/env bash
        THEME="$HOME/.config/rofi/themes/retro-eighties.rasi"

        # ── Gather state ────────────────────────────────────────────────
        SSID=$(${pkgs.networkmanager}/bin/nmcli -t -f active,ssid dev wifi 2>/dev/null \
               | grep '^yes:' | cut -d: -f2 | head -1)
        LOCAL_IP=$(ip route get 1.1.1.1 2>/dev/null | awk '/src/{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
        PUBLIC_IP=$(cat "$XDG_RUNTIME_DIR/public-ip-cache" 2>/dev/null | tr -d '[:space:]')

        # ── Build menu items ─────────────────────────────────────────────
        ITEMS=""

        # Status header
        ITEMS+="── Status ──────────────────────────"$'\n'
        [[ -n "$SSID" ]]      && ITEMS+="󰖩  WiFi: $SSID"$'\n'
        [[ -z "$SSID" ]]      && ITEMS+="󰖪  WiFi: disconnected"$'\n'
        [[ -n "$LOCAL_IP" ]]  && ITEMS+="󰩟  Local:  $LOCAL_IP"$'\n'
        [[ -n "$PUBLIC_IP" ]] && ITEMS+="󰓅  Public: $PUBLIC_IP"$'\n'

        # Connections
        ITEMS+="── Connections ─────────────────────"$'\n'
        while IFS=: read -r name type state; do
          [[ -z "$name" ]] && continue
          case "$type" in
            *wifi*)     icon="󰖩" ;;
            *ethernet*) icon="󰈀" ;;
            *vpn*)      icon="󰌆" ;;
            *)          icon="󰛳" ;;
          esac
          ITEMS+="$icon  $name"$'\n'
        done < <(${pkgs.networkmanager}/bin/nmcli -t -f NAME,TYPE,STATE con show --active 2>/dev/null)
        ITEMS+="󰐕  Connect / manage WiFi…"$'\n'

        # Tools
        ITEMS+="── Tools ────────────────────────────"$'\n'
        ITEMS+="󰆒  Copy public IP to clipboard"$'\n'
        ITEMS+="󰒓  Network settings"$'\n'

        # ── Show menu ────────────────────────────────────────────────────
        CHOICE=$(printf '%s' "$ITEMS" \
          | ${config.programs.rofi.package}/bin/rofi -dmenu -p "  network" \
              -theme "$THEME" \
              -no-custom \
              -i)

        [[ -z "$CHOICE" ]] && exit 0

        # ── Handle selection ─────────────────────────────────────────────
        case "$CHOICE" in
          *"Copy public IP"*)
            echo -n "$PUBLIC_IP" | ${pkgs.wl-clipboard}/bin/wl-copy
            ;;
          *"Connect"*|*"manage WiFi"*)
            ${pkgs.networkmanagerapplet}/bin/nm-connection-editor &
            ;;
          *"Network settings"*)
            ${pkgs.networkmanagerapplet}/bin/nm-connection-editor &
            ;;
        esac
      '';
    };
  };

  systemd.user.services.public-ip-refresh = {
    Unit.Description = "Refresh public IP cache";
    Service = {
      Type = "oneshot";
      # Only an address replaces the cache; an error page or an empty answer fails.
      ExecStart = "${pkgs.writeShellScript "public-ip-refresh" ''
        ip=$(${pkgs.curl}/bin/curl -fsS --max-time 10 https://ifconfig.me) || exit
        [[ $ip =~ ^[0-9a-fA-F.:]+$ ]] || { echo "not an address" >&2; exit 1; }
        echo "$ip" >"$1.new" && ${pkgs.coreutils}/bin/mv "$1.new" "$1"
      ''} %t/public-ip-cache";
      # The user manager starts at boot (linger), some seconds before the network is up.
      Restart = "on-failure";
      RestartSec = 30;
    };
    Install.WantedBy = ["default.target"];
  };
  systemd.user.timers.public-ip-refresh = {
    Unit.Description = "Refresh public IP cache";
    Timer.OnCalendar = "*:0/15"; # another network or VPN brings another address
    Install.WantedBy = ["timers.target"];
  };
}
