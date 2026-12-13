_: {
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  services = {
    # Share the desktop notifier already enabled by earlyoom.
    smartd.notifications.systembus-notify.enable = true;
    earlyoom = {
      enable = true;
      enableNotifications = true;
      # Act while the desktop is still responsive and zram can absorb bursts.
      freeMemThreshold = 15;
      freeSwapThreshold = 15;
      freeMemKillThreshold = 8;
      freeSwapKillThreshold = 8;
      # Kill the actual runaway process, not a smaller process with a higher
      # kernel OOM score. --avoid ranks the Minecraft JVM 3 GiB smaller, so a
      # big browser tab dies before the game; java is still killable last.
      extraArgs = ["--sort-by-rss" "--avoid" "^java"];
    };
    power-profiles-daemon.enable = true;
    fstrim.enable = true;
    btrfs.autoScrub = {
      enable = true;
      interval = "monthly";
      fileSystems = ["/"];
    };
    logind.settings.Login = {
      HandleLidSwitch = "suspend";
      # On mains lid close only locks (hypridle lock_cmd); the laptop stays awake for long Claude sessions (plan claude-everywhere 1.4).
      HandleLidSwitchExternalPower = "lock";
      HandlePowerKey = "ignore";
      HandlePowerKeyLongPress = "poweroff";
      # Idle suspend moved to hypridle: logind cannot tell mains from battery.
    };
  };

  powerManagement.enable = true;

  # Limit charge to 80% to extend battery longevity when frequently plugged in.
  # Adjust threshold if longer range is needed.
  systemd.tmpfiles.rules = [
    "w /sys/class/power_supply/BAT1/charge_control_end_threshold - - - - 80"
  ];
}
