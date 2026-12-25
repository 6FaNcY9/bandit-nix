{
  pkgs,
  bandit,
  ...
}: let
  lage = pkgs.writers.writePython3Bin "lage" {flakeIgnore = ["E501"];} (builtins.readFile ../../../../tools/lage.py);
  pult = pkgs.writers.writePython3Bin "pult" {flakeIgnore = ["E501"];} (builtins.readFile ../../../../tools/pult.py);
  wie = pkgs.writers.writePython3Bin "wie" {flakeIgnore = ["E501"];} (builtins.readFile ../../../../tools/wie.py);
  liefern = pkgs.writeShellApplication {
    name = "liefern";
    # The queued scripts inherit this PATH: no util-linux here, its mount and su would hide the system's setuid ones.
    # flock, git, gpg and sudo come from the system.
    runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.gnugrep];
    text = builtins.readFile ../../../../tools/liefern;
  };
  wt = pkgs.writeShellApplication {
    name = "wt";
    runtimeInputs = [pkgs.git pkgs.coreutils pkgs.gnugrep];
    text = builtins.readFile ../../../../tools/wt;
  };
  # Home sweep with manifest and undo (tools/aufraeumen, spec docs/specs/2026-12-18-werkbank-arbeit-design.md).
  aufraeumen = pkgs.writeShellApplication {
    name = "aufraeumen";
    runtimeInputs = with pkgs; [coreutils findutils gnugrep gnused gawk git];
    text = builtins.readFile ../../../../tools/aufraeumen;
  };
  # One named Claude session per folder in tmux, HEAD that delegates (tools/arbeit, same spec).
  arbeit = pkgs.writeShellApplication {
    name = "arbeit";
    runtimeInputs = with pkgs; [coreutils findutils gnugrep gnused gawk git jq fzf tmux util-linux];
    text = builtins.readFile ../../../../tools/arbeit;
  };
  mc = pkgs.writeShellApplication {
    name = "mc";
    runtimeInputs = [pkgs.git pkgs.coreutils pkgs.gnused pkgs.gawk pkgs.openssh];
    text = builtins.readFile ../../../../tools/mc;
  };
  auslagern = pkgs.writeShellApplication {
    name = "auslagern";
    runtimeInputs = with pkgs; [openssh curl jq gnutar rsync coreutils gawk gnugrep];
    # SC2029: the remote command lines are built client-side on purpose; hash and size are regex-checked first.
    excludeShellChecks = ["SC2029"];
    text = builtins.readFile ../../../../tools/auslagern/auslagern;
  };
  # The Cockpit pane: lage on top, below it the shared tmux session "sicht" (also zeig's) for deploys, sudo,
  # the finger and code Claude shows (kitty splits).
  cockpitSession = pkgs.writeText "cockpit-session" ''
    layout splits
    launch --title lage ${lage}/bin/lage
    launch --location=hsplit --bias=25 --title shell ${pkgs.tmux}/bin/tmux new-session -A -s sicht
  '';
in {
  home = {
    file = {
      "Pictures/Screenshots/.keep".text = "";

      # ─── Region screenshot: select, then draw in satty; Enter copies + saves ───
      # grim + slurp instead of Flameshot: Flameshot 14 must capture through the
      # portal on Hyprland, about 0.8 s before its overlay even appears.
      ".local/bin/hypr-screenshot" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          set -euo pipefail
          dir="${bandit.workstation.homeDirectory}/Pictures/Screenshots"
          mkdir -p "$dir"
          region=$(${pkgs.slurp}/bin/slurp -d) || exit 0 # Esc cancels the selection
          ${pkgs.grim}/bin/grim -g "$region" - |
            ${pkgs.satty}/bin/satty --filename - \
              --output-filename "$dir/%Y-%m-%d_%H-%M-%S.png" \
              --copy-command ${pkgs.wl-clipboard}/bin/wl-copy \
              --actions-on-enter save-to-clipboard --save-after-copy --early-exit
        '';
      };

      # ─── Cockpit browser (Mod+Shift+B): own Brave profile, DevTools on 127.0.0.1:9222 only ───
      # --class sets the Wayland app_id too (checked: cockpit-browser), so the "web" rule does not move it.
      ".local/bin/cockpit-browser" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          set -euo pipefail
          addr=$(hyprctl clients -j | ${pkgs.jq}/bin/jq -r 'first(.[] | select(.class == "cockpit-browser") | .address) // empty')
          if [ -n "$addr" ]; then
            hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
          else
            setsid -f ${pkgs.brave}/bin/brave --user-data-dir="$HOME/.local/share/cockpit-browser" --class=cockpit-browser \
              --remote-debugging-address=127.0.0.1 --remote-debugging-port=9222 >/dev/null 2>&1
          fi
        '';
      };

      # ─── Cockpit (fallback by hand; Mod+C is arbeit head since 2026-12-18): one kitty on tmux session "sicht" with a plain zsh; ccraw there adds Claude above
      # and keeps the shell below for zeig (zeig types into its {bottom} pane) ───
      ".local/bin/cockpit" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          # cockpit [DIR | --pick]: one tmux window per project in session "sicht", a shell in DIR.
          # No DIR: window "zeig" in $HOME. --pick asks with rofi.
          set -euo pipefail
          export TMUX_TMPDIR=''${TMUX_TMPDIR:-''${XDG_RUNTIME_DIR:-/tmp}} # as in the shells (programs.tmux.secureSocket); Hyprland's env lacks it: else a second tmux server
          tmux=''${COCKPIT_TMUX:-${pkgs.tmux}/bin/tmux}
          kitty=''${COCKPIT_KITTY:-${pkgs.kitty}/bin/kitty}
          rofi=''${COCKPIT_ROFI:-rofi}
          src=''${COCKPIT_SRC:-$HOME/src}
          s=sicht
          addr=$(hyprctl clients -j | ${pkgs.jq}/bin/jq -r 'first(.[] | select(.class == "cockpit") | .address) // empty')
          if [ $# -eq 0 ] && [ -n "$addr" ]; then
            hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
            exit 0
          fi
          if [ "''${1:-}" = --pick ]; then
            # main checkouts in ~/src (a worktree's .git is a file) and the lab folders in ~/src/sec/{re,ctf,live}
            name=$(
              for d in "$src"/*/; do if [ -d "$d.git" ]; then basename "$d"; fi; done
              for d in "$src"/sec/re/*/ "$src"/sec/ctf/*/ "$src"/sec/live/*/; do if [ -d "$d" ]; then d=''${d%/}; echo "''${d#"$src"/}"; fi; done
            )
            name=$(printf '%s\n' "$name" | "$rofi" -dmenu -p Cockpit) || exit 0
            [ -n "$name" ] || exit 0
            set -- "$src/$name"
          fi
          dir=$HOME w=zeig
          if [ $# -gt 0 ]; then
            dir=$(realpath "$1")
            w=$(basename "$dir" | tr '.:' '__') # tmux reads . and : in a target as pane and window separators
          fi
          $tmux has-session -t $s 2>/dev/null || $tmux new-session -d -s $s -x 200 -y 50
          $tmux list-windows -t $s -F "#W" | grep -qxF "$w" || $tmux new-window -d -t $s -n "$w" -c "$dir"
          $tmux select-window -t "$s:$w"
          if [ -n "$addr" ]; then
            hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
          else
            setsid -f "$kitty" --class cockpit $tmux attach -t $s >/dev/null 2>&1
          fi
        '';
      };

      ".local/bin/lage".source = "${lage}/bin/lage";
      # The owner's deploy queue (tools/liefern). force: a hand-placed copy from before the rebuild is replaced.
      ".local/bin/liefern" = {
        source = "${liefern}/bin/liefern";
        force = true;
      };
      # Branch worktrees under <repo>/.worktrees and the sweep of shipped branches (tools/wt), for every repo.
      ".local/bin/wt".source = "${wt}/bin/wt";
      # Loose files out of ~ into ~/Eingang/<date>, dry run by default (tools/aufraeumen).
      ".local/bin/aufraeumen".source = "${aufraeumen}/bin/aufraeumen";
      # Named Claude sessions per project in tmux, HEAD, picker (tools/arbeit; keys in modules/shared/tmux.conf).
      ".local/bin/arbeit".source = "${arbeit}/bin/arbeit";
      # Minecraft on bandit-lab on/off through liefern (tools/mc, docs/minecraft-pause.md).
      ".local/bin/mc".source = "${mc}/bin/mc";
      # The owner's control desk: one screen from lagebild + wrappers (tools/pult.py, docs/steuerpult.md).
      ".local/bin/pult".source = "${pult}/bin/pult";
      # `wie WORT` finds the owner's tool in the registry (tools/wie.py, tools/werkzeuge.txt, checks.werkzeuge).
      ".local/bin/wie".source = "${wie}/bin/wie";
      ".config/wie/werkzeuge.txt".source = ../../../../tools/werkzeuge.txt;
      ".config/wie/werkzeuge.ausnahmen".source = ../../../../tools/werkzeuge.ausnahmen;
      # Headless-Chrome jobs on the first free cluster node (tools/auslagern).
      ".local/bin/auslagern".source = "${auslagern}/bin/auslagern";
      # Former loose scripts, kept as plain files (not writeShellApplication: its strict mode would change them).
      # force: the hand-placed copy from before the rebuild is replaced.
      ".local/bin/idee" = {
        source = ../../../../tools/idee;
        executable = true;
        force = true;
      };
      ".local/bin/zeig" = {
        source = ../../../../tools/zeig;
        executable = true;
        force = true;
      };
      ".local/bin/sieb" = {
        source = ../../../../tools/sieb;
        executable = true;
        force = true;
      };
      ".local/bin/vorlesen" = {
        source = ../../../../tools/vorlesen;
        executable = true;
        force = true;
      };
      ".local/bin/vorlesen-stopp" = {
        source = ../../../../tools/vorlesen-stopp;
        executable = true;
        force = true;
      };

      # ─── Cockpit (Mod+C): master layout with a log pane, per workspace ───
      ".local/bin/hypr-cockpit" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          # Spike, Hyprland 0.56.2: a workspace_rule with layout re-tiles a live workspace at once, so Cockpit is per workspace.
          set -euo pipefail
          jq=${pkgs.jq}/bin/jq
          kitty=''${HYPR_COCKPIT_KITTY:-${pkgs.kitty}/bin/kitty}
          dir="''${XDG_RUNTIME_DIR:-/tmp}/hypr-cockpit"
          ws=$(hyprctl activeworkspace -j)
          id=$($jq .id <<<"$ws")
          # Empty workspace or a fullscreen window: nothing to do.
          [ "$($jq '.windows > 0 and (.hasfullscreen | not)' <<<"$ws")" = true ] || exit 0
          set_layout() { hyprctl eval "hl.workspace_rule({ workspace = \"$id\", layout = \"$1\" })" >/dev/null; }
          clients=$(hyprctl clients -j)

          # A state file without the master layout is stale: a config reload drops the rule.
          if [ -e "$dir/$id" ] && [ "$($jq -r .tiledLayout <<<"$ws")" = master ]; then
            set_layout dwindle
            $jq -r --argjson id "$id" '.[] | select(.workspace.id == $id and .class == "cockpit-log") | .address' <<<"$clients" |
              while read -r addr; do
                hyprctl dispatch "hl.dsp.window.close({ window = \"address:$addr\" })" >/dev/null
              done
            rm -f "$dir/$id"
          else
            # Only floating windows: nothing to tile, and a full-size log would become the only tile.
            read -r slots logs < <($jq -r --argjson id "$id" '
              [.[] | select(.workspace.id == $id and (.floating | not))]
              | "\([.[] | select(.class != "cockpit-log") | .grouped[0] // .address] | unique | length) \([.[] | select(.class == "cockpit-log")] | length)"
            ' <<<"$clients")
            [ "$slots" -gt 0 ] || exit 0
            set_layout master
            # The work window (most recently focused tiled non-log window) becomes master, never the log pane.
            # ignoremaster: a focused master stays; "master" would swap it out again.
            work=$($jq -r --argjson id "$id" '
              [.[] | select(.workspace.id == $id and (.floating | not) and (.hidden | not) and .class != "cockpit-log")]
              | sort_by(.focusHistoryID) | .[0].address // empty
            ' <<<"$clients")
            pid=
            if [ -n "$work" ]; then
              hyprctl dispatch "hl.dsp.focus({ window = \"address:$work\" })" >/dev/null
              hyprctl dispatch 'hl.dsp.layout("swapwithmaster ignoremaster")' >/dev/null
              pid=$($jq -r --arg a "$work" '.[] | select(.address == $a) | .pid' <<<"$clients")
            fi
            claude=0
            [[ $pid =~ ^[0-9]+$ ]] && "${lage}/bin/lage" --probe "$pid" 2>/dev/null && claude=1
            # The work window runs Claude: every other tiled window joins its tab group (the master is left),
            # so the pane (lage and its shell) has the whole right column; also after a reload left the pane open.
            if ((claude)); then
              $jq -r --argjson id "$id" --arg a "$work" '
                [.[] | select(.address == $a) | .grouped[], $a] as $mine
                | .[] | select(.workspace.id == $id and (.floating | not) and .class != "cockpit-log")
                | .address | select(IN($mine[]) | not)
              ' <<<"$clients" |
                while read -r addr; do
                  hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
                  hyprctl dispatch 'hl.dsp.window.move({ into_or_create_group = "left" })' >/dev/null
                done
              hyprctl dispatch "hl.dsp.focus({ window = \"address:$work\" })" >/dev/null
              [ "$logs" -gt 0 ] || setsid -f "$kitty" --class cockpit-log --session ${cockpitSession} >/dev/null 2>&1
            # One tiled window or group alone and no log yet: add the log pane (opens right).
            elif [ "$slots" -le 1 ] && [ "$logs" -eq 0 ]; then
              setsid -f "$kitty" --class cockpit-log journalctl -f >/dev/null 2>&1
            fi
            mkdir -p "$dir"
            touch "$dir/$id"
          fi
        '';
      };

      # ─── Pong right (Mod+Shift+H): the phone mirror (scrcpy via `handy`) as the right column, work window left ───
      # It joins the right column next to a cockpit-log pane instead of replacing it: no lage/shell is closed.
      ".local/bin/hypr-pong" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          set -euo pipefail
          jq=${pkgs.jq}/bin/jq
          dir="''${XDG_RUNTIME_DIR:-/tmp}/hypr-cockpit" # shared with hypr-cockpit: a config reload keeps master here
          id=$(hyprctl activeworkspace -j | $jq .id)
          set_layout() { hyprctl eval "hl.workspace_rule({ workspace = \"$id\", layout = \"$1\" })" >/dev/null; }
          dsp() { hyprctl dispatch "$1" >/dev/null; }
          find_pong() { hyprctl clients -j | $jq -r 'first(.[] | select(.class | test("^(.scrcpy-wrapped|scrcpy)$"))) | "\(.address) \(.workspace.id) \(.floating)"'; }

          read -r addr ws floating < <(find_pong) || true
          # On here and tiled: back to workspace 9 floating (rules.nix), dwindle unless a cockpit-log stays.
          if [ "''${ws:-}" = "$id" ] && [ "$floating" = false ]; then
            dsp "hl.dsp.window.move({ workspace = 9, follow = false, window = \"address:$addr\" })"
            dsp "hl.dsp.window.float({ action = \"enable\", window = \"address:$addr\" })"
            if ! hyprctl clients -j | $jq -e --argjson id "$id" 'any(.[]; .workspace.id == $id and .class == "cockpit-log")' >/dev/null; then
              set_layout dwindle
              rm -f "$dir/$id"
            fi
            exit 0
          fi

          # The work window: the most recently focused tiled window here, before scrcpy can take focus.
          work=$(hyprctl clients -j | $jq -r --argjson id "$id" '
            [.[] | select(.workspace.id == $id and (.floating | not) and (.hidden | not) and .class != "cockpit-log")]
            | sort_by(.focusHistoryID) | .[0].address // empty')
          if [ -z "''${addr:-}" ]; then
            setsid -f handy >/dev/null 2>&1
            for _ in $(seq 60); do # scrcpy needs a few seconds over the tailnet
              sleep 0.25
              read -r addr ws floating < <(find_pong) || true
              [ -n "''${addr:-}" ] && break
            done
            if [ -z "''${addr:-}" ]; then
              ${pkgs.libnotify}/bin/notify-send -t 4000 "Handy" "Kein scrcpy-Fenster: Handy erreichbar? (handy im Terminal testen)"
              exit 1
            fi
          fi
          dsp "hl.dsp.window.move({ workspace = $id, follow = false, window = \"address:$addr\" })"
          dsp "hl.dsp.window.float({ action = \"disable\", window = \"address:$addr\" })"
          set_layout master
          mkdir -p "$dir"
          touch "$dir/$id"
          # ignoremaster: a work window that already is master stays there.
          if [ -n "$work" ]; then
            dsp "hl.dsp.focus({ window = \"address:$work\" })"
            dsp 'hl.dsp.layout("swapwithmaster ignoremaster")'
          fi
        '';
      };

      # ─── Werkbank (Mod+W): the KI pane runs Claude; when it is missing or fails, freecode on offer ───
      ".local/bin/ki" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          # a tmux server started from a Claude session passes CLAUDECODE on, and Claude then refuses to start
          unset CLAUDECODE
          rc=127
          if command -v claude >/dev/null; then
            claude "$@" && exit 0
            rc=$?
          fi
          log=''${XDG_STATE_HOME:-$HOME/.local/state}/ki.log
          { printf '%(%F %T)T claude rc=%s\n' -1 "$rc" >>"$log"; } 2>/dev/null
          echo "Claude geht gerade nicht (Fehler $rc, Log: $log). Enter = freecode (privat, gratis), n = Ende"
          read -r answer || exit 0
          [ "$answer" = n ] && exit 0
          exec freecode
        '';
      };

      # The werkbank's one-line strip: newest finding on the newest lage board, open liefern entries.
      ".local/bin/lage-zeile" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          line() {
            local board fund n
            board=$(ls -t "$HOME"/.local/state/lage/*.md 2>/dev/null | head -1)
            fund=$([ -n "$board" ] && sed -n '/^## Funde/,/^## /{/^- /p}' "$board" | tail -1 | sed 's/^- [0-9-]* [0-9:]* //')
            if command -v liefern >/dev/null; then
              n="$(liefern -n 2>/dev/null | grep -c '^[0-9]*\. ') offen"
            else
              n="–"
            fi
            echo "LAGE │ Fund: ''${fund:-–} │ liefern: $n │ Taste: lage = groß"
          }
          if [ "''${1:-}" = --once ]; then line; exit 0; fi
          while :; do
            printf '\033[H\033[2J%s' "$(line)"
            sleep 10
          done
        '';
      };

      # ─── Werkbank (Mod+W): pick a project, one kitty window: nvim | KI over Shell, tabs Git/Dateien/Tests ───
      ".local/bin/werkbank" = {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          set -euo pipefail
          export TMUX_TMPDIR=''${TMUX_TMPDIR:-''${XDG_RUNTIME_DIR:-/tmp}} # as in the shells (programs.tmux.secureSocket); Hyprland's env lacks it: else a second tmux server
          kitty=''${WERKBANK_KITTY:-${pkgs.kitty}/bin/kitty}
          rofi=''${WERKBANK_ROFI:-rofi}
          src=''${WERKBANK_SRC:-$HOME/src}
          if [ $# -gt 0 ]; then
            dir=$1
          else
            # Main checkouts only: a worktree's .git is a file.
            name=$(for d in "$src"/*/; do if [ -d "$d.git" ]; then basename "$d"; fi; done | "$rofi" -dmenu -p Projekt) || exit 0
            [ -n "$name" ] || exit 0
            dir=$src/$name
          fi
          dir=$(realpath "$dir")
          bin=$HOME/.local/bin
          session="''${XDG_RUNTIME_DIR:-/tmp}/werkbank-$(basename "$dir").session"
          # shortcut: kitty expands $VARS in the cd line, so a dir name with "$" breaks; rename such a dir.
          cat >"$session" <<SESSION
          new_tab Code
          layout splits
          cd $dir
          launch --title Code --var werkbank=code nvim .
          focus
          launch --location=vsplit --bias=40 --title KI $bin/ki
          launch --location=hsplit --title Shell ${pkgs.tmux}/bin/tmux new-session -A -s sicht
          launch --location=hsplit --bias=5 --next-to=var:werkbank=code --title Lage $bin/lage-zeile
          new_tab Git
          cd $dir
          launch ${pkgs.lazygit}/bin/lazygit
          new_tab Dateien
          cd $dir
          launch ${pkgs.yazi}/bin/yazi
          new_tab Tests
          cd $dir
          launch
          SESSION
          setsid -f "$kitty" --class werkbank --session "$session" >/dev/null 2>&1
        '';
      };
    };

    packages = [
      pkgs.grim
      pkgs.slurp
      pkgs.wl-clipboard
      pkgs.cliphist
      pkgs.libnotify
      pkgs.playerctl
      pkgs.brightnessctl
      pkgs.networkmanagerapplet
      pkgs.less
    ];
  };

  # Cockpit (hypr-cockpit): a reload (nh os switch) drops the runtime workspace rules; workspaces with a
  # state file get their master layout back while the config loads, so the Cockpit stays as it was.
  wayland.windowManager.hyprland.extraConfig = ''
    do
      local dir = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/hypr-cockpit/"
      for id = 1, 10 do
        local f = io.open(dir .. id, "r")
        if f then
          f:close()
          hl.workspace_rule({ workspace = tostring(id), layout = "master" })
        end
      end
    end
  '';
}
