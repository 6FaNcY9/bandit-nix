#!/usr/bin/env bash
# Test for modules/shared/tmux.conf: the arbeit keys exist when ~/.local/bin/arbeit does, the file still loads
# without it (bandit-lab, bandit-pi), and the older keys stay. A real tmux on a private socket.
# Run: tools/tmux-conf.test.sh [modules/shared/tmux.conf]
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
conf=$(realpath "${1:-$here/../modules/shared/tmux.conf}")
t=$(mktemp -d)
export TMUX_TMPDIR=$t
unset TMUX
trap 'tmux -L aussen kill-server 2>/dev/null || true; tmux -L arbeit-test kill-server 2>/dev/null || true; rm -rf "$t"' EXIT
mkdir -p "$t/mit/.local/bin" "$t/ohne"
printf '#!/bin/sh\nexit 0\n' >"$t/mit/.local/bin/arbeit"
printf '#!/bin/sh\necho "tafel $1" >>"%s/log"\n' "$t" >"$t/mit/.local/bin/tafel"
chmod +x "$t/mit/.local/bin/arbeit" "$t/mit/.local/bin/tafel"
keys() { HOME=$1 tmux -L arbeit-test -f "$conf" start-server \; list-keys -T root; tmux -L arbeit-test kill-server 2>/dev/null || true; }

with=$(keys "$t/mit")
for k in M-m M-s M-a M-g M-e M-r M-0 M-z M-n M-x; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: $k missing"; exit 1; }
done
# the list fills the screen of a phone, elsewhere it leaves a margin; the same from the menu
grep -E 'M-s +if-shell -F .*client_width.*display-popup -E -h "100%" -w "100%" .*arbeit wahl.*display-popup -E -h "80%" -w "90%" .*arbeit wahl' <<<"$with" >/dev/null || { echo "FAIL: M-s: $(grep 'M-s ' <<<"$with")"; exit 1; }
for m in "s arbeit wahl" "a arbeit wahl --claude" "g tafel git" "e tafel einsatz" "r tafel rechner"; do
  grep -E "M-${m%% *} +if-shell -F .*client_width.*display-popup -E -h \"100%\" -w \"100%\" .*/${m#* }\".*display-popup -E -h \"80%\" -w \"90%\" .*/${m#* }\"" <<<"$with" >/dev/null || { echo "FAIL: M-${m%% *}: $(grep "M-${m%% *} " <<<"$with")"; exit 1; }
  # the same in both forms of the menu
  [[ $(grep 'M-m ' <<<"$with" | grep -oE "client_width.{1,30}100%,90%.{1,60}client_height.{1,12}100%,80%\} '~/.local/bin/${m#* }'" | wc -l) == 2 ]] || { echo "FAIL: the menu opens ${m#* } in another size"; exit 1; }
done
grep -qE 'M-z +switch-client -l' <<<"$with"
# the older keys stay
for k in M-t M-w M-Left M-Right M-Enter M-d M-o M-h M-j M-k M-l; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: old key $k gone"; exit 1; }
done
# the window title is the session name: the desktop bar finds a session by it
titel=$(tmux -L arbeit-test -f "$conf" start-server \; show-options -g; tmux -L arbeit-test kill-server 2>/dev/null || true)
grep -qx 'set-titles on' <<<"$titel"
grep -qxE 'set-titles-string "?#S"?' <<<"$titel"
# without arbeit (server tmux): loads, no arbeit keys
without=$(keys "$t/ohne")
grep -qE 'bind-key +-T root +M-t ' <<<"$without"
grep -qE 'bind-key +-T root +M-[sager] ' <<<"$without" && { echo "FAIL: a menu without arbeit and tafel"; exit 1; }
# the menu: every letter in it is also bound with Alt (it teaches the keys), except f, b and +; Enter must stay free to pick a row
grep -qE 'M-m +source-file .*display-menu ' <<<"$without"
grep -qE 'M-x +display-popup .*arbeit _zu' <<<"$with"
grep -qE 'M-x +confirm-before ' <<<"$without" || { echo "FAIL: M-x without arbeit"; exit 1; }
grep -E 'M-m .*display-menu ' <<<"$without" | grep -qE '" Enter ' && { echo "FAIL: Enter is a menu key"; exit 1; }
for k in s a g e r 0 n z x t w Left Right d o; do
  grep -qE "bind-key +-T root +M-$k " <<<"$with" || { echo "FAIL: menu letter $k has no Alt key"; exit 1; }
done
# session rows only where arbeit is installed
zeilen() { HOME=$1 tmux -L arbeit-test -f "$conf" new-session -d \; run-shell 'sleep 0.3' \; display -p '#{?@arbeit,da,weg}'; tmux -L arbeit-test kill-server 2>/dev/null || true; }
[[ $(zeilen "$t/mit") == da ]]
[[ $(zeilen "$t/ohne") == weg ]]

# Alt+s, and s in the menu of Alt+m, pressed in a real client: always the picker in the terminal, also on the desktop while the bar
# listens (the owner, 2026-12-25; the bar's list is Super+C). hyprctl is a stub; the tmux server itself has no desktop.
mkdir -p "$t/stub"
printf '#!/bin/sh\nif [ "$1" = dispatch ]; then echo menue >>"%s/log"; else cat "%s/leiste"; fi\n' "$t" "$t" >"$t/stub/hyprctl"
printf '#!/bin/sh\n[ "$1" = _menue ] || { echo "$1" >>"%s/log"; exit 0; }\nexec bash "%s" "$@"\n' "$t" "$here/arbeit" >"$t/mit/.local/bin/arbeit"
chmod +x "$t/stub/hyprctl"
taste() { # taste BAR KEYS ENV...: a client with ENV presses KEYS; prints what came of it
  local tasten k i
  echo "$1" >"$t/leiste"
  read -ra tasten <<<"$2"
  shift 2
  : >"$t/log"
  env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE HOME="$t/mit" PATH="$t/stub:$PATH" ARBEIT_STATE="$t/state" \
    tmux -L arbeit-test -f "$conf" new-session -d -s innen 'sleep 60'
  env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u SSH_CONNECTION -u SSH_CLIENT -u SSH_TTY tmux -L aussen -f /dev/null new-session -d -x 100 -y 40 \
    env -u TMUX "$@" tmux -L arbeit-test attach -t innen
  for ((i = 0; i < 50; i++)); do [[ -z $(tmux -L arbeit-test list-clients) ]] || break; sleep 0.1; done
  for k in "${tasten[@]}"; do sleep 0.3; tmux -L aussen send-keys "$k"; done
  for ((i = 0; i < 50; i++)); do [[ ! -s $t/log ]] || break; sleep 0.1; done
  sleep 0.3 # not both
  tmux -L aussen kill-server
  tmux -L arbeit-test kill-server
  paste -sd' ' "$t/log"
}
da="quickshell:sitzungen -> Menü" hier=(WAYLAND_DISPLAY=wayland-1 HYPRLAND_INSTANCE_SIGNATURE=x)
for k in M-s "M-m s"; do
  for fall in "wahl|$da|" "wahl|none|" "wahl|$da|SSH_CONNECTION=192.0.2.7 1 192.0.2.8 22"; do
    IFS='|' read -r soll leiste ssh <<<"$fall"
    ist=$(taste "$leiste" "$k" "${hier[@]}" ${ssh:+"$ssh"})
    [[ $ist == "$soll" ]] || { echo "FAIL: $k with '$leiste' '$ssh': '$ist', expected '$soll'"; exit 1; }
  done
done
[[ $(taste "$da" M-s TERM=xterm) == wahl ]] || { echo "FAIL: a client without a desktop got the menu"; exit 1; }

# The menu itself, and closing with it, in a real client. HOME decides whether arbeit is there; the sessions are the test's own.
printf '#!/bin/sh\nexec bash "%s" "$@"\n' "$here/arbeit" >"$t/mit/.local/bin/arbeit"
innen() { tmux -L arbeit-test "$@"; }
sieht() { for ((i = 0; i < 80; i++)); do ! tmux -L aussen capture-pane -p | grep -F -- "$1" >/dev/null || return 0; sleep 0.1; done; echo "FAIL: '$1' not on screen (line ${BASH_LINENO[0]}):"; tmux -L aussen capture-pane -p; exit 1; }
druecke() { sleep 0.3; tmux -L aussen send-keys "$@"; }
auf() { # auf HOME: sessions eins, zwei and drei; the client was in zwei and shows drei
  for s in eins zwei drei; do
    env -u WAYLAND_DISPLAY HOME="$1" PATH="$t/stub:$PATH" ARBEIT_STATE="$t/state" ARBEIT_SOCKET=arbeit-test ARBEIT_SESSIONS="$t/keine" CLAUDECODE=1 \
      tmux -L arbeit-test -f "$conf" new-session -d -s "$s" 'sleep 60'
  done
  tmux -L aussen -f /dev/null new-session -d -x "${2:-100}" -y "${3:-30}" env -u TMUX tmux -L arbeit-test attach -t zwei
  for ((i = 0; i < 50; i++)); do [[ -z $(innen list-clients) ]] || break; sleep 0.1; done
  innen switch-client -c "$(innen list-clients -F '#{client_name}')" -t drei
}
zu() { # returns when the server is gone: the next one on its socket would meet the dying one
  local p i
  p=$(innen display -p '#{pid}')
  tmux -L aussen kill-server; innen kill-server
  for ((i = 0; i < 100; i++)); do [[ -e /proc/$p ]] || return 0; sleep 0.05; done
}
weg() { for ((i = 0; i < 50; i++)); do innen has-session -t "=$1" 2>/dev/null || break; sleep 0.1; done; [[ $(innen list-sessions -F '#S' | paste -sd' ') == "$2" && $(innen list-clients -F '#{client_session}') == "$3" ]] || { echo "FAIL: after closing $1: $(innen list-sessions; innen list-clients)"; exit 1; }; }
auf "$t/mit"
druecke M-m
for z in "│ MENÜS " "Sitzungen  *(s)" "Claude: was sie tun und fragen  *(a)" "Git: Stand vom Code  *(g)" "Einsatz: Ziel, VPN, Adressen  *(e)" "Rechner: Ports, Bau, Dienste  *(r)" \
  "│ SPRINGEN " "Nächste, die auf dich wartet  *(n)" "Zurück zur letzten  *(z)" "HEAD  *(0)" "Diese Sitzung schließen  *(x)" "Fenster und Teilen ▸  *(f)" "Nach oben blättern (q beendet)  *(b)"; do
  sieht "Nach oben"
  tmux -L aussen capture-pane -p | grep -- "$z" >/dev/null || { echo "FAIL: menu row '$z'"; tmux -L aussen capture-pane -p; exit 1; }
done
[[ $(tmux -L aussen capture-pane -p | grep -c 'Diese Sitzung') == 1 ]]
[[ $(tmux -L aussen capture-pane -p | grep -cE '[│├┌└]') == 17 ]] || { echo "FAIL: the menu is higher than 17"; exit 1; }
# behind f: windows and panes
druecke f
for z in "│ FENSTER " "Neues Fenster  *(t)" "Fenster schließen  *(w)" "Ein Fenster zurück ←  *(Left)" "Ein Fenster weiter →  *(Right)" "│ TEILEN " "Rechts daneben (Alt+Enter)  *(+)" "Darunter  *(d)" "Zum nächsten Teil  *(o)"; do
  sieht "Zum nächsten Teil"
  tmux -L aussen capture-pane -p | grep -- "$z" >/dev/null || { echo "FAIL: menu row '$z'"; tmux -L aussen capture-pane -p; exit 1; }
done
[[ $(tmux -L aussen capture-pane -p | grep -cE '[│├┌└]') == 12 ]]
druecke +; for ((i = 0; i < 50; i++)); do [[ $(innen list-panes -t =drei: | wc -l) != 2 ]] || break; sleep 0.1; done
[[ $(innen list-panes -t =drei: | wc -l) == 2 ]] || { echo "FAIL: + does not split"; exit 1; }
innen kill-pane -t =drei:
druecke M-m
druecke x; sieht "Sitzung drei schließen? [j/N]"; druecke n; sleep 0.5
innen has-session -t =drei
druecke M-x; sieht "Sitzung drei schließen? [j/N]"; druecke j; weg drei "eins zwei" zwei
druecke M-m; sieht "SPRINGEN"; druecke x; sieht "Sitzung zwei schließen? [j/N]"; druecke j; weg zwei eins eins
zu
# without arbeit (a server), and on the narrow screen of a phone
auf "$t/ohne" 45
druecke M-m; sieht "Diese Sitzung"
tmux -L aussen capture-pane -p | grep -E 'HEAD|Andere|wartet' && { echo "FAIL: arbeit rows on a server"; exit 1; }
druecke x; sieht "schließen? (j/n)"; druecke n; sleep 0.3; innen has-session -t =drei
druecke M-x; sieht "Sitzung drei schließen? (j/n)"; druecke j; weg drei "eins zwei" "$(innen list-clients -F '#{client_session}')"
zu
auf "$t/mit" 45; druecke M-m; sieht "Nach oben blättern (q beendet) (b)"; sieht "│ MENÜS"; sieht "auf dich wartet   (n)"; sieht "Diese Sitzung schließen        (x)"; druecke Escape; druecke M-x; sieht "Sitzung drei schließen?"; druecke j; weg drei "eins zwei" zwei; zu

# a low terminal: the same rows without headings and lines; a very low one says so instead of showing nothing; a letter works there too
auf "$t/mit" 100 18; druecke M-m; sieht "Nach oben blättern"
bild=$(tmux -L aussen capture-pane -p)
[[ $(grep -cE '[│├┌└]' <<<"$bild") == 13 && $(grep -oE '\([a-z0-9]\)' <<<"$bild" | paste -sd' ') == "(s) (a) (g) (e) (r) (n) (z) (0) (x) (f) (b)" ]] || { echo "FAIL: the low menu"; echo "$bild"; exit 1; }
: >"$t/log"; druecke g; for ((i = 0; i < 50; i++)); do [[ ! -s $t/log ]] || break; sleep 0.1; done; [[ $(cat "$t/log") == "tafel git" ]]
zu
auf "$t/mit" 100 12; druecke M-m; sieht "Fenster zu niedrig für das Menü. Alt+S geht immer."; zu

# tmux counts the bytes of a name with its styles and marks what it cuts with ">": none, on a phone and where the colours begin
for b in 45 69 70; do
  auf "$t/mit" "$b"
  for f in sitzung fenster teilen achtung; do innen set -g "@$f" '#abcdef'; done
  for k in M-m f; do
    druecke "$k"; sieht "$([[ $k == f ]] && echo TEILEN || echo SPRINGEN)"
    tmux -L aussen capture-pane -p | grep -E '> +\(|>[│ ]*$' && { echo "FAIL: a cut name at $b columns"; exit 1; }
  done
  zu
done

# the colours come from the options, so a palette changes them at once: the accent for frame and marked row, each group its own for
# heading and keys, attention for what closes something, and the names in the text colour
auf "$t/mit"; n=0
for f in akzent flaeche sitzung fenster teilen achtung; do n=$((n + 1)); innen set -g "@$f" "#01020$n"; done
druecke M-m; sieht MENÜS; druecke Down; sleep 0.3
bild=$(tmux -L aussen capture-pane -p -e | tr '\033' '~')
druecke f; sieht TEILEN; bild+=$(tmux -L aussen capture-pane -p -e | tr '\033' '~')
for z in '2;1;2;1m┌' '2;1;2;3mMENÜS' '2;1;2;4mSPRINGEN' '2;1;2;4mFENSTER' '2;1;2;5mTEILEN' '48;2;1;2;2m[^~]*Claude|2;1;2;2m +Claude' '  Ein Fenster weiter → *(~\[[0-9;]*m)* *~\[38;2;1;2;4m *\(Right\)' \
  '  Git: Stand vom Code *(~\[[0-9;]*m)* *~\[38;2;1;2;3m *\(g\)' \
  'Diese Sitzung schließen *(~\[[0-9;]*m)* *~\[38;2;1;2;6m *\(x\)' 'Fenster schließen *(~\[[0-9;]*m)* *~\[38;2;1;2;6m *\(w\)' 'Darunter *(~\[[0-9;]*m)* *~\[38;2;1;2;5m *\(d\)'; do
  grep -E "$z" <<<"$bild" >/dev/null || { echo "FAIL: colour '$z'"; echo "$bild"; exit 1; }
done
grep -E '~\[(2|2;[^m]*)m[A-Z]' <<<"$bild" && { echo "FAIL: a dim heading"; exit 1; }
zu

# eigen.conf wins, a change in it needs only Alt+m, and a mistake in it does not cost the menu
mkdir -p "$t/mit/.config/tmux"
eigen=$t/mit/.config/tmux/eigen.conf
echo 'bind -n M-t display-message eigene' >"$eigen"
keys "$t/mit" | grep -E 'M-t +display-message' >/dev/null || { echo "FAIL: eigen.conf does not win"; exit 1; }
auf "$t/mit"
echo 'bind -n M-y display-message neue' >"$eigen"
druecke M-m; sieht "SPRINGEN"
innen list-keys -T root | grep -E 'M-y +display-message' >/dev/null || { echo "FAIL: eigen.conf not read again"; exit 1; }
druecke Escape
echo 'gibtsnicht' >"$eigen"
druecke M-m; sleep 0.5; tmux -L aussen capture-pane -p | tee "$t/kaputt" | grep SPRINGEN >/dev/null || { echo "FAIL: no menu with a mistake in eigen.conf"; cat "$t/kaputt"; exit 1; }
zu
echo "tmux-conf: all tests passed"
