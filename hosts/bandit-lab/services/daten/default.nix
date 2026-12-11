{
  config,
  lib,
  repoConfig,
  ...
}: let
  tailnet = lib.removePrefix "bandit-lab." repoConfig.lab.tailnetFqdn;
in {
  # Grist (spreadsheet database) as svc:daten, see tailnet-https.nix. Only on
  # loopback; no login of its own: without a login system Grist signs every
  # visitor in as GRIST_DEFAULT_EMAIL, so the tailnet policy grant on svc:daten
  # is the access control (like memory). Documents live in /var/lib/grist-core
  # (DynamicUser, so /var/lib/private/grist-core). Formulas run in gVisor
  # (the module's only sandbox, rootless runsc).
  services.grist = {
    enable = true;
    environment = {
      PORT = "8484";
      APP_HOME_URL = "https://daten.${tailnet}";
      GRIST_DEFAULT_EMAIL = "owner@bandit-lab";
      # Grist 1.7 holds a fresh installation behind /boot (API answers 503
      # "not yet configured") until an admin types the boot key. Access is
      # already limited by the tailnet grant, so declare it in service.
      GRIST_IN_SERVICE = "true";
    };
    environmentFiles = [config.sops.templates."grist.env".path];
  };

  # Signs the session cookie. Declared here so it is only decrypted on bandit-lab.
  sops = {
    secrets."grist-session-key" = {mode = "0400";};
    templates."grist.env" = {
      mode = "0400";
      restartUnits = ["grist-core.service"];
      content = ''
        GRIST_SESSION_KEY=${config.sops.placeholder."grist-session-key"}
      '';
    };
  };
}
