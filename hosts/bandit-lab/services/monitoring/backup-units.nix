# The backup units the alerts and the failure push watch (alerting.nix, notify.nix).
# Argument: config.bandit-lab.minecraft.enable (minecraft-backup exists only with the stack).
mc:
["restic-backups-lab" "restic-backups-peer"]
++ (
  if mc
  then ["minecraft-backup"]
  else []
)
++ ["postgresqlBackup"]
