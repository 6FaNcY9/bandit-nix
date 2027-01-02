#!/usr/bin/env bash
# Test for summarise.sh with a stubbed curl: bash summarise.test.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir -p "$t/bin" "$t/cred"
echo tok > "$t/cred/bnet-token"
cat > "$t/bin/curl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  */devices*) echo "[{\"host\":\"slayer-live\",\"ready\":$READY,\"models\":[\"gemma4:12b-it-qat\"]}]" ;;
  *47810/v1/chat/completions*) cat >/dev/null; echo slayer >> "$T/calls"
    printf '{"choices":[{"finish_reason":"%s","message":{"content":"## Goal\\nfrom slayer"}}]}\n%s' "$FINISH" "$HOST_IS" ;;
  *11434/api/chat*) body=$(cat); echo lab >> "$T/calls"; [[ $body != *broken* ]] || exit 22; echo '{"message":{"content":"## Goal\nfrom lab"}}' ;;
  *) echo "unexpected: $*" >> "$T/calls"; exit 22 ;;
esac
EOF
chmod +x "$t/bin/curl"
export T=$t PATH=$t/bin:$PATH
# check <calls> <who> <case>: a new store per case
check() {
  MEMORY_STORE=$(mktemp -d "$t/store.XXXX"); export MEMORY_STORE
  mkdir "$MEMORY_STORE/inbox"; : > "$t/calls"; echo "USER: hi" > "$MEMORY_STORE/inbox/n1.md"
  bash "$here/summarise.sh" > "$t/out" 2>&1 || fail "$3: $(cat "$t/out")"
  [ "$(paste -sd, "$t/calls")" = "$1" ] || fail "$3: calls $(paste -sd, "$t/calls")"
  grep -q "from $2" "$MEMORY_STORE/sessions/n1.md" || fail "$3: wrong note"
  [ ! -e "$MEMORY_STORE/inbox/n1.md" ] || fail "$3: the transcript is still there"
}
export CREDENTIALS_DIRECTORY=$t/cred READY=true FINISH=stop HOST_IS=slayer-live
check slayer slayer "slayerpc is there"
HOST_IS=bandit-lab check slayer,lab lab "slayerpc went away: the lab does it with the whole transcript"
FINISH=length check slayer,lab lab "cut off answer"
READY=false check lab lab "slayerpc is off or runs Windows"
CREDENTIALS_DIRECTORY=/nonexistent check lab lab "no router token"
# one file fails: it stays, the next one is still done, the run ends with an error
MEMORY_STORE=$(mktemp -d "$t/store.XXXX"); mkdir "$MEMORY_STORE/inbox"
echo "USER: broken" > "$MEMORY_STORE/inbox/n1.md"; echo "USER: hi" > "$MEMORY_STORE/inbox/n2.md"
if READY=false bash "$here/summarise.sh" > "$t/out" 2>&1; then fail "a failed file ends with success"; fi
[ -e "$MEMORY_STORE/inbox/n1.md" ] && [ -e "$MEMORY_STORE/sessions/n2.md" ] && [ ! -e "$MEMORY_STORE/inbox/n2.md" ] || fail "one broken file: $(cat "$t/out")"
echo PASS
