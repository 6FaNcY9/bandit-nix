"""Test for vorschlaege.py without a model: python3 vorschlaege.test.py"""

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

here = pathlib.Path(__file__).parent
ready = True
seen = []


class Router(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, body):
        self.send_response(200)
        self.send_header("X-Bnet-Host", "slayer-live")
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def do_GET(self):
        self.reply([{"host": "slayer-live", "ready": ready}])

    def do_POST(self):
        ask = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        prompt = ask["messages"][1]["content"]
        seen.append(prompt)
        if prompt.startswith("Notiz"):  # a string instead of a list: asked again with the forced form
            tags = ["nix", "ssh"] if "response_format" in ask else "nix, ssh"
            answer = {"projekt": "p", "schlagworte": tags, "entscheidungen": [], "offen": []}
        else:
            quote = "Der Umbau ist geliefert und geprüft." if prompt.endswith("Umbau liefern") else "Alten Zweig ganz verwerfen"
            answer = {"status": "erledigt", "beleg": quote}
        self.reply({"choices": [{"message": {"content": f"```json\n{json.dumps(answer)}\n```"}}]})


srv = ThreadingHTTPServer(("127.0.0.1", 0), Router)
threading.Thread(target=srv.serve_forever, daemon=True).start()
tmp = pathlib.Path(tempfile.mkdtemp())
store, out = tmp / "store", tmp / "out"
notes = {
    "sessions/2026-12-01-bandit-src-00000001.md": "---\ntitle: x\n---\n\n## Goal\nTest",
    "sessions/2026-12-01-bandit-sec-00000002.md": "---\ntitle: x\n---\n\n## Goal\nTest",
    "sessions/2026-12-01-bandit-src-00000003.md": "---\ntitle: x\n---\n\nin ~/src/sec/live",
    "projects/p.md": "## Stand\n- Der Umbau ist **geliefert** und geprüft.\n\n## Tasks\n- [ ] Umbau liefern\n- [ ] Alten Zweig ganz verwerfen\n- [x] fertig\n",
    "projects/pentest-heimnetz.md": "## Tasks\n- [ ] geheim\n",
}
for name, text in notes.items():
    (store / name).parent.mkdir(parents=True, exist_ok=True)
    (store / name).write_text(text)


def run(kind):
    seen.clear()
    env = {**os.environ, "MEMORY_STORE": str(store), "VORSCHLAEGE_DIR": str(out), "LLM_URL": f"http://127.0.0.1:{srv.server_port}/v1"}
    subprocess.run([sys.executable, here / "vorschlaege.py", kind], env=env, check=True)
    file = out / f"{kind}.jsonl"
    return {r["id"]: r["antwort"] for r in map(json.loads, file.read_text().splitlines())} if file.exists() else None


ready = False
assert run("notizen") is None and not seen, "slayerpc is away: nobody is asked"
ready = True
assert {k: v["schlagworte"] for k, v in run("notizen").items()} == {"2026-12-01-bandit-src-00000001": ["nix", "ssh"]}
assert len(seen) == 2
run("notizen")
assert not seen, "nothing new: nothing asked"
got = run("aufgaben")
assert {k: v["status"] for k, v in got.items()} == {"p: Umbau liefern": "erledigt", "p: Alten Zweig ganz verwerfen": "offen"}, got
assert {n: (store / n).read_text() for n in notes} == notes, "the store was changed"
print("PASS")
