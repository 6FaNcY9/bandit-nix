# KDE Connect: copy on one device, paste on the other (slayerpc, phone).
# Firewall: modules/desktop/kdeconnect.nix. Pair from the tray icon or
# `kdeconnect-app`; history stays with cliphist (Super+Shift+V).
{
  services.kdeconnect = {
    enable = true;
    indicator = true;
  };
}
