{
  pkgs,
  bandit,
  ...
}: let
  # The security "house": ~/src/sec (the re-homed pentest repo). The global
  # `pt` shim forwards into its devenv so `pt`, `pt re|ctf|live`, etc. work from
  # anywhere. Inside the devenv the `pt` shell function shadows this bin.
  secDir = "${bandit.workstation.homeDirectory}/src/sec";

  # Nachtschicht (bug-bounty recon review) runs from the worktree ~/src/sec-nacht.
  # The batch job `nachtschicht` itself stays a transient unit: the dashboard and
  # the watchdog start it with systemd-run (START_ARGV in tools/nachtschicht_dash.py).
  nacht = {
    WorkingDirectory = "${bandit.workstation.homeDirectory}/src/sec-nacht";
    Environment = [
      "SSH_AUTH_SOCK=%t/gcr/ssh"
      "PATH=/run/current-system/sw/bin:/etc/profiles/per-user/${bandit.workstation.username}/bin:${bandit.workstation.homeDirectory}/.nix-profile/bin"
    ];
  };
  py = "/run/current-system/sw/bin/nix shell nixpkgs#python3 -c python3 -I";
in {
  systemd.user.services.nachtschicht-dash = {
    Unit.Description = "Nachtschicht dashboard (127.0.0.1:8791)";
    Service =
      nacht
      // {
        ExecStart = "${py} tools/nachtschicht_dash.py";
        Restart = "on-failure";
        RestartSec = 10;
      };
    Install.WantedBy = ["default.target"];
  };

  systemd.user.services.nachtschicht-waechter = {
    Unit.Description = "Nachtschicht Waechter";
    Service =
      nacht
      // {
        Type = "oneshot";
        ExecStart = "${py} tools/nachtschicht_waechter.py --root ${secDir}/live";
      };
  };

  systemd.user.timers.nachtschicht-waechter = {
    Unit.Description = "Nachtschicht Waechter";
    Timer.OnCalendar = "*:0/5";
    Install.WantedBy = ["timers.target"];
  };

  home.packages = [
    (pkgs.writeShellApplication {
      name = "pt";
      runtimeInputs = [pkgs.direnv];
      text = ''
        sec="${secDir}"
        if [ ! -d "$sec" ]; then
          echo "pt: $sec not found — the security repo is expected there." >&2
          echo "    (it is the re-homed pentest repo; see ~/src/sec)." >&2
          exit 1
        fi
        # Run the dispatcher inside the repo's devenv so the tools are on PATH.
        exec direnv exec "$sec" bash "$sec/nix/pt-entry.sh" "$@"
      '';
    })
  ];
}
