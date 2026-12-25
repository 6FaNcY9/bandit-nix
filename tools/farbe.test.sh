#!/usr/bin/env bash
# Test for tools/farbe with fake Home Manager generations and stub commands in a temp dir; the real home is never touched.
# Run: tools/farbe.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export T=$t HOME=$t/home XDG_STATE_HOME=$t/state XDG_RUNTIME_DIR=$t/run LC_ALL=C.UTF-8
unset XDG_CONFIG_HOME WAYLAND_DISPLAY TMUX_TMPDIR DBUS_SESSION_BUS_ADDRESS FARBE_SCOPE
hm=$XDG_STATE_HOME/home-manager/gcroots s=$XDG_STATE_HOME/farbe
mkdir -p "$t/stub" "$HOME" "$hm" "$XDG_RUNTIME_DIR"

stub() { cat >"$t/stub/$1"; chmod +x "$t/stub/$1"; } # stub <name>: stdin is the script
for c in tmux notify-send; do
  stub "$c" <<'EOF2'
#!/usr/bin/env bash
echo "$(basename "$0") $*" >>"$T/log"
EOF2
done
stub hyprctl <<'EOF2'
#!/usr/bin/env bash
if [[ $1 == instances ]]; then echo '[{"instance":"i1"}]'; else echo "hyprctl $*" >>"$T/log"; fi
EOF2
stub systemctl <<'EOF2'
#!/usr/bin/env bash
if [[ $* == *try-restart* ]]; then echo "systemctl $*" >>"$T/log"; exit "${KEYCHRON:-0}"; fi
echo "${UMBAU:-active}"
EOF2
# the build sandbox may itself sit in a service: run what follows "--"
stub systemd-run <<'EOF2'
#!/usr/bin/env bash
while [[ $1 != -- ]]; do shift; done
shift
exec "$@"
EOF2
stub rofi <<'EOF2'
#!/usr/bin/env bash
cat >"$T/rofi"
[[ -n ${PICK:-} ]] || exit 1
echo "$PICK"
EOF2
export PATH=$t/stub:$PATH

# gen <dir>: a generation whose activate behaves like Home Manager's (current-home is written last, only on success)
gen() {
  mkdir -p "$1"
  cat >"$1/activate" <<'EOF2'
#!/usr/bin/env bash
g=$(cd "$(dirname "$0")" && pwd -P)
echo "aktiviert $(basename "$g") $*" >>"$T/log"
[[ -e $T/langsam ]] && sleep 2
[[ -e $T/kaputt-$(basename "$g") ]] && exit 1
ln -sfn "$g" "$XDG_STATE_HOME/home-manager/gcroots/current-home"
EOF2
  chmod +x "$1/activate"
}
# basis <name>: a base generation with all palettes, as built by hosts/bandit/farben.nix
basis() {
  local f
  gen "$t/$1"; mkdir "$t/$1/specialisation"
  for f in dracula catppuccin bernstein nachtblau papier; do
    gen "$t/$1-$f"; ln -s "$t/$1-$f" "$t/$1/specialisation/$f"
  done
}
# umbau <name>: what home-manager-vino.service does: activate the base, then farbe --basis
umbau() { "$t/$1/activate"; : >"$t/log"; farbe --basis "$t/$1" 2>"$t/err"; }
farbe() { bash "$here/farbe" "$@"; }
no() { if "$@"; then echo "FAIL at line ${BASH_LINENO[0]}: unexpected: $*" >&2; exit 1; fi; } # no <cmd...>: must fail
jetzt() { [[ $(readlink "$hm/current-home") == "$t/$1" ]]; }
wechsel() { grep -c '^aktiviert' "$t/log" || true; }

# help works before anything exists; without a base there is nothing to switch
[[ $(farbe --hilfe | head -1) == "farbe – "* ]]
no farbe papier 2>"$t/err"; grep -q 'keine Farben' "$t/err"

# fresh base: Gruvbox, nothing extra activated
basis a; umbau a
[[ $(wechsel) == 0 && ! -e $s/wahl ]]; jetzt a
# reloading Hyprland may switch the laptop keyboard on again: its service decides anew, afterwards; a failure stops nothing
[[ $(grep -E '^(hyprctl|systemctl)' "$t/log") == $'hyprctl -i i1 reload config-only\nsystemctl --user try-restart keychron-laptop-kbd.service' ]]
KEYCHRON=1 umbau a
[[ $(farbe) == $'● Gruvbox (aktiv)\n○ Dracula\n○ Catppuccin\n○ Bernstein\n○ Nachtblau\n○ Papier' ]]

# switch without a terminal and without input: exit 0, driver version 1, live reload, state written
: >"$t/log"; out=$(farbe papier </dev/null)
[[ $out == "Farbe ist jetzt Papier."* && $out == *"Neu starten"* ]]
grep -qx 'aktiviert a-papier --driver-version 1' "$t/log"; [[ $(wechsel) == 1 && $(cat "$s/wahl") == papier ]]; jetzt a-papier
grep -qx 'hyprctl -i i1 reload config-only' "$t/log"; grep -qx "tmux source-file $HOME/.config/tmux/tmux.conf" "$t/log"
no grep -qE 'kill|restart' <(grep -vx 'systemctl --user try-restart keychron-laptop-kbd.service' "$t/log")
[[ $(farbe) == *'● Papier (aktiv)' ]]

# rebuild or boot: exactly one extra activation, from the new base
basis b; umbau b; jetzt b-papier; [[ $(wechsel) == 1 && ! -s $t/err ]]

# next: once around, from papier to papier
for f in gruvbox dracula catppuccin bernstein nachtblau papier; do farbe weiter >/dev/null; [[ $(cat "$s/wahl") == "$f" ]]; done
farbe gruvbox >/dev/null; jetzt b

# unknown name, two words
: >"$t/log"; no farbe lila >/dev/null 2>"$t/err"; grep -q 'lila kenne ich nicht. Es gibt: gruvbox, .*, papier\.$' "$t/err"; no farbe papier weiter 2>/dev/null
[[ $(wechsel) == 0 && $(cat "$s/wahl") == gruvbox ]]

# failed activation: non-zero, old palette back, old state kept
farbe nachtblau >/dev/null; : >"$t/log"; touch "$t/kaputt-b-papier"
no farbe papier 2>"$t/err"; grep -q 'Es bleibt Nachtblau' "$t/err"
[[ $(cat "$s/wahl") == nachtblau && $(tail -n +2 <(grep ^akt "$t/log")) == "aktiviert b-nachtblau --driver-version 1" ]]; jetzt b-nachtblau

# saved palette is broken at boot: warning, exit 0, Gruvbox, no loop, choice kept for the next rebuild
echo papier >"$s/wahl"; umbau b; jetzt b; [[ $(wechsel) == 2 && $(cat "$s/wahl") == papier ]]; grep -q 'zurück zu Gruvbox' "$t/err"
[[ $(farbe) == '● Gruvbox (aktiv)'* ]]

# corrupt state means Gruvbox
for w in '' lila '../../etc' $'\x01\x02' 'papier; ls'; do printf '%s' "$w" >"$s/wahl"; umbau b; jetzt b; [[ $(wechsel) == 0 ]]; done
mv "$s/wahl" "$t/weg"; mkdir "$s/wahl"; umbau b; jetzt b; rmdir "$s/wahl"

# a base without palettes (NixOS specialisation light): untouched, and no stale palette from the old base
farbe nachtblau >/dev/null; gen "$t/light"; umbau light; jetzt light; [[ $(wechsel) == 0 ]]
no farbe papier 2>"$t/err"; grep -q 'keine Farben' "$t/err"
umbau b; jetzt b-nachtblau

# two runs at once: the second one says so and changes nothing
touch "$t/langsam"; farbe gruvbox >/dev/null & sleep 0.7
no farbe nachtblau 2>"$t/err"; grep -q 'gerade schon' "$t/err"; wait $!
rm "$t/langsam"; [[ $(cat "$s/wahl") == gruvbox ]]; jetzt b
# a rebuild is running
UMBAU=activating no farbe nachtblau 2>"$t/err"; grep -q Umbau "$t/err"; jetzt b

# from a key (no terminal, but a desktop): rofi, the active one marked; Esc changes nothing
export WAYLAND_DISPLAY=wayland-1
: >"$t/log"; PICK=4 farbe >/dev/null; [[ $(sed -n 1p "$t/rofi") == '● Gruvbox (aktiv)' ]]; jetzt b-nachtblau
grep -q 'notify-send -a farbe Farbe Farbe ist jetzt Nachtblau' "$t/log"
: >"$t/log"; PICK='' farbe; PICK=-1 farbe; PICK=6 farbe; [[ $(wechsel) == 0 ]]; jetzt b-nachtblau

echo "farbe: ok"
