#!/bin/sh
# Offline tests for the pong bootstrap scripts. Run from Termux: sh hosts/pong/bootstrap/tests/run.sh
# They never mount, download or touch /data/nix-root.
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'pkill -f "serve $tmp/api.sock" 2>/dev/null; rm -rf "$tmp"' EXIT
# Tests never touch the real bridge socket.
export PONG_API_SOCK="$tmp/api.sock"
pass=0 fail=0
# Fake su for tests: claims root for the id check, runs everything else as this user.
printf '#!/bin/sh\n[ "$2" = "id -u" ] && { echo 0; exit 0; }\nshift; exec sh -c "$@"\n' > "$tmp/fakesu"
chmod +x "$tmp/fakesu"
ok() { pass=$((pass + 1)); echo "PASS $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1: $2"; }

# hide-check: a clean mountinfo passes
printf '22 1 0:20 / / rw - ext4 /dev/root rw\n' > "$tmp/clean"
out=$(PONG_NIX_ROOT=/data/nix-root sh "$here/pong-hide-check" "$tmp/clean" 2>&1)
[ $? -eq 0 ] && [ "$out" = "OK hidden" ] && ok hide_clean || no hide_clean "$out"

# hide-check: a visible chroot mount fails and names the file
printf '22 1 0:20 / / rw - ext4 /dev/root rw\n90 22 0:5 / /data/nix-root/proc rw - proc proc rw\n' > "$tmp/leak"
out=$(PONG_NIX_ROOT=/data/nix-root sh "$here/pong-hide-check" "$tmp/clean" "$tmp/leak" 2>&1)
rc=$?
[ $rc -eq 1 ] && echo "$out" | grep -q "$tmp/leak" && ok hide_leak || no hide_leak "rc=$rc $out"

# hide-check: an unreadable file is a failure, not a silent pass
out=$(PONG_NIX_ROOT=/data/nix-root sh "$here/pong-hide-check" "$tmp/missing" 2>&1)
[ $? -eq 1 ] && ok hide_unreadable || no hide_unreadable "$out"

# enter: no root gives exit 2 and the message, quickly
start=$(date +%s)
out=$(PONG_SU=false PONG_NIX_ROOT="$tmp/root" sh "$here/pong-nix-enter" true 2>&1)
rc=$?
[ $rc -eq 2 ] && [ "$out" = "pong-nix: no root" ] && [ $(($(date +%s) - start)) -le 2 ] && ok enter_noroot || no enter_noroot "rc=$rc $out"

# enter: root works but no chroot installed gives exit 2 with a reason
out=$(PONG_SU="$tmp/fakesu" PONG_NIX_ROOT="$tmp/none" sh "$here/pong-nix-enter" true 2>&1)
rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q "not installed" && ok enter_missing || no enter_missing "rc=$rc $out"

# enter: an installed root is detected although .nix-profile is absolute (valid only inside)
mkdir -p "$tmp/inst/nix/store" "$tmp/inst/home/vino"
ln -s /home/vino/.local/state/nix/profiles/profile "$tmp/inst/home/vino/.nix-profile"
out=$(PONG_SU="$tmp/fakesu" PONG_NIX_ROOT="$tmp/inst" sh "$here/pong-nix-enter" true 2>&1)
echo "$out" | grep -q "not installed" && no enter_installed "$out" || ok enter_installed

# enter: starts the Termux:API bridge in plain Termux before entering
sleep 1
[ -S "$tmp/api.sock" ] && ok enter_starts_bridge || no enter_starts_bridge "no socket at $tmp/api.sock"

# install: refuses a non-empty target and downloads nothing
mkdir -p "$tmp/full" && touch "$tmp/full/x"
out=$(PONG_SU="$tmp/fakesu" PONG_NIX_ROOT="$tmp/full" sh "$here/pong-nix-install" 2>&1)
rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "not empty" && ok install_refuses || no install_refuses "rc=$rc $out"

# switch: refuses to run outside the chroot
out=$(env -u PONG_NIX sh "$here/pong-switch" 2>&1)
rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q "inside pong-nix-enter" && ok switch_outside || no switch_outside "rc=$rc $out"

# termux hook: a non-interactive shell (scripts, Claude Code) is left alone
out=$(zsh -c "source '$here/termux-hook.zsh'; echo still-here" 2>&1)
[ "$out" = "still-here" ] && ok hook_noninteractive || no hook_noninteractive "$out"

# menu: writes the default connections, runs a picked one through enter, x closes
printf '#!/bin/sh\necho "ENTER:$*" >>"%s/log"\n' "$tmp" > "$tmp/fakeenter"; chmod +x "$tmp/fakeenter"
printf '1\n5\nx\n' | PONG_MENU_CONF="$tmp/menu" PONG_NIX_ENTER="$tmp/fakeenter" sh "$here/pong-menu" >/dev/null 2>&1
rc=$?
[ $rc -eq 0 ] && grep -q "ENTER:.*-lc claude" "$tmp/log" && grep -qx "ENTER:" "$tmp/log" && ok menu_run || no menu_run "rc=$rc $(cat "$tmp/log" 2>&1)"

# menu: settings add and delete edit the file; t stays in Termux (exit 1)
printf 'e\n1\nTest\necho hi\n2\n1\nz\nt\n' | PONG_MENU_CONF="$tmp/menu" PONG_NIX_ENTER="$tmp/fakeenter" sh "$here/pong-menu" >/dev/null 2>&1
rc=$?
[ $rc -eq 1 ] && grep -qx "Test|echo hi" "$tmp/menu" && ! grep -q "^Claude am Handy" "$tmp/menu" && ok menu_settings || no menu_settings "rc=$rc $(cat "$tmp/menu")"

# sshd: without a key it stops before turning passwords off; with a key it writes boot + config
mkdir -p "$tmp/sh/home" "$tmp/sh/etc/ssh" "$tmp/sh/bin"; : >"$tmp/sh/etc/ssh/sshd_config"
printf '#!/bin/sh\nexit 0\n' >"$tmp/sh/bin/sshd"; cp "$tmp/sh/bin/sshd" "$tmp/sh/bin/pkill"; chmod +x "$tmp/sh/bin/"*
out=$(HOME="$tmp/sh/home" PREFIX="$tmp/sh" PATH="$tmp/sh/bin:$PATH" sh "$here/pong-sshd" 2>&1)
[ $? -eq 1 ] && ! grep -q Password "$tmp/sh/etc/ssh/sshd_config" && ok sshd_nokey || no sshd_nokey "$out"
out=$(HOME="$tmp/sh/home" PREFIX="$tmp/sh" PATH="$tmp/sh/bin:$PATH" sh "$here/pong-sshd" "ssh-ed25519 AAAAtest laptop" 2>&1)
[ $? -eq 0 ] && grep -qx 'PasswordAuthentication no' "$tmp/sh/etc/ssh/sshd_config" && [ -x "$tmp/sh/home/.termux/boot/10-sshd" ] && ok sshd_key || no sshd_key "$out"

echo "$pass passed, $fail failed"
[ $fail -eq 0 ]
