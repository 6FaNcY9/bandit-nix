"""bm - small stdio -> HTTPS bridge to the shared Basic Memory on bandit-lab.

Same store, same MCP protocol that Claude Code uses through its MCP client;
this is the plain-command equivalent for agents without an MCP client (DSH).

  bm tools
  bm call <tool> ['{"json":...}']
  bm read <identifier> [--project P]
  bm write <identifier> [--project P]      (markdown on stdin)
  bm edit <identifier> <command> [--section S] [--project P]   (text on stdin)
        commands: append (end of note), prepend, replace_section (whole section),
        insert_after_section, insert_before_section, find_replace, set_metadata
        `append --section S` is translated to insert_after_section.
  bm search <query> [--mitschriften] [--project P]
        ten hits, hand-written notes before session transcripts and messages;
        --mitschriften shows only those, up to 30 (sessions/, aktiv/, chat/, inbox/, imports/)
  bm find <name> [--project P]             (notes by name)
  bm list [path] [--project P]
  bm context <identifier> [--project P]
  bm projects [list|recent]
  bm man [page]

bm <command> --help prints the lines above for one command.
Without arguments bm prints the open tasks from lagebild: nothing to remember.

Every command takes --store main|firma|albert (default main) and --project <name>.

Stores (all on bandit-lab, reached over Tailscale):
  main / vino  https://memory.tail7facc9.ts.net/mcp        private notes, all devices
  firma        https://memory-firma.tail7facc9.ts.net/mcp  company (Albert, staff)
  albert       https://memory-albert.tail7facc9.ts.net/mcp Albert's own store

Env: BM_URL (overrides --store), BM_PROJECT (default main).
No MCP client, no Claude needed: plain python3 + tailnet.
"""
import json
import os
import sys
import urllib.error
import urllib.request

STORES = {
    "main": "https://memory.tail7facc9.ts.net/mcp",
    "vino": "https://memory.tail7facc9.ts.net/mcp",
    "firma": "https://memory-firma.tail7facc9.ts.net/mcp",
    "albert": "https://memory-albert.tail7facc9.ts.net/mcp",
}
URL = os.environ.get("BM_URL") or STORES["main"]
PROJECT = os.environ.get("BM_PROJECT", "main")
_session = None
# The owner's short German help; agents keep the full English one (bm help).
HILFE = """bm – liest und schreibt das gemeinsame Gedächtnis (Notizen auf dem Lab).

  bm                     zeigt die offenen Aufgaben aus dem lagebild
  bm read NOTIZ          zeigt eine Notiz
  bm search "Wort"       sucht in allen Notizen, Mitschriften stehen hinten
  bm search --mitschriften "Wort"   sucht nur in Mitschriften und Nachrichten
  bm list ORDNER         zeigt die Notizen in einem Ordner
  bm --store firma ...   dasselbe im Firmen-Gedächtnis
  bm help                alle Befehle (englisch)

Beispiel: bm read lagebild"""


def _post(payload):
    data = json.dumps(payload).encode()
    req = urllib.request.Request(URL, data=data, method="POST")
    req.add_header("Content-Type", "application/json")
    req.add_header("Accept", "application/json, text/event-stream")
    if _session and payload.get("method") != "initialize":
        req.add_header("mcp-session-id", _session)
    with urllib.request.urlopen(req, timeout=60) as res:
        sid = res.headers.get("mcp-session-id")
        if sid:
            globals()["_session"] = sid
        body = res.read().decode()
    return body


def _parse(body):
    if "\ndata: " in "\n" + body:
        out = None
        for line in body.splitlines():
            if line.startswith("data: "):
                try:
                    out = json.loads(line[6:])
                except ValueError:
                    pass
        return out
    return json.loads(body) if body.strip() else None


def _init():
    global _session
    _session = None
    _post({
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                   "clientInfo": {"name": "dsh-bm", "version": "1"}},
    })
    try:
        _post({"jsonrpc": "2.0", "method": "notifications/initialized"})
    except urllib.error.HTTPError:
        pass


def rpc(method, params, rid=2):
    payload = {"jsonrpc": "2.0", "id": rid, "method": method, "params": params}
    try:
        _init()
        return _parse(_post(payload))
    except urllib.error.HTTPError as err:
        if err.code == 404:
            _init()
            return _parse(_post(payload))
        raise


def fetch(tool, arguments):
    """The text of one tool answer; exits with the server's message on an error."""
    if tool in ("bm_read", "bm_write", "bm_edit", "bm_search", "bm_list",
                "bm_context", "bm_find", "bm_move", "bm_delete"):
        arguments.setdefault("project", PROJECT)
    res = rpc("tools/call", {"name": tool, "arguments": arguments})
    if not res:
        sys.exit("bm: empty answer")
    if "error" in res:
        sys.exit("bm: %s" % res["error"].get("message", res["error"]))
    result = res.get("result", {})
    text = "\n".join(c.get("text", "") for c in result.get("content", [])
                     if c.get("type") == "text")
    text = text or json.dumps(result, indent=2)
    if result.get("isError"):
        sys.exit("bm: %s" % text)  # stderr: a filter behind bm must not hide it
    return text


def call(tool, arguments):
    print(fetch(tool, arguments))


# Written by hooks, one note per session or message: many, and they repeat the words of every question.
TRANSCRIPTS = ("sessions/", "aktiv/", "chat/", "inbox/", "imports/", "lagebild.md")


def ranked(results, transcripts_only=False, limit=10):
    """The server's order, but hand-written notes before transcripts."""
    late = [r for r in results if r["file_path"].startswith(TRANSCRIPTS)]
    if transcripts_only:
        return late[:limit]
    return ([r for r in results if not r["file_path"].startswith(TRANSCRIPTS)] + late)[:limit]


def search(query, transcripts_only):
    # 100 is the server's page limit. Common words fill whole pages with transcripts: read on, at most 3 pages (2 s each).
    results, page, more = [], 0, True
    while more and page < 3 and len(ranked(results, transcripts_only, 1000)) - (
            0 if transcripts_only else len(ranked(results, True, 1000))) < 10:
        page += 1
        answer = json.loads(fetch("bm_search", {"query": query, "page": page, "page_size": 100, "output_format": "json"}))
        known = {r["file_path"] for r in results}
        new = [r for r in answer["results"] if r["file_path"] not in known]
        results += new
        more = answer.get("has_more", False) and bool(new)
    shown = ranked(results, transcripts_only, 30 if transcripts_only else 10)
    if not shown:
        print("Nothing found for %r." % query)
    for r in shown:
        print("- %s | %s | score %.3f" % (r["file_path"], r["title"], r.get("score") or 0))
        excerpt = " ".join((r.get("matched_chunk") or r.get("content") or "").split())
        if excerpt:
            print("    " + excerpt[:200])
    if transcripts_only:
        if more or len(ranked(results, True, 1000)) > len(shown):
            print("\nMore than %d hits: use more or rarer words." % len(shown))
    elif len(ranked(results, True, 1000)) > len(ranked(shown, True, 1000)):
        print("\nMore in session transcripts: bm search --mitschriften ...")


def take(argv, flag):
    if flag in argv:
        i = argv.index(flag)
        if i + 1 >= len(argv):
            sys.exit("bm: %s needs a value" % flag)
        value = argv[i + 1]
        del argv[i:i + 2]
        return value
    return None


def overview():
    """No arguments: the open tasks, so the owner needs no command."""
    arguments = {"identifier": "lagebild", "project": PROJECT}
    res = rpc("tools/call", {"name": "bm_read", "arguments": arguments})
    text = "\n".join(c.get("text", "") for c in res.get("result", {}).get("content", [])
                     if c.get("type") == "text")
    lines = text.splitlines()
    section = []
    grab = False
    for line in lines:
        if line.startswith("## "):
            grab = "waiting" in line.lower() or "wartet" in line.lower()
        if grab:
            section.append(line)
    shown = section or lines[:22]
    print("\n".join(shown[:26]).strip())
    print()
    print("Tipp: bm read projects/<name> · bm search \"<wort>\" · bm -h zeigt alles")


def usage(cmd):
    """The lines of the module help that belong to one command, or the whole help."""
    out = []
    for line in __doc__.splitlines():
        if line.startswith("  bm "):
            grab = line.split()[1].rstrip("s") == cmd.rstrip("s")
        elif not line.startswith("   "):
            grab = False
        if grab:
            out.append(line[2:])
    return "\n".join(out) or __doc__.strip()


def text_or_exit():
    """stdin for commands that replace text: empty input (a failed pipe) must not wipe a note."""
    text = sys.stdin.read()
    if not text.strip():
        sys.exit("bm: empty text, nothing written")
    return text


def main():
    argv = sys.argv[1:]
    if not argv:
        overview()
        return
    if argv[0] == "hilfe" or "--hilfe" in argv:
        print(HILFE)
        return
    if argv[0] == "help":
        print(__doc__.strip())
        return
    flag_project = take(argv, "--project")
    if flag_project:
        globals()["PROJECT"] = flag_project
    store = take(argv, "--store") or take(argv, "-s")
    if store:
        if store not in STORES:
            sys.exit("bm: unknown store %r (main, firma, albert)" % store)
        globals()["URL"] = os.environ.get("BM_URL") or STORES[store]
    section = take(argv, "--section")
    # Before any command runs: "bm write x --help" must not write.
    if "-h" in argv or "--help" in argv:
        print(usage(argv[0]))
        return
    if not argv:
        overview()
        return
    cmd = argv[0]
    args_rest = argv[1:]

    if cmd in ("read", "write", "context") and len(args_rest) < 1:
        sys.exit("bm: %s needs a note" % cmd)
    if cmd in ("search", "find") and len(args_rest) < 1:
        sys.exit("bm: %s needs a word to look for" % cmd)
    if cmd == "edit" and len(args_rest) < 2:
        sys.exit("bm: edit needs a note and a command")

    if cmd == "tools":
        res = rpc("tools/list", {})
        for t in res["result"]["tools"]:
            print("%-12s %s" % (t["name"], (t.get("description") or "").split("\n")[0][:90]))
    elif cmd == "call":
        if len(args_rest) < 1:
            sys.exit("bm: call needs a tool name")
        arguments = json.loads(args_rest[1]) if len(args_rest) > 1 else {}
        call(args_rest[0], arguments)
    elif cmd == "read":
        call("bm_read", {"identifier": args_rest[0]})
    elif cmd == "write":
        call("bm_write", {"identifier": args_rest[0], "content": text_or_exit()})
    elif cmd == "edit":
        command = args_rest[1]
        if section and command == "append":
            command = "insert_after_section"
        content = text_or_exit() if command == "replace_section" else sys.stdin.read()
        arguments = {"identifier": args_rest[0], "command": command, "content": content}
        if section:
            arguments["section"] = section
        call("bm_edit", arguments)
    elif cmd == "search":
        transcripts_only = "--mitschriften" in args_rest
        search(" ".join(a for a in args_rest if a != "--mitschriften"), transcripts_only)
    elif cmd == "find":
        call("bm_find", {"name": " ".join(args_rest)})
    elif cmd == "list":
        call("bm_list", {"path": args_rest[0] if args_rest else "/"})
    elif cmd == "context":
        call("bm_context", {"identifier": args_rest[0]})
    elif cmd == "man":
        call("bm_man", {"page": args_rest[0]} if args_rest else {})
    elif cmd in ("projects", "project"):
        command = args_rest[0] if args_rest else "list"
        arguments = {"command": command}
        if command == "recent":
            arguments["project"] = PROJECT
        call("bm_project", arguments)
    else:
        sys.exit("bm: unknown command %r (try: bm help)" % cmd)


if __name__ == "__main__":
    try:
        main()
    except urllib.error.URLError as err:
        sys.exit("bm: cannot reach %s (%s)" % (URL, err.reason))
    except KeyboardInterrupt:
        sys.exit(130)
