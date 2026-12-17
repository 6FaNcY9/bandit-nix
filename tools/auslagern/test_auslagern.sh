#!/bin/sh
# sh tools/auslagern/test_auslagern.sh  — ssh, rsync and curl are stubbed; nothing leaves this machine.
set -u
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin" "$t/ok" "$t/evil"
echo png > "$t/ok/shot.png"; tar -cf "$t/ok.tar" -C "$t/ok" .
echo x > "$t/evil/x"; tar -cf "$t/evil.tar" -P "$t/evil/x"        # absolute member name
tar -cf "$t/dots.tar" --transform 's|^|../|' -C "$t/evil" x            # ../x
ln -s /etc/passwd "$t/ok/link"; tar -cf "$t/link.tar" -C "$t/ok" link  # symlink member
cat > "$t/bin/ssh" <<'S'
#!/bin/sh
target=""; while [ $# -gt 0 ]; do case $1 in -i|-o) shift 2 ;; -*) shift ;; *) target=$1; break ;; esac; done
shift; last="$*"   # like real ssh: the remote command is the rest, joined
echo "ssh $target $last" >> "$T_LOG"
cat > "$T_STDIN"   # what the client sent
case "$last" in
  "cat /proc/loadavg") [ -n "${T_LAB_DOWN:-}" ] && exit 255; echo "$T_LOAD 1 1 1/1 1" ;;
  busy) echo "$T_SLAYER" ;;
  chrome-*|probe) case $target in *"${T_GATE_BUSY:-none}") exit 3 ;; esac; cat "$T_TAR" ;;
esac
S
cat > "$t/bin/rsync" <<'S'
#!/bin/sh
echo "rsync $*" >> "$T_LOG"
case "$3" in /*) mkdir -p "$3" && echo png > "$3/shot.png" ;; esac
S
cat > "$t/bin/curl" <<'S'
#!/bin/sh
[ -n "${T_ALBERT_DOWN:-}" ] && exit 7
echo "{\"gpu\":{\"published\":{\"others\":$T_OTHERS}}}"
S
chmod +x "$t/bin/"*
echo '<p>hi</p>' > "$t/page.html"
mkdir -p "$t/home/pentest" "$t/case/loot"; cp "$t/page.html" "$t/home/pentest/"; cp "$t/page.html" "$t/case/loot/"
export PATH="$t/bin:$PATH" HOME="$t/home" T_LOG="$t/log" T_STDIN="$t/stdin" T_LOAD=2 T_OTHERS=0 T_SLAYER=free T_TAR="$t/ok.tar"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
a() { : > "$t/log"; rm -rf "$t/out"; bash "$here/auslagern" "$@" > "$t/stdout" 2>&1; code=$?; }

a shot "$t/page.html" 'a=b&c' "$t/out"
check 'free bandit-lab runs the job first' '[ $code = 0 ] && grep -q "ran on bandit-lab" "$t/stdout" && [ -f "$t/out/shot.png" ]'
check 'the lab work dir is removed' 'grep -q "ssh bandit-lab rm -rf /tmp/auslagern-" "$t/log"'
check 'lab Chrome gets the dead proxy' 'grep -q -- "--proxy-server=http://127.0.0.1:9 .--proxy-bypass-list=<-loopback>." "$t/log"'

T_LOAD=17 a shot "$t/page.html" x "$t/out"
check 'loaded bandit-lab is skipped, albert runs' '[ $code = 0 ] && grep -q "ran on albert" "$t/stdout" && grep -q "bandit-job@100.98.68.118 chrome-shot 1600x1000 x" "$t/log"'
check 'the tar answer is unpacked' '[ "$(cat "$t/out/shot.png")" = png ]'

T_LAB_DOWN=1 T_OTHERS=15 a dom "$t/page.html" '' "$t/out"
check 'down lab and busy albert: slayer runs, never albert' '[ $code = 0 ] && grep -q "ran on slayer" "$t/stdout" && ! grep -q 100.98.68.118 "$t/log"'

T_LAB_DOWN=1 T_ALBERT_DOWN=1 T_SLAYER=busy a dom "$t/page.html" x "$t/out"
check 'all busy: exit 3, no job sent' '[ $code = 3 ] && ! grep -q chrome- "$t/log"'

T_LAB_DOWN=1 T_GATE_BUSY=100.98.68.118 a dom "$t/page.html" x "$t/out"
check 'gate busy (exit 3) on albert moves on to slayer' '[ $code = 0 ] && grep -q "ran on slayer" "$t/stdout"'

a --host slayer shot "$t/page.html" x "$t/out" 800x600
check '--host runs only that node' '[ $code = 0 ] && ! grep -q "ssh bandit-lab" "$t/log" && grep -q "chrome-shot 800x600 x" "$t/log"'
check 'the job is sent as plain uncompressed tar (ustar magic at 257)' '[ "$(dd if="$t/stdin" bs=1 skip=257 count=5 2>/dev/null)" = ustar ] && tar -tf "$t/stdin" | grep -qx in/page.html'

for h in 'a b' 'x;rm' 'a"b' "a'b" '$(id)' 'a|b'; do
  a --host slayer dom "$t/page.html" "$h" "$t/out"
  check "hash $h is refused before any ssh" '[ $code = 2 ] && ! grep -q chrome- "$t/log"'
done
a shot "$t/page.html" "$(printf 'a%.0s' $(seq 201))" "$t/out"
check 'hash over 200 chars is refused' '[ $code = 2 ]'
a shot "$t/page.html" x "$t/out" 4001x10
check 'size over 4000 is refused' '[ $code = 2 ] && [ ! -s "$t/log" ]'

a shot "$t/home/pentest/page.html" x "$t/out"
check '~/pentest input is refused' '[ $code = 2 ] && [ ! -s "$t/log" ]'
a shot "$t/case/loot/page.html" x "$t/out"
check 'loot input is refused' '[ $code = 2 ] && [ ! -s "$t/log" ]'

for bad in evil dots link; do
  T_TAR="$t/$bad.tar" a --host albert shot "$t/page.html" x "$t/out"
  check "answer tar with $bad entry is refused" '[ $code = 2 ] && [ ! -e "$t/out" ]'
done

a --probe slayer "$t/out"
check 'probe fetches the gate test' '[ $code = 0 ] && grep -q "bandit-job@100.76.40.98 probe" "$t/log" && [ -f "$t/out/shot.png" ]'
a --probe bandit-lab "$t/out"
check 'probe only for Windows nodes' '[ $code = 2 ]'
exit $fail
