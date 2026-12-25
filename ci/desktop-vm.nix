# checks.desktop-vm: what the cage of tools/desktop-probe cannot show: the bar (modules/user/desktop/leiste) as a unit of a
# real systemd user session, D-Bus activation, crashes, a new login, and a switch from the old desktop and back.
#
# Real: the leiste and mako Home Manager modules, the hyprland-session.target and start commands of the laptop's Hyprland
# settings, its D-Bus implementation, home-manager-<user>.service, greetd, systemd-coredump.
# Stand-ins: labwc without a screen replaces Hyprland (there is no GPU in the VM); it runs the same two start commands that
# Home Manager puts into Hyprland's config. So nothing Hyprland-only is covered (global shortcuts, the workspace buttons,
# whatever Hyprland does on a clean logout). "The compositor ends" is SIGKILL, as in a crash. The user lingers, so the same
# user manager sees both logins. Waybar is not imported.
#
# Every case runs even when an earlier one failed; the test is red at the end and lists the failed cases.
#
# Run time: 5 min 29 s for one run on bandit (2026-12-25). Not part of the ship check; run it by hand after changes to the
# bar, to mako or to how the session starts:  nix build .#checks.x86_64-linux.desktop-vm -L
{
  pkgs,
  inputs,
  bandit,
}:
pkgs.testers.runNixOSTest {
  name = "desktop-vm";
  nodes.machine = {
    config,
    lib,
    pkgs,
    ...
  }: let
    user = config.bandit.workstation.username;
    laptop = bandit.config.home-manager.users.${bandit.config.bandit.workstation.username};
    inherit (laptop.wayland.windowManager.hyprland) systemd;
    # As Home Manager's Hyprland module chains them.
    anmelden = lib.concatStringsSep " && " (["${pkgs.dbus}/bin/dbus-update-activation-environment --systemd ${toString systemd.variables}"] ++ systemd.extraCommands);
    start = pkgs.writeShellScript "desktop-vm-start" ''
      ${anmelden}
      # a notification as early as a program of the session can send one
      ${pkgs.coreutils}/bin/timeout 40 ${pkgs.libnotify}/bin/notify-send -p -t 0 "nach dem Login" >"$HOME/erste" 2>&1
      echo $? >"$HOME/erste.rc"
    '';
    sitzung = pkgs.writeShellScript "desktop-vm-sitzung" ''
      export WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman XDG_CURRENT_DESKTOP=Hyprland
      exec ${pkgs.labwc}/bin/labwc -s ${start} >"$HOME/labwc.log" 2>&1
    '';
  in {
    imports = [
      inputs.stylix.nixosModules.stylix
      inputs.home-manager.nixosModules.home-manager
      ../modules/options.nix
    ];
    virtualisation = {
      memorySize = 2048;
      cores = 4;
    };
    hardware.graphics.enable = true; # Mesa in software, for Qt
    services = {
      dbus.implementation = bandit.config.services.dbus.implementation;
      greetd = {
        enable = true;
        settings = {
          initial_session = {
            command = "${sitzung}";
            inherit user;
          };
          # Not "greeter": its user manager would start when a case ends the compositor, and a switch then fails now and
          # then while reloading that half-gone manager.
          default_session = {
            command = "${pkgs.coreutils}/bin/sleep infinity";
            inherit user;
          };
        };
      };
    };
    environment.systemPackages = [pkgs.libnotify pkgs.grim];
    stylix = {
      enable = true;
      autoEnable = false;
      base16Scheme = ../themes/gruvbox.yaml;
      polarity = "dark";
    };
    users.users.${user} = {
      isNormalUser = true;
      uid = 1000;
      linger = true;
    };
    home-manager = {
      inherit (bandit.config.home-manager) useGlobalPkgs useUserPackages;
      users.${user} = {
        imports = [
          ../modules/user/look.nix
          ../modules/user/desktop/leiste
          ../modules/user/desktop/mako.nix
        ];
        home.stateVersion = "25.11";
        systemd.user.startServices = laptop.systemd.user.startServices;
        wayland.windowManager.hyprland = {
          enable = true;
          package = null;
          portalPackage = null;
          inherit systemd;
        };
      };
    };
    # "alt": the desktop of before (no bar unit at all, mako). "mako": the way back that keeps the bar.
    specialisation = {
      alt.configuration.home-manager.users.${user}.desktop.leiste = "waybar";
      mako.configuration.home-manager.users.${user}.desktop.meldungen = "mako";
    };
  };

  testScript = ''
    import json
    import time

    run = "runuser -u vino -- env HOME=/home/vino USER=vino XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=wayland-0 "
    ctl = run + "systemctl --user "
    name = "org.freedesktop.Notifications"
    failures: list[str] = []
    grown: list[int] = []

    def show(prop, unit="leiste.service"):
        return machine.succeed(f"{ctl}show -P {prop} {unit}").strip()

    def procs(word):
        return machine.succeed(f"for p in /proc/[0-9]*; do readlink $p/exe; done | grep -c 'bin/[^/]*{word}' || true").strip()

    def owner():
        return machine.succeed(f"{run}busctl --user status {name} | sed -n 's/^PID=//p'").strip()

    def server():
        return machine.succeed(f"{run}busctl --user call {name} /org/freedesktop/Notifications {name} GetServerInformation").split()[1].strip('"')

    def no_failed():
        out = machine.succeed(ctl + "--failed --no-legend --plain").strip()
        assert out == "", f"failed user units: {out}"

    def processes():
        return machine.succeed("ps -eo pid,ppid,etimes,args | grep -E 'quickshell|bin/ip -o monitor|gdbus monitor|bin/mako' | grep -v grep | cut -c1-220 || true")

    def bar_is_the_service():
        machine.wait_until_succeeds(f"{run}busctl --user status {name} >/dev/null", timeout=60)
        assert show("ActiveState") == "active", "leiste.service is " + show("ActiveState")
        assert owner() == show("MainPID"), f"owner of {name} is {owner()}, the bar is {show('MainPID')}\n{processes()}"
        queue = machine.succeed(f"{run}busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ListQueuedOwners s {name}")
        assert queue.startswith("as 1 "), "more than one owner queued: " + queue
        assert server() == "quickshell", "answers: " + server()
        assert procs("quickshell") == "1", procs("quickshell") + " quickshell processes\n" + processes()
        assert procs("mako") == "0", "mako is running"

    def mako_is_the_service():
        machine.wait_until_succeeds(f"{run}busctl --user status {name} >/dev/null", timeout=60)
        assert server() == "mako", "answers: " + server()
        assert procs("mako") == "1", procs("mako") + " mako processes"

    def send(text, limit=40):
        """notify-send; returns (exit status, seconds, output)"""
        before = time.monotonic()
        rc, out = machine.execute(f"{run}timeout {limit} notify-send -p -t 0 -u critical '{text}' 2>&1")
        took = time.monotonic() - before
        print(f"notify-send '{text}': exit {rc} after {took:.1f} s: {out.strip()}")
        return rc, took, out

    def picture():
        return machine.succeed(run + "grim -t ppm - | sha256sum")

    def login():
        machine.succeed("rm -f /home/vino/erste /home/vino/erste.rc /run/greetd.run", "systemctl restart greetd.service")
        machine.wait_until_succeeds("test -s /home/vino/erste.rc", timeout=90)

    def end_compositor():
        machine.succeed("pkill -KILL -x labwc")
        machine.wait_until_fails("pgrep -x labwc", timeout=30)

    def switch(to=None):
        """switch-to-configuration; returns "" or what went wrong"""
        system = "$(readlink -f /run/booted-system)" + (f"/specialisation/{to}" if to else "")
        rc, out = machine.execute(f"{system}/bin/switch-to-configuration test 2>&1")
        print(out)
        machine.wait_for_unit("home-manager-vino.service")
        time.sleep(5)
        if rc == 0:
            return ""
        return f"switch-to-configuration exit {rc}; failed user units: " + machine.succeed(ctl + "--failed --no-legend --plain").strip()

    def reset():
        """a fresh session without leftovers, so that one case's fault does not fail the next one"""
        machine.execute("pkill -KILL -x labwc")
        machine.wait_until_fails("pgrep -x labwc", timeout=30)
        machine.execute(ctl + "kill --signal=KILL leiste.service")
        machine.execute(ctl + "stop leiste.service mako.service")
        machine.execute("pkill -KILL -u vino -f 'quickshell|bin/ip -o monitor|gdbus monitor'")
        machine.execute("pkill -KILL -u vino -x grep")
        machine.execute(ctl + "reset-failed")
        login()

    def crash_entries():
        """files and folders: a crash report that could not be written still leaves its folder"""
        return machine.succeed("find /home/vino/.cache/quickshell/crashes -mindepth 1 -printf '%y %s %p\\n' 2>/dev/null || true").strip().splitlines()

    def one_bar_one_watcher_set():
        bar_is_the_service()
        time.sleep(3)  # the bar starts its watchers after it has taken the name
        # leiste-netz: ip monitor; leiste-vpn: gdbus monitor into grep
        patterns = {"ip monitor": "-f 'bin/ip -o monitor'", "gdbus monitor": "-f '^[^ ]*gdbus monitor'", "grep": "-f 'grep --line-buffered'"}
        counts = {what: machine.succeed(f"pgrep -c -u vino {how} || true").strip() for what, how in patterns.items()}
        assert procs("quickshell") == "1" and set(counts.values()) == {"1"}, f"quickshell {procs('quickshell')}, watchers {counts}\n{processes()}"

    def case(title, body):
        try:
            with subtest(title):
                body()
            print(f"CASE PASS: {title}")
        except Exception as e:
            failures.append(f"{title}: {e}")
            print(f"CASE FAIL: {title}: {e}")
            print(machine.execute("journalctl -b --no-pager -o short-monotonic _UID=1000 | tail -60")[1])
            print(machine.execute(ctl + "list-units --all 'leiste*' 'mako*' 'dbus*' '*session*' 2>&1")[1])

    def after_login():
        rc = machine.succeed("cat /home/vino/erste.rc").strip()
        print(machine.succeed("cat /home/vino/erste"))
        assert rc == "0", "the notification sent at login failed with " + rc
        bar_is_the_service()
        no_failed()

    def stopped_bar():
        machine.succeed(ctl + "stop leiste.service")
        assert procs("quickshell") == "0"
        rc, took, out = send("Leiste war aus")
        assert rc == 0 and out.strip().isdigit(), f"exit {rc}: {out}"
        assert took < 10, f"took {took:.1f} s"
        bar_is_the_service()
        # it arrives: a second one adds to what is on the screen
        time.sleep(2)
        before = picture()
        rc, _, out = send("noch eine")
        assert rc == 0, out
        time.sleep(2)
        assert picture() != before, "the screen did not change: no popup"
        no_failed()

    def crashes():
        wrong = []
        for action in ["SIGKILL", "SIGSEGV", "restart"]:
            reset()  # so that each one is judged by itself
            rc, _, out = send("GEHEIM-4711")
            assert rc == 0, out
            time.sleep(12)  # a bar that has run for a while, as on the laptop
            old = show("MainPID")
            if action == "restart":
                machine.succeed(ctl + "restart leiste.service")
            else:
                machine.succeed(f"kill -{action.removeprefix('SIG')} {old}")
            time.sleep(10)
            print(f"after {action}: pid {old} -> {show('MainPID')}, restarts {show('NRestarts')}\n{processes()}")
            try:
                one_bar_one_watcher_set()
                no_failed()
            except Exception as e:
                wrong.append(f"after {action}: {e}")
        assert not wrong, "\n".join(wrong)

    def no_crash_report():
        entries = "\n".join(crash_entries())
        print("Quickshell's crash folder:\n" + entries)
        # plain and UTF-16, as Qt holds strings
        hit = machine.execute("grep -ral -e GEHEIM-4711 -e G.E.H.E.I.M /home/vino/.cache/quickshell /run/user/1000/quickshell 2>/dev/null")[1].strip()
        print("files with the notification text: " + (hit or "none"))
        assert entries == "", f"Quickshell's own crash handler wrote to the disk despite LimitCORE=0 (with the notification text: {hit or 'none'}):\n{entries}"

    def no_core_file():
        def dumps():
            return json.loads(machine.succeed("coredumpctl list --json=short --no-pager 2>/dev/null || echo '[]'"))

        reset()
        # control: in this VM a crash does leave a core file, so "none" for the bar means something
        machine.succeed(run + "systemd-run --user --unit kontrolle -p LimitCORE=infinity sleep infinity")
        control = show("MainPID", "kontrolle.service")
        machine.succeed(f"kill -SEGV {control}")
        machine.wait_until_succeeds(f"coredumpctl list --json=short {control} | grep -q present", timeout=60)
        machine.succeed(ctl + "reset-failed kontrolle.service")
        time.sleep(12)
        machine.succeed(f"kill -SEGV {show('MainPID')}")
        time.sleep(10)
        entries = dumps()
        print(f"coredumpctl: {entries}")
        # an entry without a file is fine
        stored = [d for d in entries if "quickshell" in d["exe"] and d["corefile"] == "present"]
        assert not stored, f"core files of the bar: {stored}"

    def new_login():
        reset()
        one_bar_one_watcher_set()
        time.sleep(12)
        before = len(crash_entries())
        end_compositor()
        # long enough for many failed starts: more than systemd's default limit of 5 in 10 s
        time.sleep(30)
        state, restarts = show("ActiveState"), show("NRestarts")
        print(f"without a compositor: {state}, restarts {restarts}, crash folder entries {before} -> {len(crash_entries())}\n{processes()}")
        grown.append(len(crash_entries()) - before)
        assert state != "failed", "systemd gave up: " + show("Result")
        login()
        time.sleep(5)
        after_login()
        one_bar_one_watcher_set()

    def no_reports_without_compositor():
        assert grown == [0], f"new entries in Quickshell's crash folder while there was no compositor for 30 s: {grown}"

    def switch_from_old():
        reset()
        assert switch("alt") == ""
        reset()  # a login on the old desktop
        mako_is_the_service()
        machine.fail(ctl + "is-active leiste.service")
        # "Nicht stören" set in mako has to arrive in the bar
        makoctl = run + "/etc/profiles/per-user/vino/bin/makoctl mode"
        machine.succeed("rm -f /run/user/1000/bar-ruhe", f"{makoctl} -a dnd", f"{makoctl} | grep -x dnd")
        wrong = switch()
        print("after the switch: bar " + show("ActiveState") + ", mako processes " + procs("mako"))
        assert wrong == "", wrong
        bar_is_the_service()
        rc, took, out = send("nach dem Wechsel")
        assert rc == 0 and took < 10, f"exit {rc} after {took:.1f} s: {out}"
        bar_is_the_service()
        machine.succeed("test -e /run/user/1000/bar-ruhe")  # the bar is in "Nicht stören"
        machine.succeed("rm /run/user/1000/bar-ruhe")
        no_failed()

    def back_to_mako():
        bar_is_the_service()
        wrong = switch("mako")
        rc, took, out = send("zurueck zu mako")
        assert rc == 0 and took < 10, f"exit {rc} after {took:.1f} s: {out}"
        mako_is_the_service()
        assert wrong == "", wrong
        assert show("ActiveState") == "active", "the bar is " + show("ActiveState")
        no_failed()

    def back_to_old():
        assert switch() == ""
        reset()
        bar_is_the_service()
        wrong = switch("alt")
        rc, took, out = send("zurueck zum alten Desktop")
        assert rc == 0 and took < 10, f"exit {rc} after {took:.1f} s: {out}"
        mako_is_the_service()
        assert wrong == "", wrong
        assert procs("quickshell") == "0", "something of the new bar still runs:\n" + processes()
        no_failed()

    def hopeless_bar():
        dropin = "/home/vino/.config/systemd/user/leiste.service.d"
        quickshell = machine.succeed("sed -n 's/^ *exec \\([^ ]*quickshell[^ ]*\\) .*/\\1/p' $(sed -n 's/^ExecStart=//p' /home/vino/.config/systemd/user/leiste.service)").strip()
        assert quickshell, "no quickshell in the start script"
        machine.succeed(f"{run}mkdir -p {dropin}")
        machine.succeed(f"printf '[Service]\\nExecStart=\\nExecStart={quickshell} -p /nonexistent\\n' >{dropin}/kaputt.conf")
        machine.succeed(ctl + "daemon-reload", ctl + "stop leiste.service")
        try:
            for attempt in ["first", "second"]:
                rc, took, out = send(f"niemand da {attempt}")
                state = show("ActiveState") + "/" + show("SubState") + ", restarts " + show("NRestarts")
                assert rc != 0, "succeeded without a bar: " + out
                assert took < 5, f"{attempt} notify-send blocked {took:.1f} s (exit {rc}: {out.strip()}; leiste.service {state})"
        finally:
            machine.succeed(f"rm -r {dropin}")
            machine.succeed(ctl + "daemon-reload", ctl + "stop leiste.service", ctl + "reset-failed")

    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("test -s /home/vino/erste.rc", timeout=180)

    case("1 and 2a: after login the bar alone owns the name, notify-send works", after_login)
    case("2b: notify-send starts the stopped bar", stopped_bar)
    case("3a: after SIGKILL, SIGSEGV and a restart: back, one bar, one set of watchers", crashes)
    case("3b: no crash report of the bar on disk", no_crash_report)
    case("3c: no core file of the bar is stored", no_core_file)
    case("4a: compositor ends and starts again, one bar, one set of watchers", new_login)
    case("4b: no crash reports while there is no compositor", no_reports_without_compositor)
    case("5a: switch from the old desktop while mako runs", switch_from_old)
    reset()
    case("6: a bar that can never start does not block notify-send", hopeless_bar)

    # a clean bar generation again, whatever happened above
    switch()
    reset()
    case("5b: way back to mako (desktop.meldungen) while the bar runs", back_to_mako)
    case("5c: way back to the old desktop while the bar runs", back_to_old)

    assert not failures, "failed cases:\n" + "\n".join(failures)
  '';
}
