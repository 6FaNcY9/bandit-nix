# checks.farben-vm: hosts/bandit/farben.nix and the built `farbe` against real Home Manager activations in a small VM:
# switch, rebuild (the base service again), reboot, back; and what a switch must leave alone (tmux, running services).
{
  pkgs,
  inputs,
  farbe,
}:
pkgs.testers.runNixOSTest {
  name = "farben-vm";
  nodes.machine = {
    config,
    lib,
    pkgs,
    ...
  }: let
    user = config.bandit.workstation.username;
  in {
    imports = [
      inputs.stylix.nixosModules.stylix
      inputs.home-manager.nixosModules.home-manager
      ../modules/options.nix
      ../hosts/bandit/farben.nix
    ];
    virtualisation.memorySize = 1024;
    # farben.nix builds the palettes only in the base system; "light" must have none.
    specialisation.light.configuration = {};
    stylix = {
      enable = true;
      autoEnable = false;
      base16Scheme = ../themes/gruvbox.yaml;
      polarity = "dark";
    };
    environment.systemPackages = [pkgs.tmux];
    users.users.${user} = {
      isNormalUser = true;
      uid = 1000;
      linger = true;
    };
    home-manager = {
      useGlobalPkgs = true;
      useUserPackages = true;
      backupCommand = pkgs.writeShellScript "backup" ''mv "$1" "$1.weg"'';
      users.${user} = {config, ...}: let
        inherit (config.lib.stylix.colors) scheme;
      in {
        home.stateVersion = "25.11";
        home.file = {
          ".local/bin/farbe".source = farbe;
          "farbe.txt".text = "${scheme} ${config.stylix.polarity}";
          "nur-${lib.toLower scheme}".text = "";
        };
        # Like waybar.service: the palette is only a reload trigger.
        systemd.user.services.leiste = {
          Unit.X-Reload-Triggers = [scheme];
          Service = {
            ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
            ExecReload = "${pkgs.bash}/bin/sh -c 'echo x >>%h/reload'";
          };
          Install.WantedBy = ["default.target"];
        };
      };
    };
  };

  testScript = ''
    run = "runuser -u vino -- env HOME=/home/vino USER=vino XDG_RUNTIME_DIR=/run/user/1000 TMUX_TMPDIR=/run/user/1000 "
    farbe = run + "/home/vino/.local/bin/farbe "

    def ist(name, polarity="dark"):
        machine.succeed(f"grep -qx '{name} {polarity}' /home/vino/farbe.txt")
        # no leftovers of another palette: current-home names the generation that is really linked
        machine.succeed(f"test \"$(cd /home/vino && echo nur-*)\" = nur-{name.lower()}")
        machine.succeed(f"{farbe} | grep -x '● {name} (aktiv)' >/dev/null")

    def pid():
        return machine.succeed(run + "systemctl --user show -P MainPID leiste").strip()

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("user@1000.service")
    ist("Gruvbox")
    machine.succeed(run + "systemctl --user start leiste", run + "tmux new-session -d -s arbeit 'sleep infinity'")
    leiste, tmux = pid(), machine.succeed("pgrep -o tmux")

    with subtest("switch; a real file in the way is backed up"):
        machine.succeed("cd /home/vino && rm farbe.txt && echo eigen >farbe.txt && chown vino farbe.txt")
        print(machine.succeed(f"time {farbe} papier"))
        ist("Papier", "light")
        machine.succeed("grep -qx eigen /home/vino/farbe.txt.weg")

    with subtest("tmux and the service live on, the service was reloaded"):
        assert pid() == leiste, "leiste was restarted"
        assert machine.succeed("pgrep -o tmux") == tmux, "tmux server changed"
        machine.succeed(run + "tmux has-session -t arbeit", "test -s /home/vino/reload")
        machine.fail("ls /home/vino/.local/state/nix/profiles/home-manager*")

    with subtest("rebuild: the base service runs again"):
        machine.succeed("systemctl restart home-manager-vino.service")
        ist("Papier", "light")
        assert pid() == leiste, "leiste was restarted"

    with subtest("reboot"):
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")
        ist("Papier", "light")
        # The lingering user manager reads its units once: it must not start before the new ones are linked.
        machine.wait_for_unit("user@1000.service")
        hm = int(machine.succeed("systemctl show -P ActiveEnterTimestampMonotonic home-manager-vino.service"))
        manager = int(machine.succeed("systemctl show -P InactiveExitTimestampMonotonic user@1000.service"))
        assert 0 < hm <= manager, f"user manager started before Home Manager was done: {manager} < {hm}"

    with subtest("from a button of a service that ends at once"):
        machine.wait_for_unit("user@1000.service")
        machine.succeed(run + "systemd-run --user --wait --unit knopf /home/vino/.local/bin/farbe nachtblau")
        ist("Nachtblau")

    with subtest("a NixOS specialisation without palettes, and back"):
        machine.succeed("/run/current-system/specialisation/light/bin/switch-to-configuration test")
        machine.succeed("grep -qx 'Gruvbox dark' /home/vino/farbe.txt")
        machine.fail(f"{farbe} papier")
        machine.succeed("$(readlink -f /run/booted-system)/bin/switch-to-configuration test")
        ist("Nachtblau")

    with subtest("back to Gruvbox, also after the next rebuild"):
        machine.succeed(f"{farbe} gruvbox")
        ist("Gruvbox")
        machine.succeed("systemctl restart home-manager-vino.service")
        ist("Gruvbox")
        print(machine.succeed("journalctl -b --no-pager -u home-manager-vino | tail -5"))
  '';
}
