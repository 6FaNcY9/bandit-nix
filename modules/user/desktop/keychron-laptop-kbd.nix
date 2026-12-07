# Laptop keyboard off while the Keychron is connected (Bluetooth or USB),
# so the Keychron can lie on top of the laptop keyboard.
# keyd grabs the internal keyboard, so Hyprland sees it as "keyd-virtual-keyboard".
{pkgs, ...}: let
  hyprctl = "/run/current-system/sw/bin/hyprctl";
  setInternal = enabled: "${hyprctl} eval 'hl.device({ name = \"keyd-virtual-keyboard\", enabled = ${enabled} })'";

  apply = pkgs.writeShellScript "keychron-apply" ''
    if ${hyprctl} devices -j | ${pkgs.jq}/bin/jq -e '.keyboards[] | select(.name | test("keychron"))' >/dev/null; then
      ${setInternal "false"}
    else
      ${setInternal "true"}
    fi
  '';

  watch = pkgs.writeShellScript "keychron-watch" ''
    ${apply}
    ${pkgs.systemd}/bin/udevadm monitor --udev --subsystem-match=input | while read -r _; do
      sleep 1 # let Hyprland pick up the new device first
      ${apply}
    done
  '';
in {
  # The Keychron's key right of the space bar (labelled ⌘) sends Right Ctrl; make it AltGr (@ = AltGr+Q).
  wayland.windowManager.hyprland.extraConfig = ''
    hl.device({ name = "keychron-k6", kb_options = "lv3:switch" })
  '';

  systemd.user.services.keychron-laptop-kbd = {
    Unit = {
      Description = "Laptop keyboard off while the Keychron is connected";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${watch}";
      ExecStopPost = setInternal "true"; # never leave the laptop without a keyboard
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
