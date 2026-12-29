# schlange: the job queue for slayerpc and this host's card (schlange.sh). Put a bash script into ~/schlange/warten and
# it runs when there is room. A user unit of the owner (lingering), because jobs use his files and his user units.
{
  config,
  pkgs,
  repoConfig,
  ...
}: {
  systemd.user.services.schlange = {
    description = "Job queue for slayerpc and the lab's card";
    wantedBy = ["default.target"];
    unitConfig.ConditionUser = repoConfig.workstation.username;
    path = [pkgs.bash pkgs.coreutils pkgs.curl pkgs.gnused pkgs.jq pkgs.util-linux config.hardware.nvidia.package.bin "/run/current-system/sw"];
    serviceConfig = {
      ExecStart = "${pkgs.bash}/bin/bash ${./schlange.sh}";
      Restart = "on-failure";
      RestartSec = "1min";
      Nice = 5;
    };
  };
}
