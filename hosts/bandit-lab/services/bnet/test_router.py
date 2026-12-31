"""Tests for the bnet router: worker choice, Ollama forwarding with retry, auth, fixed device list."""
import http.server
import json
import os
import socket
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import pytest

import router

TOKEN = "lab-token"
AGENT_TOKEN = "agent-token"


def serve(handler_cls):
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler_cls)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, f"http://127.0.0.1:{srv.server_address[1]}"


def fake_agent(name, allowed=True, drop=False, calls=None, ollama_status=200, models=("m",), token=AGENT_TOKEN, start_delay=0):
    calls = calls if calls is not None else []

    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _ok(self, body, code=200):
            data = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.headers["Authorization"] != f"Bearer {token}":
                return self._ok({"error": "unauthorized"}, 401)
            calls.append(("GET", self.path))
            if self.path == "/state":
                return self._ok({"host": name, "state": "idle", "job_allowed": allowed, "job": None, "models": list(models)})
            if self.path.startswith("/ollama/"):
                return self._ok({"served_by": name})

        def do_POST(self):
            if self.headers["Authorization"] != f"Bearer {token}":
                return self._ok({"error": "unauthorized"}, 401)
            n = int(self.headers.get("Content-Length") or 0)
            self.rfile.read(n)
            calls.append(("POST", self.path))
            if self.path == "/job/start":
                time.sleep(start_delay)  # the real agent waits for its Ollama to listen
                return self._ok({}, 200 if allowed else 409)
            if self.path.startswith("/ollama/"):
                if drop:
                    self.connection.close()  # worker vanished mid-request
                    return
                if ollama_status != 200:
                    return self._ok({"error": "ollama not ready"}, ollama_status)
                return self._ok({"served_by": name})

    return serve(H), calls


@pytest.fixture
def lab():
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _do(self):
            n = int(self.headers.get("Content-Length") or 0)
            self.rfile.read(n)
            data = json.dumps({"served_by": "bandit-lab"}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        do_GET = do_POST = _do

    srv, url = serve(H)
    yield url
    srv.shutdown()


def make_router(devices, lab_url, agent_tokens=None):
    tokens = agent_tokens or {d["host"]: AGENT_TOKEN for d in devices if d.get("agent")}
    r = router.Router(devices=devices, token=TOKEN, agent_tokens=tokens, lab_ollama=lab_url)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), r.handler())
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return r, f"http://127.0.0.1:{srv.server_address[1]}"


def call(url, method="GET", token=TOKEN, body=None, batch=False, public=None):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if batch:
        req.add_header("X-Bnet-Batch", "1")
    if public is not None:
        req.add_header("X-Bnet-Public", public)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, None


def test_pick_worker_prefers_order_and_skips_disallowed_and_stale():
    now = 1000.0
    order = ["albert", "slayer"]
    fresh = lambda allowed: {"job_allowed": allowed, "fetched": now - 3, "models": ["m"]}
    assert router.pick_worker({"albert": fresh(True), "slayer": fresh(True)}, order, now) == "albert"
    assert router.pick_worker({"albert": fresh(False), "slayer": fresh(True)}, order, now) == "slayer"
    stale = {"job_allowed": True, "fetched": now - 16}
    assert router.pick_worker({"albert": stale, "slayer": fresh(False)}, order, now) is None
    assert router.pick_worker({}, order, now) is None
    # a PC without the requested model is skipped
    assert router.pick_worker({"albert": fresh(True), "slayer": fresh(True)}, order, now, model="big:70b") is None
    assert router.pick_worker({"albert": {**fresh(True), "models": ["x"]}, "slayer": fresh(True)}, order, now, model="m") == "slayer"



def test_pick_worker_spreads_by_inflight_and_caps_the_lab():
    now = 1000.0
    order = ["albert", "slayer"]
    fresh = {"job_allowed": True, "fetched": now - 3, "models": ["m"]}
    both = {"albert": fresh, "slayer": fresh}
    pick = lambda inflight, states=both: router.pick_worker(states, order, now, model="m", inflight=inflight)
    assert pick({}) == "albert"
    assert pick({"albert": 1}) == "slayer"  # fewest in flight
    assert pick({"albert": 1, "slayer": 1}) is None  # lab has fewer: lab
    assert pick({"albert": 1, "slayer": 1, "bandit-lab": 1}) == "albert"  # tie: a PC, not the lab
    assert pick({"albert": 3, "slayer": 3, "bandit-lab": 1}) == "albert"  # lab capped while a PC can take it
    assert pick({"albert": 2}, {"albert": fresh}) is None  # one PC busy, the lab takes one
    assert pick({"albert": 2, "bandit-lab": 1}, {"albert": fresh}) == "albert"


def test_parallel_requests_spread_and_inflight_is_released(lab):
    (s1, u1), _ = fake_agent("albert")
    (s2, u2), _ = fake_agent("slayer")
    devs = [{"host": "albert", "kind": "pc", "agent": u1}, {"host": "slayer", "kind": "pc", "agent": u2}]
    r, base = make_router(devs, lab)
    r.poll_once()
    r.inflight["albert"] = 1  # a request still runs on albert
    assert call(base + "/api/chat", "POST", body={"model": "m"})[1]["served_by"] == "slayer"
    r.inflight["slayer"] = 1
    assert call(base + "/api/chat", "POST", body={"model": "m"})[1]["served_by"] == "bandit-lab"
    assert r.inflight == {"albert": 1, "slayer": 1, "bandit-lab": 0}  # finished requests are released


def test_failed_worker_releases_its_slot(lab):
    (srv, url), _ = fake_agent("albert", ollama_status=502)
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + "/api/generate", "POST", body={"model": "m"})[1]["served_by"] == "bandit-lab"
    assert r.inflight == {"albert": 0, "bandit-lab": 0}


def test_request_goes_to_allowed_worker(lab):
    (srv, url), calls = fake_agent("albert")
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    code, body = call(base + "/api/generate", "POST", body={"model": "m", "prompt": "hi"})
    assert (code, body["served_by"]) == (200, "albert")
    assert ("POST", "/job/start") in calls
    assert ("POST", "/ollama/api/generate") in calls


def test_slow_job_start_still_goes_to_worker(lab):
    (srv, url), _ = fake_agent("albert", start_delay=0.5)
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    r.timeout = 0.2  # a /state poll would give up long before the job has started
    code, body = call(base + "/api/generate", "POST", body={"model": "m", "prompt": "hi"})
    assert (code, body["served_by"]) == (200, "albert")


def test_worker_refusing_job_falls_back_to_lab(lab):
    (srv, url), _ = fake_agent("albert", allowed=False)
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + "/api/generate", "POST", body={"model": "m"})[1]["served_by"] == "bandit-lab"


def test_worker_dropping_mid_request_is_retried_on_next(lab):
    (s1, u1), _ = fake_agent("albert", drop=True)
    (s2, u2), _ = fake_agent("slayer")
    devs = [{"host": "albert", "kind": "pc", "agent": u1}, {"host": "slayer", "kind": "pc", "agent": u2}]
    r, base = make_router(devs, lab)
    r.poll_once()
    code, body = call(base + "/api/generate", "POST", body={"model": "m"})
    assert (code, body["served_by"]) == (200, "slayer")


def test_wrong_or_missing_token_is_401_everywhere(lab):
    r, base = make_router([], lab)
    for path in ("/devices", "/api/tags"):
        assert call(base + path, token=None)[0] == 401
        assert call(base + path, token="nope")[0] == 401


def test_devices_lists_only_configured_hosts(lab):
    (srv, url), _ = fake_agent("albert")
    devs = [{"host": "albert", "kind": "pc", "agent": url}, {"host": "pong", "kind": "phone"}]
    r, base = make_router(devs, lab)
    r.tailnet_online = lambda: {"albert": True, "pong": False, "jerry": True}  # jerry is someone else's
    r.poll_once()
    code, body = call(base + "/devices")
    assert code == 200
    assert [d["host"] for d in body] == ["albert", "pong"]
    albert = body[0]
    assert albert["online"] is True and albert["state"] == "idle"
    assert albert["job_allowed"] is True and albert["models"]  # why a PC gets no jobs
    assert body[1]["online"] is False and body[1]["state"] is None


@pytest.mark.parametrize("status", [502, 404, 500, 401])
def test_worker_errors_fall_through_to_next(lab, status):
    (s1, u1), _ = fake_agent("albert", ollama_status=status)
    (s2, u2), _ = fake_agent("slayer")
    devs = [{"host": "albert", "kind": "pc", "agent": u1}, {"host": "slayer", "kind": "pc", "agent": u2}]
    r, base = make_router(devs, lab)
    r.poll_once()
    code, body = call(base + "/api/generate", "POST", body={"model": "m"})
    assert (code, body["served_by"]) == (200, "slayer")


def test_request_for_a_model_no_pc_has_goes_to_lab(lab):
    (srv, url), calls = fake_agent("albert", models=("small:8b",))
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + "/api/generate", "POST", body={"model": "big:70b"})[1]["served_by"] == "bandit-lab"
    assert ("POST", "/job/start") not in calls


def test_each_agent_gets_its_own_token(lab):
    (s1, u1), _ = fake_agent("albert", token="tok-albert")
    (s2, u2), _ = fake_agent("slayer", token="tok-slayer")
    devs = [{"host": "albert", "kind": "pc", "agent": u1}, {"host": "slayer", "kind": "pc", "agent": u2}]
    r, base = make_router(devs, lab, agent_tokens={"albert": "tok-albert", "slayer": "tok-slayer"})
    r.poll_once()
    assert set(r.states) == {"albert", "slayer"}


def test_management_calls_never_start_a_job_on_a_pc(lab):
    (srv, url), calls = fake_agent("albert")
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + "/api/tags")[1]["served_by"] == "bandit-lab"
    assert ("POST", "/job/start") not in calls


def fake_llama(healthy=True, name="albert-live"):
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _do(self):
            n = int(self.headers.get("Content-Length") or 0)
            self.rfile.read(n)
            code = 503 if self.path == "/health" and not healthy else 200
            data = json.dumps({"served_by": name}).encode()
            self.send_response(code)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        do_GET = do_POST = _do

    return serve(H)


def test_openai_request_goes_to_reachable_llama_server_else_lab(lab):
    srv, url = fake_llama()
    dev = {"host": "albert-live", "kind": "pc", "llama": url, "models": ["g:12b"]}
    r, base = make_router([dev], lab)
    r.poll_once()
    assert call(base + "/v1/chat/completions", "POST", body={"model": "g:12b"})[1]["served_by"] == "albert-live"
    assert call(base + "/devices")[1][0]["online"] is True
    # a model the stick does not serve, and Ollama calls, stay on the lab
    assert call(base + "/v1/chat/completions", "POST", body={"model": "other"})[1]["served_by"] == "bandit-lab"
    assert call(base + "/api/chat", "POST", body={"model": "g:12b"})[1]["served_by"] == "bandit-lab"
    req = urllib.request.Request(base + "/v1/chat/completions", data=b'{"model": "g:12b"}')
    req.add_header("Authorization", f"Bearer {TOKEN}")
    with urllib.request.urlopen(req, timeout=10) as resp:
        assert resp.headers["X-Bnet-Host"] == "albert-live"
    srv.shutdown()
    srv.server_close()
    r.poll_once()  # stick gone (albert back on Windows): no error, the lab answers
    assert call(base + "/v1/chat/completions", "POST", body={"model": "g:12b"})[1]["served_by"] == "bandit-lab"


def test_private_work_never_reaches_albert(lab):
    real = {d["host"]: d for d in json.load(open(os.path.join(os.path.dirname(router.__file__), "devices.json")))}
    assert [h for h, d in real.items() if not router.may_work(d)] == ["albert", "albert-live"]
    ((_, agent_url), _), (_, url) = fake_agent("albert"), fake_llama()
    devs = [{**real["albert"], "agent": agent_url}, {**real["albert-live"], "llama": url, "models": ["m"]}]
    r, base = make_router(devs, lab)
    r.poll_once()
    for path in ("/v1/chat/completions", "/api/chat"):
        assert call(base + path, "POST", body={"model": "m"})[1]["served_by"] == "bandit-lab"
    assert [(d["online"], d["ready"]) for d in call(base + "/devices")[1]] == [(True, False)] * 2


def test_only_requests_marked_public_reach_albert(lab):
    ((_, agent_url), calls), (_, url) = fake_agent("albert"), fake_llama()
    pc = {"host": "albert", "kind": "pc", "private": False, "agent": agent_url}
    live = {"host": "albert-live", "kind": "pc", "private": False, "llama": url, "models": ["m"]}
    for dev, path in ((pc, "/api/chat"), (pc, "/v1/chat/completions"), (live, "/v1/chat/completions")):
        r, base = make_router([dev], lab)
        r.poll_once()
        del calls[:]
        for mark in (None, "", "0", "true", "1, 0"):
            assert call(base + path, "POST", body={"model": "m"}, public=mark)[1]["served_by"] == "bandit-lab"
        assert not [c for c in calls if c[0] == "POST"]  # not even a job start
        assert call(base + path, "POST", body={"model": "m"}, public="1")[1]["served_by"] == dev["host"]
        d = call(base + "/devices")[1][0]
        assert (d["ready"], d["ready_public"]) == (False, True)


def test_public_request_still_needs_the_pcs_permission(lab):
    (_, url), calls = fake_agent("albert", allowed=False)
    r, base = make_router([{"host": "albert", "kind": "pc", "private": False, "agent": url}], lab)
    r.poll_once()
    assert call(base + "/api/chat", "POST", body={"model": "m"}, public="1")[1]["served_by"] == "bandit-lab"
    assert not [c for c in calls if c[0] == "POST"]
    assert call(base + "/devices")[1][0]["ready_public"] is False


def test_llama_server_still_loading_is_skipped(lab):
    srv, url = fake_llama(healthy=False)
    r, base = make_router([{"host": "albert-live", "kind": "pc", "llama": url, "models": ["g:12b"]}], lab)
    r.poll_once()
    assert call(base + "/v1/chat/completions", "POST", body={"model": "g:12b"})[1]["served_by"] == "bandit-lab"


def test_openai_chat_without_stick_goes_to_idle_windows_pc(lab):
    (srv, url), calls = fake_agent("slayer", models=("g:12b",))
    r, base = make_router([{"host": "slayer", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + "/v1/chat/completions", "POST", body={"model": "g:12b"})[1]["served_by"] == "slayer"
    assert ("POST", "/ollama/v1/chat/completions") in calls
    assert call(base + "/v1/chat/completions", "POST", body={"model": "other"})[1]["served_by"] == "bandit-lab"


@pytest.mark.parametrize("path", ["/v1/completions", "/v1/embeddings"])
def test_other_openai_work_paths_go_to_idle_windows_pc(lab, path):
    (srv, url), calls = fake_agent("albert", models=("qwen35-64k",))
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    assert call(base + path, "POST", body={"model": "qwen35-64k"})[1]["served_by"] == "albert"
    assert ("POST", "/ollama" + path) in calls
    assert call(base + path, "POST", body={"model": "other"})[1]["served_by"] == "bandit-lab"


def test_odd_agent_answer_does_not_break_polling(lab):
    class H(http.server.BaseHTTPRequestHandler):
        body = b"[]"

        def log_message(self, *a):
            pass

        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(H.body)

    srv, url = serve(H)
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()  # a list instead of an object: no state, no crash
    assert "albert" not in r.states
    H.body = json.dumps({"job_allowed": True, "models": ["m", None, 3]}).encode()
    r.poll_once()  # odd model entries are dropped, requests still route
    assert r.states["albert"]["models"] == ["m"]
    assert call(base + "/api/chat", "POST", body={"model": "x"})[1]["served_by"] == "bandit-lab"


def test_dead_devices_do_not_slow_the_round(lab):
    # A blackhole accepts TCP but never answers: each request waits the full timeout.
    bh = socket.socket()
    bh.bind(("127.0.0.1", 0))
    bh.listen(50)
    dead = f"http://127.0.0.1:{bh.getsockname()[1]}"
    (srv, url), _ = fake_agent("albert")
    devs = [{"host": "albert", "kind": "pc", "agent": url}, {"host": "slayer", "kind": "pc", "agent": dead},
            {"host": "slayer-live", "kind": "pc", "llama": dead}]
    r, _ = make_router(devs, lab)
    r.timeout = 0.5
    r.tailnet_online = lambda: {}
    t0 = time.time()
    r.poll_once()
    assert time.time() - t0 < 0.9  # parallel: one timeout, not one per dead device
    assert r.states["albert"]["fetched"] >= t0
    bh.close()


class Stall:
    """Makes a fake PC sit on its work requests: forever, or for delay seconds. After off() its polls fail too."""

    def __init__(self, srv, delay=None):
        self.got = threading.Event()
        self.dead = threading.Event()
        stall = self

        class H(srv.RequestHandlerClass):
            def do_GET(self):
                if not stall.dead.is_set():
                    super().do_GET()

            def do_POST(self):
                if self.path != "/job/start":
                    stall.got.set()
                    time.sleep(delay or 30)
                super().do_POST()

        srv.RequestHandlerClass = H

    def off(self):
        self.dead.set()


def stick(url, host="albert-live", model="m"):
    return {"host": host, "kind": "pc", "llama": url, "models": [model]}


def ask(ex, base, model="m"):
    return ex.submit(lambda: call(base + "/v1/chat/completions", "POST", body={"model": model})[1]["served_by"])


@pytest.mark.parametrize("kind", ["stick", "agent"])
def test_pc_vanishing_mid_request_falls_back_to_lab(lab, kind):
    if kind == "stick":
        srv, url = fake_llama()
        dev = stick(url)
    else:
        (srv, url), _ = fake_agent("albert")
        dev = {"host": "albert", "kind": "pc", "agent": url}
    pc = Stall(srv)
    r, base = make_router([dev], lab)
    r.poll_once()
    with ThreadPoolExecutor() as ex:
        answer = ask(ex, base)
        assert pc.got.wait(5)
        assert r.inflight == {dev["host"]: 1}
        pc.off()
        r.poll_once()
        r.poll_once()
        assert answer.result(timeout=4) == "bandit-lab"
    assert r.inflight == {dev["host"]: 0, "bandit-lab": 0}


@pytest.mark.parametrize("missed", [0, 1])
def test_slow_stick_is_not_abandoned(lab, missed):
    srv, url = fake_llama()
    pc = Stall(srv, delay=2.5)
    r, base = make_router([stick(url)], lab)
    r.poll_once()
    with ThreadPoolExecutor() as ex:
        answer = ask(ex, base)
        assert pc.got.wait(5)
        if missed:
            pc.off()
        r.poll_once()
        assert r.misses["albert-live"] == missed
        assert answer.result(timeout=8) == "albert-live"
    assert r.inflight == {"albert-live": 0}


def test_journal_says_once_when_a_pc_goes_and_returns(lab, capsys):
    r, _ = make_router([stick("http://127.0.0.1:1")], lab)
    answers = iter([True, True, False, True, False, False, False, True])
    r._llama_ok = lambda d: next(answers)
    for _ in range(8):
        r.poll_once()
    # One missed poll is no outage, and a lasting one is said once.
    assert capsys.readouterr().out.splitlines() == ["albert-live is up", "albert-live is gone", "albert-live is up"]


def test_missed_polls_only_count_in_a_row(lab):
    srv, url = fake_llama()
    pc = Stall(srv)
    r, _ = make_router([stick(url)], lab)
    pc.off()
    r.poll_once()
    pc.dead.clear()
    r.poll_once()
    pc.off()
    r.poll_once()
    assert r.misses["albert-live"] == 1


@pytest.mark.parametrize("other_model,redone_by", [("n", "bandit-lab"), ("m", "slayer-live")])
def test_only_the_hanging_request_is_redone(lab, other_model, redone_by):
    s1, u1 = fake_llama()
    s2, u2 = fake_llama(name="slayer-live")
    hanging, slow = Stall(s1), Stall(s2, delay=1.5)
    r, base = make_router([stick(u1), stick(u2, "slayer-live", other_model)], lab)
    r.poll_once()
    with ThreadPoolExecutor() as ex:
        first = ask(ex, base)
        assert hanging.got.wait(5)
        second = ask(ex, base, other_model)  # same model on both: the free stick takes it
        assert slow.got.wait(5)
        assert r.inflight == {"albert-live": 1, "slayer-live": 1}
        hanging.off()
        r.poll_once()
        r.poll_once()
        assert second.result(timeout=5) == "slayer-live"
        assert first.result(timeout=5) == redone_by
    assert not any(r.inflight.values())


def test_closing_a_keep_alive_answer_closes_the_connection(lab):
    srv = socket.create_server(("127.0.0.1", 0))
    r, _ = make_router([stick(f"http://127.0.0.1:{srv.getsockname()[1]}")], lab)
    r.llama_up = {"albert-live"}
    with ThreadPoolExecutor() as ex:
        answer = ex.submit(r.open_upstream, "POST", "/v1/chat/completions", b'{"model": "m"}')
        conn, _ = srv.accept()
        conn.settimeout(5)
        got = b""
        while not got.endswith(b"}"):
            got += conn.recv(65536)
        assert b"Connection: close" in got
        conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhel")  # ignores Connection: close
        up = answer.result(timeout=5)
    assert (up.status, up.read1(65536)) == (200, b"hel")
    up.close()
    assert conn.recv(1) == b""
    conn.close()
    srv.close()


def test_devices_say_who_is_ready_and_what_a_stick_serves(lab):
    srv, url = fake_llama()
    (s1, u1), _ = fake_agent("albert")
    (s2, u2), _ = fake_agent("slayer", allowed=False)
    devs = [{"host": "albert", "kind": "pc", "agent": u1}, {"host": "slayer", "kind": "pc", "agent": u2},
            stick(url), {"host": "pong", "kind": "phone"}]
    r, base = make_router(devs, lab)
    pc = Stall(srv)
    r.poll_once()
    view = lambda: {d["host"]: (d["ready"], d["models"]) for d in call(base + "/devices")[1]}
    assert view() == {"albert": (True, ["m"]), "slayer": (False, ["m"]), "albert-live": (True, ["m"]), "pong": (False, None)}
    pc.off()
    r.poll_once()
    r.states["albert"]["fetched"] -= router.STALE_SEC + 1
    assert view() == {"albert": (False, ["m"]), "slayer": (False, ["m"]), "albert-live": (False, ["m"]), "pong": (False, None)}


class HoldingLab:
    """A lab that holds its requests for model m until go is set, and counts how many it has at once."""

    def __init__(self, status=200):
        self.now = self.peak = 0
        self.seen = []
        self.go = threading.Event()
        lock = threading.Lock()
        lab = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                model = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["model"]
                with lock:
                    lab.seen.append(model)
                    lab.now += 1
                    lab.peak = max(lab.peak, lab.now)
                if model == "m":
                    lab.go.wait(8)
                    time.sleep(0.1)
                with lock:
                    lab.now -= 1
                self.send_response(status if model == "m" else 200)
                self.end_headers()
                self.wfile.write(b'{"served_by": "bandit-lab"}')

        _, self.url = serve(H)


def wait_for(cond):
    until = time.time() + 5
    while not cond() and time.time() < until:
        time.sleep(0.02)
    assert cond()


def assert_all_free(r):
    assert not any(r.inflight.values())
    n = router.LAB_BATCH_MAX
    assert [r.batch_slots.acquire(blocking=False) for _ in range(n + 1)] == [True] * n + [False]


def post(base, model="m", batch=False):
    return call(base + "/v1/chat/completions", "POST", body={"model": model}, batch=batch)


def vanishing_stick():
    srv, url = fake_llama()
    return Stall(srv), stick(url)


ANSWER = (200, {"served_by": "bandit-lab"})


@pytest.mark.parametrize("status", [200, 500])
@pytest.mark.parametrize("pc", ["none", "vanishes", "turns busy"])
def test_batch_requests_never_flood_the_lab(pc, status):
    lab = HoldingLab(status)
    devs = []
    if pc == "vanishes":
        stall, dev = vanishing_stick()
        devs = [dev]
    elif pc == "turns busy":
        (_, url), calls = fake_agent("albert", allowed=False)  # refuses /job/start
        devs = [{"host": "albert", "kind": "pc", "agent": url}]
    r, base = make_router(devs, lab.url)
    r.poll_once()
    if pc == "turns busy":
        r.states["albert"]["job_allowed"] = True  # as the last poll still saw it
    with ThreadPoolExecutor(max_workers=8) as ex:
        answers = [ex.submit(post, base, batch=True) for _ in range(8)]
        if pc == "vanishes":
            wait_for(lambda: r.inflight.get("albert-live") == 8)
            stall.off()
            r.poll_once()
            r.poll_once()
        wait_for(lambda: lab.now == router.LAB_BATCH_MAX)
        time.sleep(0.3)  # time for a fourth to slip through
        lab.go.set()
        assert [a.result(timeout=8) for a in answers] == [ANSWER if status == 200 else (500, None)] * 8
    assert lab.peak == router.LAB_BATCH_MAX
    assert len(lab.seen) == 8
    if pc == "turns busy":
        assert ("POST", "/job/start") in calls
    assert_all_free(r)


@pytest.mark.parametrize("vanishes", [False, True])
def test_requests_without_the_batch_header_never_wait(vanishes):
    lab = HoldingLab()
    stall, dev = vanishing_stick()
    r, base = make_router([dev] if vanishes else [], lab.url)
    r.poll_once()
    for _ in range(router.LAB_BATCH_MAX):
        r.batch_slots.acquire()  # batch work fills its slots
    with ThreadPoolExecutor(max_workers=5) as ex:
        answers = [ex.submit(post, base) for _ in range(5)]
        if vanishes:
            wait_for(lambda: r.inflight.get("albert-live") == 5)
            stall.off()
            r.poll_once()
            r.poll_once()
        wait_for(lambda: lab.now == 5)
        lab.go.set()
        assert [a.result(timeout=8) for a in answers] == [ANSWER] * 5
    r.batch_slots.release(router.LAB_BATCH_MAX)
    assert_all_free(r)


def test_client_hanging_up_while_waiting_never_reaches_the_lab():
    lab = HoldingLab()
    r, base = make_router([], lab.url)
    noticed = threading.Event()
    real = r.open_upstream

    def spy(*a):
        try:
            return real(*a)
        except router.ClientGone:
            noticed.set()
            raise

    r.open_upstream = spy
    with ThreadPoolExecutor(max_workers=3) as ex:
        answers = [ex.submit(post, base, batch=True) for _ in range(3)]
        wait_for(lambda: lab.now == 3)
        host, port = base.removeprefix("http://").split(":")
        with socket.create_connection((host, int(port))) as c:
            c.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nX-Bnet-Batch: 1\r\nContent-Length: 17\r\n"
                      + f"Authorization: Bearer {TOKEN}\r\n\r\n".encode() + b'{"model": "gone"}')
            time.sleep(0.3)  # it waits for a slot now
        assert not noticed.is_set()
        lab.go.set()
        assert [a.result(timeout=8) for a in answers] == [ANSWER] * 3
        assert noticed.wait(5)
    assert lab.seen == ["m"] * 3
    assert_all_free(r)


def test_pc_vanishing_during_job_start_falls_back_quickly(lab):
    (srv, url), calls = fake_agent("albert", start_delay=30)
    pc = Stall(srv)
    r, base = make_router([{"host": "albert", "kind": "pc", "agent": url}], lab)
    r.poll_once()
    with ThreadPoolExecutor() as ex:
        answer = ex.submit(post, base)
        wait_for(lambda: ("POST", "/job/start") in calls)
        pc.off()
        r.poll_once()
        r.poll_once()
        assert answer.result(timeout=4) == ANSWER
    assert_all_free(r)
