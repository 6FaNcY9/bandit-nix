#!/usr/bin/env python3
"""Weekly song suggestions for Grist "Musik" from Deezer metadata, scored by a local LLM.

Deezer public API only (no key), never downloads audio. Logic from musik-tools/empfehlungen.py.
Env: MUSIK_SUCHE_STATE (state dir), LIKES_TSV / EMPF_TSV (fallback when Grist is unusable),
NTFY_URL / NTFY_TOPIC / NTFY_TOKEN (no token: print instead of push), GRIST_URL, GRIST_DOC.
"""
import csv
import datetime
import json
import os
import random
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter, defaultdict
from pathlib import Path

STATE = Path(os.environ.get("MUSIK_SUCHE_STATE") or os.environ.get("STATE_DIRECTORY") or "/var/lib/musik-suche")
CACHE = STATE / "cache.json"
API = "https://api.deezer.com"
GRIST = os.environ.get("GRIST_URL", "http://127.0.0.1:8484")
DOC = os.environ.get("GRIST_DOC", "5ci9s1HyCTQD")
# bnet router (services/bnet): a PC's llama-server when healthy, else the lab Ollama; X-Bnet-Host names the machine
LLM_URL, LLM_MODEL = os.environ.get("LLM_URL", "http://127.0.0.1:47810/v1"), "gemma4:12b-it-qat"
SEEDS, RELATED, POOL, KEEP, MIN_SCORE = 40, 5, 200, 60, 6
MAX_PER_ARTIST, MIN_GAP, CACHE_DAYS = 4, 0.13, 30  # 0.13 s gap = under 8 req/s
EMPF_COLS = ["kuenstler", "titel", "genre", "stimmung", "quelle_kuenstler", "deezer_link", "youtube_music_link"]
NEW_COLS = {"bewertung": "Int", "grund": "Text", "gefunden_am": "Date", "rechner": "Text"}

MOOD = {
    "Hardtechno": "Rave", "Techno": "Rave", "Rave-Rap": "Rave",
    "EDM": "Party", "Latin": "Party", "Rock": "Party", "Austro": "Party",
    "Indie": "Chill", "Pop": "Chill", "UK": "Sport",
    "Deutschrap": "Sport", "US-Rap": "Sport", "Balkan": "Sport", "Underground-Rap": "Sport",
    "Entspannung": "Fokus", "Soundtrack": "Fokus", "Fun": "Fun", "Comedy": "Fun",
}
MOODS = sorted(set(MOOD.values()) | {"Traurig"})

_DROP = re.compile(
    r"[\(\[][^\)\]]*\b(feat|ft|featuring|official|video|audio|lyrics?|visuali[sz]er|prod|"
    r"remaster(ed)?|explicit|clip|album|cd)\b[^\)\]]*[\)\]]", re.I)
_TAIL = re.compile(r"\s+-\s+(\d{4}\s+)?(remaster(ed)?|radio edit|single version|album version|live)\b.*$", re.I)
_SPLIT = re.compile(r"\s*(?:,|\+|\bu\. ?a\.|\bfeat\.?|\bft\.?)\s*|\s+x\s+", re.I)


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def norm(s):
    """Lowercase, no accents, no (feat ...)/(Official ...)/remaster noise, only word chars."""
    s = unicodedata.normalize("NFKD", s)
    s = "".join(c for c in s if not unicodedata.combining(c)).lower()
    s = _TAIL.sub("", _DROP.sub(" ", s))
    s = re.sub(r"\b(feat|ft)\b\.?.*$", "", s)
    return re.sub(r"\W+", " ", s).strip()


def split_artists(s):
    return [p.strip() for p in _SPLIT.split(s) if p.strip()]


def name_candidates(s):
    """Main artist first; "A & B" is tried whole (Chase & Status) before falling back to A."""
    parts = split_artists(s) or [s.strip()]
    first = parts[0]
    return [first] + ([first.split(" & ")[0].strip()] if " & " in first else [])


def dedupe(cands, likes):
    """cands: dicts with artist/title. Drops known songs and repeats (by norm artist+title), keeps first."""
    seen, out = set(likes), []
    for c in cands:
        k = (norm(c["artist"]), norm(c["title"]))
        if k[1] and k not in seen:
            seen.add(k)
            out.append(c)
    return out


def mood(genre, bpm):
    m = MOOD.get(genre, "Chill")
    if m == "Sport" and 0 < bpm < 85:
        return "Chill"
    if m == "Chill" and bpm >= 125:
        return "Party"
    if m == "Chill" and 0 < bpm < 80:
        return "Traurig"
    if m == "Party" and 0 < bpm < 100:
        return "Chill"
    return m


def parse_scores(text, n):
    """LLM answer -> {index: (score, stimmung, grund)}; raises ValueError on anything malformed."""
    data = json.loads(text)
    items = data.get("songs") if isinstance(data, dict) else None
    if not isinstance(items, list):
        raise ValueError("no songs list")
    out = {}
    for it in items:
        i, s = it.get("nr"), it.get("score")
        if not (isinstance(i, int) and 1 <= i <= n and isinstance(s, (int, float)) and 1 <= s <= 10):
            raise ValueError("bad item %r" % (it,))
        st = it.get("stimmung") if it.get("stimmung") in MOODS else None
        grund = " ".join(str(it.get("grund", "")).split()[:12])
        out[i - 1] = (int(s), st, grund)
    if not out:
        raise ValueError("empty")
    return out


def selftest():
    assert norm("Song (feat. X) [Official Video]") == norm("SONG") == "song"
    assert norm("Héllo - Remastered 2011") == "hello"
    assert norm("A (Remix)") != norm("A")
    assert norm("Đogani") == norm("đogani") and norm("Beat feat. Y") == "beat"
    assert split_artists("Eno, Morad, MERO") == ["Eno", "Morad", "MERO"]
    assert split_artists("Mija, Djare, Bulch u. a.") == ["Mija", "Djare", "Bulch"]
    assert name_candidates("Chase & Status, Bou") == ["Chase & Status", "Chase"]
    assert name_candidates("Lil Nas X, Jack Harlow") == ["Lil Nas X"]
    likes = {(norm("Eminem"), norm("Lose Yourself"))}
    rows = [{"artist": "Eminem", "title": "Lose Yourself (Official Video)"},
            {"artist": "Eminem", "title": "Stan"}, {"artist": "eminem", "title": "STAN (feat. Dido)"}]
    assert dedupe(rows, likes) == [rows[1]]
    assert mood("Pop", 70) == "Traurig" and mood("Pop", 0) == "Chill" and mood("Balkan", 70) == "Chill"
    assert mood("Hardtechno", 150) == "Rave" and mood("Pop", 128) == "Party"
    ok = parse_scores('{"songs":[{"nr":1,"score":8,"stimmung":"Rave","grund":"a b c"},'
                      '{"nr":2,"score":3,"stimmung":"Quatsch","grund":"x"}]}', 2)
    assert ok == {0: (8, "Rave", "a b c"), 1: (3, None, "x")}
    for bad in ("nope", '{"songs":[{"nr":5,"score":8}]}', '{"songs":[{"nr":1,"score":"hoch"}]}', '{"songs":[]}'):
        try:
            parse_scores(bad, 2)
            raise AssertionError("accepted " + bad)
        except ValueError:
            pass
    assert quota({"A": 3, "B": 1}, 10) == {"A": 8, "B": 2}


def quota(genre_rows, n):
    """Largest-remainder split of n by like counts per genre."""
    total = sum(genre_rows.values())
    q = {g: int(n * c / total) for g, c in genre_rows.items()}
    for g in sorted(genre_rows, key=lambda g: -(n * genre_rows[g] / total - q[g]))[: n - sum(q.values())]:
        q[g] += 1
    return q


# ---------- HTTP (all API JSON is data only) ----------
def http_json(url, data=None, headers=None, timeout=20, method=None):
    h = {"User-Agent": "musik-suche/1", **(headers or {})}
    body = None
    if data is not None:
        body = json.dumps(data).encode()
        h["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=h, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


_cache, _last, _new = {}, 0.0, 0


def load_cache():
    global _cache
    try:
        raw = json.loads(CACHE.read_text())
    except (OSError, ValueError):
        raw = {}
    cut = time.time() - CACHE_DAYS * 86400  # related artists and top tracks change: refetch after a month
    _cache = {k: v for k, v in raw.items() if isinstance(v, list) and len(v) == 2 and v[0] > cut}


def save_cache():
    tmp = CACHE.with_suffix(".tmp")
    tmp.write_text(json.dumps(_cache))
    tmp.replace(CACHE)


def get(path, **params):
    global _last, _new
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    if url in _cache:
        return _cache[url][1]
    for attempt in range(6):
        time.sleep(max(0.0, MIN_GAP - (time.time() - _last)))
        _last = time.time()
        try:
            data = http_json(url)
        except (urllib.error.URLError, TimeoutError, ValueError, OSError):
            time.sleep(2 * (attempt + 1))
            continue
        err = data.get("error") if isinstance(data, dict) else None
        if err:
            if isinstance(err, dict) and err.get("code") == 4:  # quota
                time.sleep(6)
                continue
            data = None  # no data / unknown id: remember the miss
        _cache[url] = [time.time(), data]
        _new += 1
        if _new % 200 == 0:
            save_cache()
        return data
    return None


def rows_of(data):
    return [x for x in (data or {}).get("data", []) if isinstance(x, dict)]


def find_artist(names, titles):
    """Deezer artist id for a liked artist. A track search is the safest way to hit the right one."""
    for name in names:
        for t in titles[:2]:
            q = 'artist:"%s" track:"%s"' % (name.replace('"', ""), re.sub(r"[\"()\[\]]", "", t))
            for tr in rows_of(get("/search/track", q=q, limit=5)):
                a = tr.get("artist") or {}
                if norm(a.get("name", "")) == norm(name) and isinstance(a.get("id"), int):
                    return a["id"]
        ms = [a for a in rows_of(get("/search/artist", q=name, limit=10))
              if norm(a.get("name", "")) == norm(name) and isinstance(a.get("id"), int)]
        if ms:
            return max(ms, key=lambda a: a.get("nb_fan") or 0)["id"]
    return None


def track_of(t, genre, source):
    a = t.get("artist") or {}
    if not (isinstance(t.get("id"), int) and a.get("name") and t.get("title")):
        return None
    return {"id": t["id"], "artist": a["name"], "title": t["title"], "genre": genre, "source": source}


# ---------- Grist / TSV ----------
def grist(path, key, data=None, method=None):
    return http_json("%s/api/docs/%s%s" % (GRIST, DOC, path), data,
                     {"Authorization": "Bearer " + key}, timeout=30, method=method)


def grist_rows(key, table):
    return [r["fields"] for r in grist("/tables/%s/records" % table, key)["records"]]


def read_tsv(path):
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))


def load_inputs():
    """-> (likes, empfehlungen, grist key or None, reason when falling back)."""
    keyfile = Path(os.environ.get("GRIST_KEY_FILE", STATE / "grist-key"))
    try:
        key = keyfile.read_text().strip()
        if not key:
            raise OSError("empty")
    except OSError:
        key, why, code = None, "Grist-Key fehlt", 78  # EX_CONFIG
    if key:
        try:
            return grist_rows(key, "Likes"), grist_rows(key, "Empfehlungen"), key, None
        except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
            key, why, code = None, "Grist-Fehler (%s)" % str(e)[:80], 78 if getattr(e, "code", 0) in (401, 403) else 75  # EX_TEMPFAIL
    if not os.environ.get("LIKES_TSV"):
        why += " und kein LIKES_TSV"
        print("musik-suche:", why, file=sys.stderr)
        try:
            ntfy("Musik-Suche fehlgeschlagen: %s" % why)
        except OSError as e:  # the exit status has to survive
            print("ntfy:", e, file=sys.stderr)
        raise SystemExit(code)
    empf = read_tsv(os.environ["EMPF_TSV"]) if os.environ.get("EMPF_TSV") else []
    return read_tsv(os.environ["LIKES_TSV"]), empf, None, why


# ---------- LLM ----------
def llm(prompt, json_mode):
    """-> (answer text, machine). Router token via LoadCredential; none (dry run) means LLM_URL is plain Ollama."""
    h = {"Content-Type": "application/json"}
    cred = os.environ.get("CREDENTIALS_DIRECTORY")
    if cred and os.path.exists(os.path.join(cred, "bnet-token")):
        with open(os.path.join(cred, "bnet-token")) as f:
            h["Authorization"] = "Bearer " + f.read().strip()
    body = {"model": LLM_MODEL, "temperature": 0, "messages": [{"role": "user", "content": prompt}]}
    if json_mode:
        body["response_format"] = {"type": "json_object"}
    req = urllib.request.Request(LLM_URL + "/chat/completions", data=json.dumps(body).encode(), headers=h)
    with urllib.request.urlopen(req, timeout=600) as r:
        return json.load(r)["choices"][0]["message"]["content"], r.headers.get("X-Bnet-Host") or "bandit-lab"


PROMPT = """Du bewertest Song-Vorschläge für einen Hörer. Seine Lieblingssongs im Genre {genre}:
{refs}

Kandidaten:
{cands}

Bewerte jeden Kandidaten: Wie gut passt er zum Geschmack des Hörers? Antworte nur mit JSON:
{{"songs":[{{"nr":1,"score":7,"stimmung":"Sport","grund":"..."}}, ...]}}
- score: ganze Zahl 1-10 (10 = passt perfekt)
- stimmung: genau eins von {moods}
- grund: Deutsch, höchstens 12 Wörter, warum er passt oder nicht
Ein Eintrag pro Kandidat, nr wie oben."""


def score_batch(batch, refs):
    """Ask twice at most (the router may pick another machine the second time). -> (scores, machine) or (None, None)."""
    msg = PROMPT.format(
        genre=batch[0]["genre"], moods=", ".join(MOODS),
        refs="\n".join("- %s – %s" % (r["kuenstler"], r["titel"]) for r in refs),
        cands="\n".join("%d. %s – %s" % (i + 1, c["artist"], c["title"]) for i, c in enumerate(batch)))
    for _ in range(2):
        try:
            text, machine = llm(msg, True)
            return parse_scores(text, len(batch)), machine
        except (urllib.error.URLError, OSError, ValueError, KeyError, IndexError, TypeError, AttributeError) as e:
            log("batch failed:", str(e)[:120])
    return None, None


# ---------- output ----------
def ntfy(text):
    tok = os.environ.get("NTFY_TOKEN")
    if not tok:
        print("ntfy (not sent):", text)
        return
    req = urllib.request.Request("%s/%s" % (os.environ.get("NTFY_URL", "http://127.0.0.1:2586"),
                                            os.environ.get("NTFY_TOPIC", "mcbots")),
                                 data=text.encode(), headers={"Authorization": "Bearer " + tok, "Title": "Musik-Suche"})
    urllib.request.urlopen(req, timeout=20).close()


def write_grist(key, rows):
    have = {c["id"] for c in grist("/tables/Empfehlungen/columns", key)["columns"]}
    missing = [{"id": c, "fields": {"type": t, "label": c}} for c, t in NEW_COLS.items() if c not in have]
    if missing:
        grist("/tables/Empfehlungen/columns", key, {"columns": missing})
    for i in range(0, len(rows), 100):
        grist("/tables/Empfehlungen/records", key, {"records": [{"fields": r} for r in rows[i:i + 100]]})


def write_tsv(path, rows):
    cols = EMPF_COLS + list(NEW_COLS)
    lines = ["\t".join(cols)] + ["\t".join(re.sub(r"[\t\r\n]+", " ", str(r[c])).strip() for c in cols) for r in rows]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


# ---------- pipeline ----------
def candidates(likes, empf, rng):
    likes = [r for r in likes if r.get("typ", "Song") in ("Song", "Set") and r.get("kuenstler") and r.get("titel")]
    known, taken, seeds = set(), Counter(), {}
    for r in likes:
        for a in split_artists(r["kuenstler"]):
            known.add((norm(a), norm(r["titel"])))
        known.add((norm(r["kuenstler"]), norm(r["titel"])))
        s = seeds.setdefault(name_candidates(r["kuenstler"])[0],
                             {"names": name_candidates(r["kuenstler"]), "genres": Counter(), "titles": []})
        s["genres"][r.get("genre") or "Pop"] += 1
        s["titles"].append(r["titel"])
    for r in empf:
        if r.get("kuenstler") and r.get("titel"):
            known.add((norm(r["kuenstler"]), norm(r["titel"])))
            taken[norm(r["kuenstler"])] += 1
    genre_rows = Counter(r.get("genre") or "Pop" for r in likes)

    cands = []
    for name in rng.sample(sorted(seeds), min(SEEDS, len(seeds))):
        s = seeds[name]
        g = s["genres"].most_common(1)[0][0]
        aid = find_artist(s["names"], s["titles"])
        if aid is None:
            continue
        for t in rows_of(get("/artist/%d/top" % aid, limit=50)):
            cands.append(track_of(t, g, name))
        for x in rows_of(get("/artist/%d/related" % aid, limit=RELATED)):
            if isinstance(x.get("id"), int):
                for t in rows_of(get("/artist/%d/top" % x["id"], limit=10)):
                    cands.append(track_of(t, g, name))
    cands = dedupe([c for c in cands if c], known)
    log("candidates after dedupe:", len(cands), "deezer requests:", _new)

    pools = defaultdict(lambda: defaultdict(list))  # genre -> artist -> tracks
    for c in cands:
        pools[c["genre"]][norm(c["artist"])].append(c)
    for g in pools.values():
        for ts in g.values():
            rng.shuffle(ts)
    chosen = []

    def pick(g):
        arts = [a for a, ts in pools[g].items() if ts and taken[a] < MAX_PER_ARTIST]
        if not arts:
            return False
        a = rng.choice(arts)
        taken[a] += 1
        chosen.append(pools[g][a].pop())
        return True

    for g, q in quota(genre_rows, POOL).items():
        for _ in range(q):
            if not pick(g):
                break
    while len(chosen) < POOL:  # genres that ran dry: refill by like-share from the others
        live = [g for g in genre_rows if any(ts and taken[a] < MAX_PER_ARTIST for a, ts in pools[g].items())]
        if not live:
            break
        pick(rng.choices(live, [genre_rows[g] for g in live])[0])
    return chosen, likes


def main():
    selftest()
    STATE.mkdir(parents=True, exist_ok=True)
    load_cache()
    today = datetime.date.today()
    rng = random.Random(today.toordinal())
    likes, empf, key, why = load_inputs()
    pool, likes = candidates(likes, empf, rng)
    save_cache()
    log("pool:", len(pool), "fallback:", why)

    by_genre = defaultdict(list)
    for r in likes:
        by_genre[r.get("genre") or "Pop"].append(r)
    groups = defaultdict(list)
    for c in pool:
        groups[c["genre"]].append(c)
    batches = [cs[i:i + 10] for cs in groups.values() for i in range(0, len(cs), 10)]

    scored, machines, dropped = [], Counter(), 0
    for n, batch in enumerate(batches):
        refs = rng.sample(by_genre[batch[0]["genre"]], min(5, len(by_genre[batch[0]["genre"]])))
        scores, machine = score_batch(batch, refs)
        if scores is None:
            dropped += 1
            continue
        machines[machine] += 1
        for i, (s, st, grund) in scores.items():
            scored.append((s, batch[i], st, grund, machine))
        log("batch", n + 1, "/", len(batches), "on", machine)
    if not scored:
        ntfy("Musik-Suche fehlgeschlagen: kein LLM hat geantwortet (%d Stapel verworfen)" % dropped)
        raise SystemExit(1)

    best = sorted((x for x in scored if x[0] >= MIN_SCORE), key=lambda x: -x[0])[:KEEP]
    rows = []
    for s, c, st, grund, machine in best:
        if not st:
            bpm = (get("/track/%d" % c["id"]) or {}).get("bpm") or 0
            st = mood(c["genre"], bpm if isinstance(bpm, (int, float)) else 0)
        rows.append({
            "kuenstler": c["artist"], "titel": c["title"], "genre": c["genre"], "stimmung": st,
            "quelle_kuenstler": c["source"], "deezer_link": "https://www.deezer.com/track/%d" % c["id"],
            "youtube_music_link": "https://music.youtube.com/search?q="
                                  + urllib.parse.quote_plus("%s %s" % (c["artist"], c["title"])),
            "bewertung": s, "grund": grund, "rechner": machine,
            # Grist Date cells are seconds since epoch (UTC midnight); the TSV keeps the ISO date
            "gefunden_am": int(datetime.datetime(today.year, today.month, today.day,
                                                 tzinfo=datetime.timezone.utc).timestamp()) if key else today.isoformat(),
        })
    save_cache()
    rechner = "+".join(m for m, _ in machines.most_common())
    log("scored:", len(scored), "kept:", len(rows), "dropped batches:", dropped, "machines:", dict(machines))
    if key:
        write_grist(key, rows)
        ntfy("Musik-Suche: %d neue Songs in Grist (gerechnet auf: %s)" % (len(rows), rechner))
    else:
        out = STATE / ("neu-%s.tsv" % today.isoformat())
        write_tsv(out, rows)
        ntfy("Musik-Suche: %d neue Songs in %s, nicht in Grist: %s (gerechnet auf: %s)"
             % (len(rows), out.name, why, rechner))
    print("new rows:", len(rows))


if __name__ == "__main__":
    main()
