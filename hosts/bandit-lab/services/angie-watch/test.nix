{pkgs}:
pkgs.runCommand "angie-watch-test" {
  nativeBuildInputs = [(pkgs.callPackage ./package.nix {}) pkgs.openssh];
} ''
  mkdir bin state
  # tailscale stub: prints a status with angie-mac Online=$ONLINE
  cat > bin/tailscale <<'STUB'
  #!${pkgs.runtimeShell}
  printf '{"Peer":{"a":{"HostName":"angie-mac","Online":%s,"TailscaleIPs":["100.1.2.3"]}}}\n' "$ONLINE"
  STUB
  # ssh stub: runs the piped script locally; SSH_FAIL makes it fail
  cat > bin/ssh <<'STUB'
  #!${pkgs.runtimeShell}
  [ -z "$SSH_FAIL" ] || exit 255
  echo "$@" >> ssh-calls
  ${pkgs.runtimeShell} -s
  STUB
  # curl stub: every call is an ntfy POST saved as posts-N
  cat > bin/curl <<'STUB'
  #!${pkgs.runtimeShell}
  n=$(find . -maxdepth 1 -name 'posts-*' | wc -l)
  { printf '%s\n' "$@"; for a; do case $a in @/dev/fd/*) cat "''${a#@}" ;; esac; done; } > "posts-$n"
  STUB
  chmod +x bin/*
  printf 'echo "PROBLEM Firewall ist aus"\necho "CHECK fertig"\n' > bad.sh
  printf 'echo "CHECK fertig"\n' > good.sh
  export TAILSCALE=$PWD/bin/tailscale SSH=$PWD/bin/ssh CURL=$PWD/bin/curl
  export STATE_DIR=$PWD/state NTFY_TOKEN=t WAKE_DELAY=0
  posts() { find . -maxdepth 1 -name 'posts-*' | wc -l; }

  # offline: nothing happens, key is created
  ONLINE=false CHECK_SCRIPT=bad.sh angie-watch
  test "$(posts)" = 0
  test -f state/id_ed25519.pub
  test ! -e ssh-calls

  # comes online with a problem: one ntfy with the problem
  ONLINE=true CHECK_SCRIPT=bad.sh angie-watch
  test "$(posts)" = 1
  grep -q 'PROBLEM Firewall ist aus' posts-0
  grep -qx 'Authorization: Bearer t' posts-0

  # stays online, recently checked, no tasks: no ssh, no post
  rm -f ssh-calls
  ONLINE=true CHECK_SCRIPT=bad.sh angie-watch
  test ! -e ssh-calls
  test "$(posts)" = 1

  # queued task while online: runs, moves to erledigt, reports
  echo 'echo verschoben' > state/aufgaben/ddg.sh
  ONLINE=true CHECK_SCRIPT=good.sh angie-watch
  test ! -e state/aufgaben/ddg.sh
  ls state/erledigt | grep -q -- '-ddg.sh$'
  test "$(posts)" = 2
  grep -q 'Aufgabe ddg erledigt: verschoben' posts-1

  # failing task moves to fehlgeschlagen and is reported once
  echo 'exit 3' > state/aufgaben/kaputt.sh
  ONLINE=true CHECK_SCRIPT=good.sh angie-watch
  test ! -e state/aufgaben/kaputt.sh
  ls state/fehlgeschlagen | grep -q -- '-kaputt.sh$'
  grep -q 'kaputt FEHLGESCHLAGEN' posts-2

  # offline then back online, all good: checks, but no post
  ONLINE=false CHECK_SCRIPT=good.sh angie-watch
  ONLINE=true CHECK_SCRIPT=good.sh angie-watch
  test "$(posts)" = 3

  # ssh down on wake-up: no post, retried next run as fresh wake-up
  ONLINE=false CHECK_SCRIPT=bad.sh angie-watch
  SSH_FAIL=1 ONLINE=true CHECK_SCRIPT=bad.sh angie-watch
  test "$(posts)" = 3
  test "$(cat state/online)" = false
  ONLINE=true CHECK_SCRIPT=bad.sh angie-watch
  test "$(posts)" = 4
  touch $out
''
