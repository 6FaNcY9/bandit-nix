#!/usr/bin/env bash
# Test for bm: empty text must not overwrite a note or a section.
# BM_URL points at a closed port, so a test that reaches the network fails too.
# Run: bash tools/bm.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
cd "$(dirname "$0")"
export BM_URL=http://127.0.0.1:1/mcp

# test_empty_write_refused: "failing-cmd | bm write x" must not empty the note
out=$(printf ' \n' | python3 -I bm.py write projects/x 2>&1) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $out == "bm: empty text, nothing written" ]] || { echo "FAIL: $out" >&2; exit 1; }

# test_empty_replace_section_refused
out=$(python3 -I bm.py edit projects/x replace_section --section Stand </dev/null 2>&1) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $out == "bm: empty text, nothing written" ]] || { echo "FAIL: $out" >&2; exit 1; }

# test_hilfe: German help, no network (BM_URL is closed); bm help stays the English one
out=$(python3 -I bm.py --hilfe)
[[ $out == "bm – "* && $out == *"Beispiel: bm read lagebild"* ]] || { echo "FAIL: $out" >&2; exit 1; }
[[ $(python3 -I bm.py help) == "bm - small stdio"* ]] || { echo "FAIL: bm help" >&2; exit 1; }

# test_missing_arguments: a clear line instead of a traceback, no network
missing() { # missing <expected line> <bm args...>
  local want=$1 out; shift
  out=$(python3 -I bm.py "$@" 2>&1 </dev/null) && { echo "FAIL: exit 0: bm $*" >&2; exit 1; }
  [[ $out == "$want" ]] || { echo "FAIL: bm $*: $out" >&2; exit 1; }
}
for c in read write context; do missing "bm: $c needs a note" "$c"; done
for c in search find; do missing "bm: $c needs a word to look for" "$c"; done
missing "bm: edit needs a note and a command" edit
missing "bm: edit needs a note and a command" edit projects/x
missing "bm: call needs a tool name" call

# test_help_per_command: every command the code knows explains itself, no network, stdin untouched.
# The names come from the code, so a new command without a help line fails here.
cmds=$(grep -P '^    (el)?if cmd (==|in) ' bm.py | grep -oP '"\K\w+(?=")' | sort -u)
[[ $(wc -w <<<"$cmds") -ge 12 ]] || { echo "FAIL: commands not found: $cmds" >&2; exit 1; }
for c in $cmds; do
  for h in --help -h; do
    out=$(python3 -I bm.py "$c" "$h" 2>&1 </dev/null) || { echo "FAIL: bm $c $h: $out" >&2; exit 1; }
    [[ $out == "bm ${c%s}"* ]] || { echo "FAIL: bm $c $h: $out" >&2; exit 1; }
  done
done
[[ $(python3 -I bm.py edit --help) == *replace_section* ]] || { echo "FAIL: edit help lacks the commands" >&2; exit 1; }
# after other arguments and flags too: "bm write x --help" must never write
[[ $(python3 -I bm.py --store firma write projects/x --help <<<"text") == "bm write "* ]] || { echo "FAIL: late --help" >&2; exit 1; }
[[ $(python3 -I bm.py read --hilfe) == "bm – "* ]] || { echo "FAIL: read --hilfe" >&2; exit 1; }

# test_tool_error_on_stderr: an error must survive "bm ... | grep", and leave stdout empty
err=$(python3 -I -B - 2>&1 >/dev/null <<'EOF'
import importlib.util
spec = importlib.util.spec_from_file_location("bm", "bm.py")
bm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bm)
bm.rpc = lambda *a: {"result": {"isError": True, "content": [{"type": "text", "text": "page_size too big"}]}}
bm.call("bm_list", {})
EOF
) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $err == "bm: page_size too big" ]] || { echo "FAIL: tool error not on stderr: $err" >&2; exit 1; }

# test_search_order: notes before transcripts, transcripts still reachable with --mitschriften
out=$(python3 -I -B - <<'EOF'
import importlib.util
import json
spec = importlib.util.spec_from_file_location("bm", "bm.py")
bm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bm)
paths = ["sessions/a.md", "lagebild.md", "projects/pi.md", "chat/x/b.md", "regeln/r.md"]
hits = [{"file_path": p, "title": p, "score": 1, "matched_chunk": "one\ntwo"} for p in paths]
asked = []
bm.fetch = lambda tool, args: asked.append(args["query"]) or json.dumps({"results": hits})
for argv in (["search", "netz", "dns"], ["search", "--mitschriften", "netz"]):
    bm.sys.argv = ["bm"] + argv
    bm.main()
assert asked == ["netz dns", "netz"], asked
many = [{"file_path": "sessions/%d.md" % i} for i in range(20)] + [{"file_path": "projects/pi.md"}]
assert [r["file_path"] for r in bm.ranked(many)][:2] == ["projects/pi.md", "sessions/0.md"]
assert len(bm.ranked(many)) == 10
# a first page full of transcripts: read on until notes come
pages = {1: ([{"file_path": "sessions/%d.md" % i, "title": "t"} for i in range(100)], True),
         2: ([{"file_path": "projects/spaet.md", "title": "t"}], False)}
bm.fetch = lambda tool, args: json.dumps({"results": pages[args["page"]][0], "has_more": pages[args["page"]][1]})
seen = []
bm.print = lambda *a: seen.append(a[0])
bm.search("status", False)
del bm.print
assert seen[0].startswith("- projects/spaet.md"), seen[:2]
EOF
)
want="projects/pi.md regeln/r.md sessions/a.md lagebild.md chat/x/b.md sessions/a.md lagebild.md chat/x/b.md"
[[ $(grep -oP '^- \K\S+' <<<"$out" | xargs) == "$want" ]] || { echo "FAIL: search order: $out" >&2; exit 1; }

# test_store_only: "bm --store firma" is the overview, not a traceback. BM_URL wins over --store
# (as the help says), so this test reaches the closed port and never the real store.
out=$(python3 -I bm.py --store firma 2>&1 </dev/null) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $out == "bm: cannot reach http://127.0.0.1:1/mcp"* ]] || { echo "FAIL: $out" >&2; exit 1; }

echo ok
