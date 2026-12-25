"""Takes held-back notes out of the shared memory before it leaves for another host.

usage: gedaechtnis-rein.py WORKDIR NOTE...      stdin: tar of data/ and home/, stdout: the same tar without
the NOTEs (paths below data/basic-memory) and without their rows in the index, plus a file `summen`.
Runs in the container image (sqlite_vec) with WORKDIR in RAM. Unknown schema: nothing comes out.
"""
import hashlib
import os
import shutil
import sqlite3
import sys
import tarfile

NOTES = "data/basic-memory/"
STATE = "home/.basic-memory/"
DB = STATE + "memory.db"
KNOWN = set("""accepted_project_note_change alembic_version entity memory_time_index note_content note_file_vacate
note_section observation project relation relation_search_refresh search_index search_vector_chunks
search_vector_embeddings sqlite_sequence""".split())
SHADOW = ("search_index_", "search_vector_embeddings_")


def goes_along(name):
    # of the home directory only what the store needs: its log and its watch status name notes
    parts = ("home", "home/.basic-memory", DB, STATE + "config.json", STATE + "fastembed_cache")
    return name.split("/")[0] == "data" or name in parts or name.startswith(STATE + "fastembed_cache/")


def unpack(work):
    members = []
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as tar:
        for m in tar:
            if m.name.startswith("/") or ".." in m.name.split("/") or not (m.isreg() or m.isdir() or m.issym()):
                sys.exit("unexpected member in the tar")
            if m.isreg():
                path = os.path.join(work, m.name)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "wb") as f:
                    shutil.copyfileobj(tar.extractfile(m), f)
            members.append(m)
    return members


def purge(db, new, held):
    con = sqlite3.connect(db, isolation_level=None)
    tables = dict(con.execute("SELECT name, sql FROM sqlite_master WHERE type = 'table'"))
    unknown = [n for n in tables if n not in KNOWN and not n.startswith(SHADOW)]
    if unknown or "entity" not in tables:
        sys.exit("unknown schema: " + " ".join(unknown))
    vec = "search_vector_embeddings" in tables

    def load_vec(c):
        if vec:
            import sqlite_vec
            c.enable_load_extension(True)
            sqlite_vec.load(c)

    load_vec(con)
    con.execute("PRAGMA foreign_keys = ON")
    con.execute("BEGIN")
    con.execute("CREATE TEMP TABLE held (path TEXT)")
    con.executemany("INSERT INTO held VALUES (?)", [(h,) for h in held])
    con.execute("CREATE TEMP TABLE ids AS SELECT id FROM entity WHERE file_path IN (SELECT path FROM held)")
    ids, paths = "(SELECT id FROM ids)", "(SELECT path FROM held)"
    if vec:
        # a deleted vec0 row can leave its vector in the blob: build the table again from the rows that stay
        rows = con.execute("SELECT rowid, project_id, embedding, source_hash FROM search_vector_embeddings WHERE rowid "
                           f"NOT IN (SELECT id FROM search_vector_chunks WHERE entity_id IN {ids})").fetchall()
        con.execute("DROP TABLE search_vector_embeddings")
        con.execute(tables["search_vector_embeddings"])
        con.executemany("INSERT INTO search_vector_embeddings (rowid, project_id, embedding, source_hash) "
                        "VALUES (?, ?, ?, ?)", rows)
    if "search_vector_chunks" in tables:
        con.execute(f"DELETE FROM search_vector_chunks WHERE entity_id IN {ids}")
    if "search_index" in tables:
        con.execute(f"DELETE FROM search_index WHERE file_path IN {paths} OR entity_id IN {ids} OR from_id IN {ids}")
        con.execute(f"UPDATE search_index SET to_id = NULL WHERE to_id IN {ids}")
    if "accepted_project_note_change" in tables:
        con.execute(f"DELETE FROM accepted_project_note_change WHERE entity_id IN {ids} OR file_path IN {paths} "
                    f"OR previous_file_path IN {paths}")
    if "note_file_vacate" in tables:
        con.execute(f"DELETE FROM note_file_vacate WHERE file_path IN {paths}")
    con.execute(f"DELETE FROM entity WHERE id IN {ids}")  # the other tables follow through ON DELETE CASCADE
    con.execute("COMMIT")
    if "search_index" in tables:
        con.execute("INSERT INTO search_index (search_index) VALUES ('rebuild')")
    if con.execute("PRAGMA foreign_key_check").fetchall():
        sys.exit("broken references")
    con.execute("VACUUM INTO ?", (new,))
    con.close()
    con = sqlite3.connect(new)
    load_vec(con)
    if con.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        sys.exit("quick_check failed")
    con.close()


def read(path):
    with open(path, "rb") as f:
        return f.read()


def prove(work, new, held, members):
    """No longer line of a held-back note is left in the index, unless a note that goes along has it too.
    The overview note lagebild must not have one either, nor the name of such a note."""
    lines = set()
    for h in held:
        lines |= {x.strip() for x in read(work + "/" + NOTES + h).splitlines() if len(x.strip()) >= 24}
    overview = b""
    if os.path.exists(work + "/" + NOTES + "lagebild.md"):
        overview = read(work + "/" + NOTES + "lagebild.md")
    if any(x in overview for x in lines) or any(os.path.basename(h)[:-3].encode() in overview for h in held):
        sys.exit("lagebild has something of a held-back note")
    if new:
        raw = read(new)
        left = {x for x in lines if x in raw}
        for m in members:
            if left and m.isreg() and m.name.startswith("data/") and m.name[len(NOTES):] not in held:
                text = read(os.path.join(work, m.name))
                left = {x for x in left if x not in text}
        if left:
            sys.exit(f"text of held-back notes is still in the index ({len(left)} lines)")


def main():
    work, held = sys.argv[1], sys.argv[2:]
    members = unpack(work)
    names = {m.name for m in members}
    if not all(NOTES + h in names for h in held):
        sys.exit("a held-back note is not there")
    new = ""
    if DB in names:
        new = work + "/rein.db"
        purge(os.path.join(work, DB), new, held)
    prove(work, new, held, members)
    sums = ""
    with tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.GNU_FORMAT) as tar:
        for m in members:
            if not goes_along(m.name) or m.name.removeprefix(NOTES) in held:
                continue
            if not m.isreg():
                tar.addfile(m)
                continue
            path = new if m.name == DB else os.path.join(work, m.name)
            m.size = os.path.getsize(path)
            with open(path, "rb") as f:
                sums += f"{hashlib.file_digest(f, 'sha256').hexdigest()}  {m.name}\n" if m.name.startswith("home/") else ""
                f.seek(0)
                tar.addfile(m, f)
        path = work + "/summen"
        with open(path, "w", encoding="utf-8") as f:
            f.write(sums)
        tar.add(path, "summen")


main()
