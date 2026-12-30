# Home Manager wiring: the user tree gets the typed constants as `bandit`.
{config, ...}: {
  home-manager = {
    users.${config.bandit.workstation.username} = import ./user;
    extraSpecialArgs.bandit = config.bandit;
  };

  # At boot the dconf step runs on a throwaway bus. Without this it starts gvfsd-fuse there, which crashes when the bus ends.
  systemd.services."home-manager-${config.bandit.workstation.username}".environment.GIO_USE_VFS = "local";
}
