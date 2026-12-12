# The Minecraft stack from the bandit-craft input: Paper, Velocity, the sandbox, the bots (mcbots) and the
# Discord admin bot. Imported only while `minecraft = true` in ./default.nix; the rest of the lab reads
# config.bandit-lab.minecraft.enable (backup snapshot, alerts, blackbox probe, notify hooks, bugbounty).
{inputs, ...}: let
  craft = "${inputs.bandit-craft}/hosts/bandit-lab/services";
in {
  imports = [
    "${craft}/minecraft"
    "${craft}/minecraft/sandbox.nix"
    "${craft}/minecraft/nix-minecraft.nix"
    "${craft}/mcbots"
    "${craft}/discord-admin"
  ];

  bandit-lab.minecraft.enable = true;
}
