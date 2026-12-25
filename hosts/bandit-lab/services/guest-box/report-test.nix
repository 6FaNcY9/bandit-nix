{pkgs}:
pkgs.runCommand "guest-report-test" {
  nativeBuildInputs = [(pkgs.callPackage ./report.nix {}) (pkgs.callPackage ./watch-wrapper.nix {}) (pkgs.callPackage ./report.nix {guest = "martin";}) (pkgs.callPackage ./watch-wrapper.nix {guest = "martin";})];
} ''
  mkdir bin
  # CURL overrides the binary: writeShellApplication puts its own curl first on PATH.
  cat > bin/curl <<'STUB'
  #!${pkgs.runtimeShell}
  n=$(ls posts-* 2>/dev/null | wc -l)
  { printf '%s\n' "$@"; for a; do case $a in @/dev/fd/*) cat "''${a#@}" ;; esac; done; echo ---; case " $* " in *" @- "*) cat ;; esac; } > "posts-$n"
  exit "''${CURL_EXIT:-0}"
  STUB
  chmod +x bin/curl
  export CURL=$PWD/bin/curl NTFY_TOKEN=t STATE_FILE=$PWD/cursor
  # find, not ls: the builder shell has nullglob, so an empty posts-* would list the cwd.
  posts() { find . -maxdepth 1 -name 'posts-*' | wc -l; }
  body() { sed -n '/^---$/,$p' "$1" | tail -n +2; }

  rec() { printf '{"_AUDIT_TYPE_NAME":"SYSCALL","__CURSOR":"s=%s","MESSAGE":"audit(1.0:%s): arch=c000003e syscall=59 success=yes exit=%s a0=1 comm=%s exe=\\"/nix/store/x/bin\\" key=\\"%s\\""}\n' "$1" "$1" "$2" "$3" "$4"; }
  {
    rec 1 0 '\"python3\"' jerry
    rec 2 1 '\"python3\"' jerry
    echo '{"_AUDIT_TYPE_NAME":"PROCTITLE","__CURSOR":"s=3","MESSAGE":"audit(1.0:2): proctitle=7079 key=\"jerry\""}'
    rec 4 0 '\"other\"' other
    rec 5 0 '\"ls\"' jerry
    rec 6 0 6D7920746F6F6C jerry
  } > a.json

  # A: filter, hex comm, deterministic order, title matches body, auth header, cursor
  JERRY_JOURNAL_FILE=a.json jerry-report
  grep -qx 'Title: Jerry box: 4 processes' posts-0
  grep -qx 'Authorization: Bearer t' posts-0
  test "$(body posts-0)" = "$(printf '2x python3 (1 failed)\n1x ls (0 failed)\n1x my tool (0 failed)')"
  test "$(cat cursor)" = "s=6"

  # B: empty input, no POST
  : > b.json
  JERRY_JOURNAL_FILE=b.json jerry-report
  test "$(posts)" = 1

  # C: curl failure, exit 0, cursor not advanced
  rm cursor
  CURL_EXIT=7 JERRY_JOURNAL_FILE=a.json jerry-report
  test ! -e cursor

  # D: only non-jerry records, no POST, cursor still advances
  rm -f cursor posts-*
  rec 7 0 '\"other\"' other > d.json
  rec 8 0 '\"other\"' other >> d.json
  JERRY_JOURNAL_FILE=d.json jerry-report
  test "$(posts)" = 0
  test "$(cat cursor)" = "s=8"

  # watch: one stdin filter per mode; EOF must fail the unit so systemd restarts it
  rm -f posts-*
  printf 'noise\nAccepted publickey for root from 10.251.0.1\nmore\n' | jerry-watch ssh && exit 1
  test "$(posts)" = 1
  grep -qx 'Title: Jerry box: ssh login' posts-0
  grep -qx 'Authorization: Bearer t' posts-0
  grep -qx 'Accepted publickey for root from 10.251.0.1' posts-0 # --data-raw body is an argument

  rm -f posts-*
  printf 'jerry POST /a\nother POST /b\njerry POST /c\njerry GET /d\njerry POST /e\n' > r.txt
  DEBOUNCE_SECONDS=100000 jerry-watch restic < r.txt && exit 1
  test "$(posts)" = 1
  grep -qx 'Title: Jerry restic: backup activity' posts-0
  grep -qx 'jerry POST /a' posts-0
  rm -f posts-*
  DEBOUNCE_SECONDS=0 jerry-watch restic < r.txt && exit 1
  test "$(posts)" = 3

  # oom: only kills limited by the box's own cgroup; the follow-up line and another box's kill are ignored
  rm -f posts-*
  {
    echo 'oom-kill:constraint=CONSTRAINT_MEMCG,nodemask=(null),cpuset=payload,mems_allowed=0,oom_memcg=/guests.slice/systemd-nspawn@jerry.service,task_memcg=/guests.slice/systemd-nspawn@jerry.service/payload/user.slice,task=codex,pid=1,uid=524288'
    echo 'Memory cgroup out of memory: Killed process 1 (codex) total-vm:1611648kB'
    echo 'oom-kill:constraint=CONSTRAINT_MEMCG,nodemask=(null),cpuset=/,mems_allowed=0,oom_memcg=/guests.slice/container@martin.service,task_memcg=/guests.slice/container@martin.service,task=vim,pid=2,uid=655360'
  } > o.txt
  DEBOUNCE_SECONDS=0 jerry-watch oom < o.txt && exit 1
  test "$(posts)" = 1
  grep -qx 'Title: Jerry box: out of memory, process killed' posts-0
  rm -f posts-*
  martin-watch oom < o.txt && exit 1
  test "$(posts)" = 1
  grep -qx 'Title: Martin box: out of memory, process killed' posts-0

  # curl failure must not stop the loop; EOF still exits 1
  rm -f posts-*
  rc=0
  CURL_EXIT=7 DEBOUNCE_SECONDS=0 jerry-watch restic < r.txt 2>err || rc=$?
  test "$rc" = 1
  test "$(posts)" = 3

  # martin: the same scripts with the guest's name swapped in count only key "martin"
  rm -f cursor posts-*
  { rec 9 0 '\"vim\"' martin; rec 10 0 '\"python3\"' jerry; } > m.json
  MARTIN_JOURNAL_FILE=m.json martin-report
  grep -qx 'Title: Martin box: 1 processes' posts-0
  test "$(body posts-0)" = "1x vim (0 failed)"
  rm -f posts-*
  printf 'Accepted publickey for root from 10.251.2.1\n' | martin-watch ssh && exit 1
  grep -qx 'Title: Martin box: ssh login' posts-0

  touch $out
''
