"""bnet router on bandit-lab.

Polls the bnet agents on the user's PCs, lists the user's devices, and serves an Ollama-compatible API
(/api/*) that runs each request on an idle PC when one may take it, otherwise on the lab's own Ollama.
OpenAI requests (/v1/*) go to a reachable llama-server (the Swiss USB stick, through its tunnel) that
serves the model, then (chat/completions/embeddings) to an idle PC's Ollama, otherwise to the lab's Ollama, which speaks /v1 too.
Every endpoint needs the bearer token (it reveals who is at which PC).

Run: python3 router.py --devices devices.json --listen 100.125.161.81:47810 --lab-ollama http://127.0.0.1:11434
The token is read from $CREDENTIALS_DIRECTORY/token (systemd LoadCredential) or --token-file.
"""
import argparse
import hmac
import http.client
import http.server
import json
import os
import select
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

STALE_SEC = 15
POLL_SEC = 5
GONE_MISSES = 2  # missed polls in a row until a PC counts as gone and its waiting requests move on
RELAY_ERRORS = (urllib.error.URLError, http.client.HTTPException, ConnectionError, TimeoutError, OSError)
# Only real work goes to the PCs; listing, pulling or deleting models always means the lab's own Ollama.
# /v1 work paths: Ollama on the Windows PCs speaks them too, so it is their turn when no stick serves them.
LAB = "bandit-lab"
LAB_MAX_WHILE_PC = 1  # in-flight requests the lab takes while a PC could take them too
LAB_BATCH_MAX = 3  # requests with "X-Bnet-Batch: 1" the lab runs at once, whatever the PCs do; others never wait
SEND_TIMEOUT = 10  # connect, send the body, read the headers once they start
RELAY_TIMEOUT = 1800
JOB_START_TIMEOUT = 30  # > the agent's 20-s ready wait in Start-BnetJob
WORK_PATHS = ("/api/generate", "/api/chat", "/api/embed", "/api/embeddings",
              "/v1/chat/completions", "/v1/completions", "/v1/embeddings")


def may_work(d, public=False):
    """Requests carry private notes, searches and music taste: a PC with "private": false (albert) gets only
    those the caller marks as public (header "X-Bnet-Public: 1")."""
    return public or d.get("private", True)


class ClientGone(Exception):
    """The client hung up while its request waited for the lab."""


def _hung_up(sock):
    try:
        return bool(select.select([sock], [], [], 0)[0]) and sock.recv(1, socket.MSG_PEEK) == b""
    except ConnectionError:
        return True


def _model_key(name):
    return name if ":" in name else name + ":latest"


def pick_worker(states, order, now, exclude=(), model=None, inflight=None):
    """Eligible PC (fresh state, job allowed, has the model) with the fewest in-flight requests, ties in config
    order; None means: the lab. The lab wins only with strictly fewer in-flight requests and, while a PC is
    eligible, takes at most LAB_MAX_WHILE_PC of them (its GPU runs hot)."""
    inflight = inflight or {}
    eligible = []
    for host in order:
        s = states.get(host)
        if host in exclude or not s:
            continue
        if now - s.get("fetched", 0) > STALE_SEC:
            continue
        if model and _model_key(model) not in {_model_key(m) for m in s.get("models") or []}:
            continue
        if s.get("job_allowed"):
            eligible.append(host)
    if not eligible:
        return None
    best = min(eligible, key=lambda h: inflight.get(h, 0))  # min() keeps the first of equals: config order
    lab = inflight.get(LAB, 0)
    if lab < inflight.get(best, 0) and lab < LAB_MAX_WHILE_PC:
        return None
    return best


class Router:
    def __init__(self, devices, token, agent_tokens, lab_ollama, timeout=3):
        self.devices = devices
        self.token = token
        self.agent_tokens = agent_tokens  # one per PC: a friend who reads his PC's token can't steer the other
        self.lab_ollama = lab_ollama.rstrip("/")
        self.timeout = timeout
        self.states = {}
        self.online = {}
        self.last_seen = {}
        self.llama_up = set()
        self.misses = {}  # host -> polls missed in a row
        self.logged_up = {}  # host -> what the journal last said about it
        self.inflight = {}  # host -> requests it works on right now, so parallel requests spread
        self.batch_slots = threading.Semaphore(LAB_BATCH_MAX)
        self.lock = threading.Lock()

    # --- polling -------------------------------------------------------------------------------
    def tailnet_online(self):
        """{tailnet host name: online} from the local tailscale; empty when it cannot be read."""
        try:
            out = subprocess.run(["tailscale", "status", "--json"], capture_output=True, text=True, timeout=5).stdout
            st = json.loads(out)
        except (OSError, subprocess.SubprocessError, ValueError):
            return {}
        peers = list((st.get("Peer") or {}).values()) + [st.get("Self") or {}]
        return {p.get("HostName", "").lower(): bool(p.get("Online", True)) for p in peers if p.get("HostName")}

    def _agent_auth(self, d):
        return {"Authorization": f"Bearer {self.agent_tokens[d['host']]}"}

    def _fetch_state(self, d):
        try:
            req = urllib.request.Request(d["agent"].rstrip("/") + "/state", headers=self._agent_auth(d))
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                s = json.loads(r.read())
        except RELAY_ERRORS + (ValueError,):
            return None
        if not isinstance(s, dict):
            return None
        # Only names: a number or null in models would crash pick_worker under the lock.
        models = s.get("models")
        s["models"] = [m for m in models if isinstance(m, str)] if isinstance(models, list) else []
        s["fetched"] = time.time()  # per answer, so a slow device does not age the others
        return s

    def _llama_ok(self, d):
        try:
            # Not reachable (PC off or on Windows, tunnel down) or still loading (503): skip it silently.
            with urllib.request.urlopen(d["llama"].rstrip("/") + "/health", timeout=self.timeout):
                return True
        except RELAY_ERRORS:
            return False

    def poll_once(self):
        # All devices at once: a PC that is off costs one timeout per round, not one per device.
        agents = [d for d in self.devices if d.get("agent")]
        sticks = [d for d in self.devices if d.get("llama")]
        with ThreadPoolExecutor(max_workers=len(agents) + len(sticks) + 1) as ex:
            online = ex.submit(self.tailnet_online)
            got = ex.map(self._fetch_state, agents)
            sticks_ok = ex.map(self._llama_ok, sticks)
            states = {d["host"]: s for d, s in zip(agents, got) if s}
            llama_up = {d["host"] for d, ok in zip(sticks, sticks_ok) if ok}
            online = online.result()
        now = time.time()
        with self.lock:
            self.states = states
            self.llama_up = llama_up
            self.online = online
            for d in agents + sticks:
                h = d["host"]
                up = h in states or h in llama_up
                self.misses[h] = 0 if up else self.misses.get(h, 0) + 1
                if up != self.logged_up.get(h) and (up or self.misses[h] >= GONE_MISSES):
                    self.logged_up[h] = up
                    print(f"{h} {'is up' if up else 'is gone'}", flush=True)  # journal: once per change
            for d in self.devices:
                if self._is_online(d):
                    self.last_seen[d["host"]] = now

    def _is_online(self, d):
        return d["host"] in self.states or d["host"] in self.llama_up or self.online.get(d.get("tailnet", d["host"]).lower(), False)

    def devices_view(self):
        now = time.time()
        with self.lock:
            out = []
            for d in self.devices:
                s = self.states.get(d["host"]) or {}
                fresh = now - s.get("fetched", 0) <= STALE_SEC
                seen = self.last_seen.get(d["host"])
                works = d["host"] in self.llama_up or bool(fresh and s.get("job_allowed"))
                out.append({
                    "host": d["host"], "kind": d["kind"], "online": self._is_online(d),
                    "state": s.get("state"), "job": s.get("job"), "job_allowed": s.get("job_allowed"),
                    "models": d.get("models") if d.get("llama") else s.get("models"),
                    # gets work right now
                    "ready": may_work(d) and works,
                    "ready_public": works,  # ... if the request is marked public
                    "last_seen": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(seen)) if seen else None,
                })
            return out

    # --- forwarding ----------------------------------------------------------------------------
    def release(self, host, slot=False):
        """The request on host is done (answered or failed); slot: it held one of the LAB_BATCH_MAX slots."""
        if slot:
            self.batch_slots.release()
        with self.lock:
            self.inflight[host] = max(0, self.inflight.get(host, 0) - 1)

    def _relay(self, host, base, method, path, body, headers=None, limit=RELAY_TIMEOUT):
        """Response from a PC. A PC that loses power never resets the connection, so while waiting for the headers
        this watches the polls and raises ConnectionError once the host is gone. Errors as in RELAY_ERRORS."""
        u = urllib.parse.urlsplit(base)
        headers = {**(headers or {}), "Connection": "close"}
        if body is not None:
            headers["Content-Type"] = "application/json"
        deadline = time.monotonic() + limit
        conn = http.client.HTTPConnection(u.netloc, timeout=SEND_TIMEOUT)
        try:
            conn.request(method, u.path.rstrip("/") + path, body=body, headers=headers)
            sock = conn.sock
            while not select.select([sock], [], [], 1)[0]:
                with self.lock:
                    gone = self.misses.get(host, 0) >= GONE_MISSES
                if gone:
                    raise ConnectionError(f"{host} is gone")
                if time.monotonic() > deadline:
                    raise TimeoutError(f"{host} did not answer")
            up = conn.getresponse()
            if up.status >= 300:  # like urlopen's HTTPError
                up.close()
                raise http.client.HTTPException(f"{host}: HTTP {up.status}")
            sock.settimeout(RELAY_TIMEOUT)
            # As urlopen does: the response keeps the socket open for itself, so closing it ends the connection
            # even when the server wanted keep-alive.
            sock.close()
            conn.sock = None
        except BaseException:
            conn.close()
            raise
        up.bnet_host = host
        up.bnet_slot = False
        return up

    def open_upstream(self, method, path, body, batch=False, client=None, public=False):
        """Response from the first worker that takes the request, else from the lab Ollama. A batch request waits
        for its slot there and raises ClientGone when client (its socket) has hung up by then."""
        deadline = time.monotonic() + RELAY_TIMEOUT
        order = [d["host"] for d in self.devices if d.get("agent") and may_work(d, public)] if path in WORK_PATHS else []
        by_host = {d["host"]: d for d in self.devices}
        try:
            model = json.loads(body or b"{}").get("model")
        except (ValueError, AttributeError):
            model = None
        if path.startswith("/v1/"):
            sticks = [d for d in self.devices if d.get("llama") and may_work(d, public) and
                      (not model or _model_key(model) in {_model_key(m) for m in d.get("models") or []})]
            while True:
                with self.lock:
                    up = [d for d in sticks if d["host"] in self.llama_up]
                    if not up:
                        break
                    d = min(up, key=lambda d: self.inflight.get(d["host"], 0))  # ties: config order
                    self.inflight[d["host"]] = self.inflight.get(d["host"], 0) + 1
                sticks.remove(d)
                try:
                    return self._relay(d["host"], d["llama"], method, path, body)
                except RELAY_ERRORS + (ValueError,):  # ValueError: a path http.client cannot send
                    self.release(d["host"])  # gone mid-request or refused: the next stick, a PC or the lab answers
        tried = set()
        while True:
            with self.lock:
                host = pick_worker(self.states, order, time.time(), exclude=tried, model=model, inflight=self.inflight)
                if host is not None:
                    self.inflight[host] = self.inflight.get(host, 0) + 1
            if host is None:
                break
            tried.add(host)
            d = by_host[host]
            try:
                # The agent answers only once its Ollama listens (up to 20 s on albert), far longer than a /state poll.
                self._relay(host, d["agent"], "POST", "/job/start", b'{"kind":"ollama"}', self._agent_auth(d),
                            limit=JOB_START_TIMEOUT).close()
                return self._relay(host, d["agent"], method, "/ollama" + path, body, self._agent_auth(d))
            except RELAY_ERRORS:
                # Refused (409), not ready or killed by the user returning (502), model gone (404), bad token:
                # whatever went wrong on this PC, the next PC or the lab answers instead.
                self.release(host)
        req = urllib.request.Request(self.lab_ollama + path, method=method, data=body)
        if body is not None:
            req.add_header("Content-Type", "application/json")
        if batch and not self.batch_slots.acquire(timeout=max(0, deadline - time.monotonic())):
            raise TimeoutError("the lab is busy with other batch requests")
        with self.lock:
            self.inflight[LAB] = self.inflight.get(LAB, 0) + 1
        try:
            if batch and _hung_up(client):
                raise ClientGone
            up = urllib.request.urlopen(req, timeout=1800)
        except BaseException:
            self.release(LAB, batch)
            raise
        up.bnet_host = LAB
        up.bnet_slot = batch
        return up

    def handler(self):
        router = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, fmt, *args):
                pass

            def _json(self, code, obj):
                data = json.dumps(obj).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def _authorized(self):
                got = self.headers.get("Authorization", "")
                return got.startswith("Bearer ") and hmac.compare_digest(got[7:].encode(), router.token.encode())

            def _dispatch(self):
                if not self._authorized():
                    return self._json(401, {"error": "unauthorized"})
                if self.command == "GET" and self.path == "/devices":
                    return self._json(200, router.devices_view())
                if self.path.startswith(("/api/", "/v1/")):
                    n = int(self.headers.get("Content-Length") or 0)
                    body = self.rfile.read(n) if n else None
                    try:
                        up = router.open_upstream(self.command, self.path, body,
                                                  self.headers.get("X-Bnet-Batch") == "1", self.connection,
                                                  self.headers.get("X-Bnet-Public") == "1")
                    except ClientGone:
                        return
                    except urllib.error.HTTPError as e:
                        return self._json(e.code, {"error": str(e)})
                    except RELAY_ERRORS as e:
                        return self._json(502, {"error": f"no ollama reachable: {e}"})
                    try:
                        model = json.loads(body or b"{}").get("model")
                    except (ValueError, AttributeError):
                        model = None
                    try:
                        with up:
                            print(f"{self.command} {self.path} model={model} -> {up.bnet_host}", flush=True)  # journal: who did the work
                            self.send_response(up.status)
                            self.send_header("Content-Type", up.headers.get("Content-Type", "application/json"))
                            self.send_header("X-Bnet-Host", up.bnet_host)  # which machine did the work
                            self.end_headers()  # HTTP/1.0: the body ends when we close, so streams relay as-is
                            while chunk := up.read1(65536) if hasattr(up, "read1") else up.read(65536):
                                self.wfile.write(chunk)
                                self.wfile.flush()
                    finally:
                        router.release(up.bnet_host, up.bnet_slot)
                    return
                return self._json(404, {"error": "not found"})

            do_GET = do_POST = do_DELETE = _dispatch

        return Handler


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--devices", required=True)
    ap.add_argument("--listen", required=True, help="host:port, the lab's Tailscale address")
    ap.add_argument("--lab-ollama", default="http://127.0.0.1:11434")
    ap.add_argument("--token-file", default=os.path.join(os.environ.get("CREDENTIALS_DIRECTORY", "/etc/bnet"), "token"))
    a = ap.parse_args()
    token = open(a.token_file).read().strip()
    devices = json.load(open(a.devices))
    cred = os.path.dirname(a.token_file)
    # $CREDENTIALS_DIRECTORY/agent-<host>: each PC's own token (systemd LoadCredential, see default.nix).
    agent_tokens = {d["host"]: open(os.path.join(cred, "agent-" + d["host"])).read().strip()
                    for d in devices if d.get("agent")}
    r = Router(devices, token=token, agent_tokens=agent_tokens, lab_ollama=a.lab_ollama)

    def poll():
        while True:
            try:
                r.poll_once()
            except Exception as e:  # a dead poll thread would send every request to the lab, silently
                print(f"poll failed: {e!r}", flush=True)
            time.sleep(POLL_SEC)

    threading.Thread(target=poll, daemon=True).start()
    host, port = a.listen.rsplit(":", 1)
    http.server.ThreadingHTTPServer((host, int(port)), r.handler()).serve_forever()


if __name__ == "__main__":
    main()
