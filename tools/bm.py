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
  bm search <query> [--mitschriften | --server] [--project P]
        ten hand-written notes, ranked here by words: a typo still matches, archiv/ counts half;
        ask the way you would ask a person. Weak hits are marked as unsure.
        --server asks the server's own search (meaning, "phrases", AND/OR/NOT, tag:name);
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
import difflib
import http.client
import json
import math
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter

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
  bm search "Frage"      sucht die passende Notiz, Tippfehler machen nichts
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
    notes = Notes()
    for r in shown:
        print("- %s | %s | score %.3f" % (r["file_path"], r["title"], r.get("score") or 0))
        text = " ".join((r.get("matched_chunk") or r.get("content") or "").split())
        # The answer does not say whether a note is sensitive: show its text only when the note itself says no.
        try:
            hide = sensitive(notes.get(r["file_path"]))
        except (OSError, http.client.HTTPException):
            hide, notes = True, Notes()
        if text and not hide:
            print("    " + text[:200])
    if transcripts_only:
        if more or len(ranked(results, True, 1000)) > len(shown):
            print("\nMore than %d hits: use more or rarer words." % len(shown))
    elif len(ranked(results, True, 1000)) > len(ranked(shown, True, 1000)):
        print("\nMore in session transcripts: bm search --mitschriften ...")


# Word search over the hand-written notes, ranked on this device. Measured 2026-12-25 on 48 real prompts of the
# owner: right note in the top three 37 times, 16 with the server's search. Close to claude-standard
# hooks/memory-suche.py: look there when you change the ranking.
STOP = """der die das den dem des ein eine einen einem einer eines und oder aber auch dass daß weil wenn wie
was wer wo wann warum welche welcher ist sind war waren sein bin bist hat habe haben hatte hast wird werden wurde
kann kannst können konnte soll sollte sollen muss musst müssen will willst wollen ich du er sie es wir ihr mich mir
dich dir uns euch ihn ihm mein meine meinen dein deine seine unser nicht kein keine nur noch schon mal eh halt ja
nein bitte jetzt dann denn da hier dort so sehr mehr viel alle alles als am im in an auf aus bei bis für mit nach
von vor zu zum zur über unter durch um ohne gegen man sich mach machen mache macht gemacht geht gehen gib schau
schauen sag sagen finden finde neue neuen wieder immer ganz gleich eigentlich sowas etwas einfach nichts diese
dieser dieses the a an and or is are you me my to of it on for with that this please can your what why how do does
be not all have has if at from out up no yes claude""".split()
# The owner's word -> the words the notes use.
RELATED = {
    "handy": ["pong"], "phone": ["pong"], "kernel": ["pong"],
    "netz": ["dns", "pi", "netzwerk", "internet"], "internet": ["dns", "pi", "netzwerk"],
    "namensserver": ["dns", "pi", "blocky"], "dns": ["pi", "blocky"], "netzwerk": ["pi", "dns"],
    "gedachtnis": ["memory", "shared"], "memory": ["shared"], "sessions": ["memory", "sitzung"],
    "computing": ["gpu", "albert"], "rechnen": ["gpu"], "browser": ["librewolf", "search"],
    "libre": ["librewolf"], "suche": ["search", "searxng"], "tmux": ["werkbank"], "sitzung": ["werkbank"],
    "laptop": ["framework", "bandit"],
    "paste": ["hitze", "temperatur"], "thermal": ["hitze", "temperatur"],
}
CACHE = 1  # raise it when words() or passages() change: old word lists would no longer fit the query
ARCHIVE = 0.5  # old states must not push out the current note
SURE = 8.0  # weight of the words found in one place; reached by 39 of 48 prompts with a note, 7 of 35 without


def fold(s):
    s = unicodedata.normalize("NFKD", s.lower().replace("ß", "ss"))
    return "".join(c for c in s if not unicodedata.combining(c))


STOPS = {fold(w) for w in STOP}


def stem(t):
    for e in ("ungen", "ung", "en", "er", "es", "em", "e", "n", "s"):
        if t.endswith(e) and len(t) - len(e) >= 4:
            return t[:-len(e)]
    return t


def words(s):
    return [stem(t) for t in re.findall(r"[a-z0-9]+", fold(s)) if len(t) > 1 and t not in STOPS and not t.isdigit()]


def joined(s):
    """Neighbours written as one word: "rechen modus" is "rechenmodus", the note garten-haus is "gartenhaus"."""
    t = re.findall(r"[a-z0-9]+", fold(s))
    return {stem(a + b) for a, b in zip(t, t[1:]) if min(len(a), len(b)) > 3 and not {a, b} & STOPS}


def passages(text, size=700):
    """A long note has many topics: rank its pieces, not the whole."""
    cur, out = "", []
    for line in re.sub(r"^---\n.*?\n---\n", "", text, flags=re.S).split("\n"):
        if cur and (len(cur) + len(line) > size or line.startswith("#")):
            out.append(cur)
            cur = ""
        while len(line) > size:
            out.append(line[:size])
            line = line[size:]
        cur += line + "\n"
    if cur.strip():
        out.append(cur)
    return out or [""]


def rank(index, query):
    """{path: [word counts per passage]} -> [(path, score, weight of the best passage, its number)], best first."""
    df, total = Counter(), 0
    for counts in index.values():
        for c in counts:
            df.update(c.keys())
            total += sum(c.values())
    n = sum(len(c) for c in index.values())
    if not n:
        return []
    avg = total / n or 1
    names = {p: set(words(p.rsplit("/", 1)[-1][:-3])) | joined(p.rsplit("/", 1)[-1][:-3]) for p in index}
    vocab = set(df).union(*names.values())
    # One to three bare keywords cannot weigh much: they are sure when every one of them is there.
    raw = re.findall(r"[a-z0-9]+", fold(query))
    keywords = 1 <= len(raw) <= 3 and not STOPS & set(raw) and all(len(t) > 1 and not t.isdigit() for t in raw)
    asked, meant = {}, []  # meant: per word of the query, what it matched
    for t in set(words(query)) | (joined(query) & vocab):
        hit = t if t in vocab else None
        if not hit and len(t) >= 4:  # typo
            near = sorted(v for v in vocab if abs(len(v) - len(t)) <= 2 and v[0] == t[0])
            hit = next(iter(difflib.get_close_matches(t, near, n=1, cutoff=0.8)), None)
        if hit:
            asked[hit] = max(asked.get(hit, 0), 1.0 if hit == t else 0.7)
        if t not in joined(query):
            meant.append(hit if hit == t else None)  # a similar word is a guess
        for r in REL.get(hit or t, []):
            if r in vocab:
                asked[r] = max(asked.get(r, 0), 0.6)
    idf = {t: math.log(1 + (n - df[t] + .5) / (df[t] + .5)) for t in asked}
    out = []
    for p, counts in index.items():
        own = [t for t in asked if t in names[p]]
        scores = []
        for i, c in enumerate(counts):
            length = 1.2 * (.25 + .75 * sum(c.values()) / avg)
            s = sum(f * idf[t] * c[t] * 2.2 / (c[t] + length) for t, f in asked.items() if t in c)
            if s:
                scores.append((s, -i))
        scores.sort(reverse=True)
        score = sum(s * .5 ** i for i, (s, _) in enumerate(scores[:3])) + 2 * sum(asked[t] * max(idf[t], 3) for t in own)
        if score:
            best = -scores[0][1] if scores else 0
            here = {t for t in asked if t in counts[best] or t in own}
            weight = sum(idf[t] for t in here)
            if keywords and here.issuperset(meant):
                weight = max(weight, SURE)
            out.append((p, score * (ARCHIVE if p.startswith("archiv/") else 1), weight, best))
    return sorted(out, key=lambda x: (-x[1], x[0]))


REL = {stem(k): [stem(x) for x in v] for k, v in RELATED.items()}


class Notes:
    """The store's notes, read-only, over the front that also serves the web page (/notes/)."""

    def __init__(self):
        u = urllib.parse.urlsplit(URL)
        kind = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
        self.con, self.root = kind(u.netloc, timeout=20), u.path.rsplit("/", 1)[0] + "/notes/"

    def get(self, path):
        self.con.request("GET", self.root + urllib.parse.quote(path), headers={"Accept": "application/json"})
        res = self.con.getresponse()
        body = res.read().decode(errors="replace")
        if res.status == 404:  # deleted since the listing
            raise FileNotFoundError(path)
        if res.status != 200:
            raise OSError("%s: HTTP %d" % (path or "/notes/", res.status))
        return body

    def listing(self, folder=""):
        """{path: "time size"} of every note that no hook wrote."""
        out = {}
        for e in json.loads(self.get(folder)) or []:
            path = folder + e["name"]
            if e["name"].startswith(".") or path.startswith(TRANSCRIPTS):
                continue
            if e["is_dir"]:
                out.update(self.listing(path))
            elif path.endswith(".md"):
                out[path] = "%s %s" % (e["mod_time"], e["size"])
        return out

    def index(self):
        """Word counts per note. Kept in RAM only, without the text; reads what changed since the last search."""
        ram = os.environ.get("XDG_RUNTIME_DIR")
        cache = ram and os.path.join(ram, "bm-search-%d-%s.json" % (CACHE, re.sub(r"\W+", "-", URL)))
        old = {}
        try:
            with open(cache or os.devnull) as f:
                old = json.load(f)
        except (OSError, ValueError):
            pass
        new, private = {}, {}
        for path, stamp in self.listing().items():
            known = old.get(path) if isinstance(old, dict) else None
            if isinstance(known, list) and len(known) == 2 and known[0] == stamp:
                new[path] = known
                continue
            try:
                text = self.get(path)
            except FileNotFoundError:
                continue
            (private if sensitive(text) else new)[path] = [stamp, [Counter(words(p)) for p in passages(text)]]
        if cache and new != old:
            tmp = "%s.%d" % (cache, os.getpid())
            try:
                with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
                    json.dump(new, f, sort_keys=True)  # sorted: the order of the words would be half the text
                os.replace(tmp, cache)
            except OSError:
                pass  # no cache, just slower
        return {p: counts for p, (_, counts) in {**new, **private}.items()}


def sensitive(text):
    return bool(re.search(r"^sensitive:\s*[\"']?true", text.split("\n---", 1)[0], re.M | re.I))


def excerpt(text, number, query):
    """The line of the best passage that holds most of the asked words."""
    if sensitive(text):
        return "(sensitive note, open it only when needed)"
    parts, asked = passages(text), set(words(query))
    lines = [x for x in parts[min(number, len(parts) - 1)].split("\n") if x.strip()]
    return " ".join(max(lines, key=lambda x: len(asked & set(words(x))), default="").split())[:240]


def word_search(query):
    notes = Notes()
    hits = rank(notes.index(), query)[:10]
    if not hits:
        print("Nothing found for %r. Next: bm search --server ..., bm search --mitschriften ..." % query)
        return
    out = []  # printed at once: an error on the way must not leave half a list before the server's
    if max(h[2] for h in hits[:3]) < SURE:
        out.append("Unsure: no note fits well, these share only a few words.")
    for path, score, _, number in hits:
        try:
            out.append("- %s | score %.1f\n    %s" % (path, score, excerpt(notes.get(path), number, query)))
        except FileNotFoundError:
            pass
    print("\n".join(out) + "\n\nOpen one: bm read <path>. Session transcripts: bm search --mitschriften ...")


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
        flags = [a for a in args_rest if a in ("--mitschriften", "--server")]
        query = " ".join(a for a in args_rest if a not in flags)
        # The notes front serves the default project; phrases, operators and tags are the server's syntax.
        if flags or PROJECT != "main" or re.search(r'"|\b(AND|OR|NOT)\b|\btag:', query):
            search(query, "--mitschriften" in flags)
            return
        try:
            word_search(query)
        except (OSError, ValueError, http.client.HTTPException) as err:
            print("bm: word search failed (%s), asking the server" % err, file=sys.stderr)
            search(query, False)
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
