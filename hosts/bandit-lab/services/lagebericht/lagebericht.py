#!/usr/bin/env python3
"""Daily lab digest: collects facts (read only), lets the lab LLM phrase them, pushes to ntfy.

Never changes anything. Env: BACKUP_UNITS (space separated), GRAFANA_URL,
LLM_URL, NTFY_URL/NTFY_TOPIC/NTFY_TOKEN, DRY_RUN=1 (print instead of push). The Grafana admin
password comes from $CREDENTIALS_DIRECTORY/grafana-password (LoadCredential).
"""
import base64
import datetime
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request

GRAFANA = os.environ.get("GRAFANA_URL", "http://127.0.0.1:3000")
# bnet router (services/bnet): a PC llama-server when healthy, else the lab Ollama
LLM_URL = os.environ.get("LLM_URL", "http://127.0.0.1:47810/v1")
MODEL = "gemma4:12b-it-qat"
IFACES = "en.*|wl.*|eth.*"  # physical uplinks; bridges, veths and tailscale0 are noise
BACKUP_MAX_AGE_H = 36  # all BACKUP_UNITS run daily; a success older than this means the timer stopped
TRAFFIC_FACTOR, TRAFFIC_FLOOR = 3, 1 << 30  # under 1 GiB a day a 3x jump is not worth a push


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True, timeout=30).stdout


def http_json(url, data=None, headers=None, timeout=20):
    h = dict(headers or {})
    body = None
    if data is not None:
        body = json.dumps(data).encode()
        h["Content-Type"] = "application/json"
    with urllib.request.urlopen(urllib.request.Request(url, data=body, headers=h), timeout=timeout) as r:
        return json.load(r)


def grafana_auth():
    cred = os.environ.get("CREDENTIALS_DIRECTORY")
    if not cred:
        raise RuntimeError("kein Grafana-Passwort")
    with open(os.path.join(cred, "grafana-password")) as f:
        pw = f.read().strip()
    return {"Authorization": "Basic " + base64.b64encode(("admin:" + pw).encode()).decode()}


def prom(query, auth):
    url = "%s/api/datasources/proxy/uid/prometheus/api/v1/query?%s" % (GRAFANA, urllib.parse.urlencode({"query": query}))
    r = http_json(url, headers=auth, timeout=30)
    if r.get("status") != "success":
        raise RuntimeError("prometheus: %s" % r.get("error"))
    return r["data"]["result"]


def parse_ts(s):
    """Go/RFC3339 timestamp with nanoseconds -> aware datetime, None for zero/empty."""
    if not s or s.startswith("0001-"):
        return None
    s = s.replace("Z", "+00:00")
    if "." in s:  # trim fraction to 6 digits for fromisoformat on older pythons
        head, rest = s.split(".", 1)
        frac = rest[: len(rest) - len(rest.lstrip("0123456789"))]
        s = head + "." + frac[:6].ljust(6, "0") + rest[len(frac):]
    return datetime.datetime.fromisoformat(s)


def tailscale_facts(status, now):
    offline, new = [], []
    for p in (status.get("Peer") or {}).values():
        if "tag:mullvad-exit-node" in (p.get("Tags") or []):
            continue  # Mullvad rotates its exit nodes; they are not our devices
        name = p.get("HostName") or p.get("DNSName", "?")
        seen, created = parse_ts(p.get("LastSeen")), parse_ts(p.get("Created"))
        if not p.get("Online") and seen and datetime.timedelta(hours=24) < now - seen < datetime.timedelta(days=7):
            offline.append("%s (offline seit %s)" % (name, seen.astimezone().strftime("%d.%m. %H:%M")))
        if created and now - created < datetime.timedelta(hours=24):
            new.append(name)
    return sorted(offline), sorted(new)


def backup_facts(units, now):
    out = []
    for u in units:
        props = dict(l.split("=", 1) for l in run("systemctl", "show", u, "--timestamp=unix", "-p", "LoadState,Result,ActiveState,"
                                                  "ExecMainExitTimestamp,InactiveEnterTimestamp").splitlines() if "=" in l)
        if props.get("LoadState") != "loaded":
            raise RuntimeError("%s nicht geladen" % u)
        ts = props.get("ExecMainExitTimestamp") or props.get("InactiveEnterTimestamp") or ""  # "@<unix>" or empty
        when = datetime.datetime.fromtimestamp(int(ts[1:]), datetime.timezone.utc) if ts.startswith("@") else None
        out.append({"unit": u, "result": props.get("Result"), "state": props.get("ActiveState"),
                    "last": when.astimezone().strftime("%d.%m. %H:%M") if when else "",
                    "age_h": (now - when).total_seconds() / 3600 if when else None})
    return out


def problems(f):
    """Deterministic problem lines from the facts; the LLM text can never drop one of these."""
    p = ["Dienst ausgefallen: %s" % u for u in f.get("failed_units", [])]
    for b in f.get("backups", []):
        if b["result"] != "success" or b["state"] == "failed":
            p.append("Backup %s: %s (zuletzt %s)" % (b["unit"], b["result"], b["last"] or "unbekannt"))
        elif (b.get("age_h") or 0) > BACKUP_MAX_AGE_H:  # unknown age (not run since boot) stays quiet
            p.append("Backup %s: zu alt (zuletzt %s)" % (b["unit"], b["last"]))
    p += ["Alarm: %s" % a for a in f.get("grafana_alerts", [])]
    p += ["Ziel down: %s" % t for t in f.get("prometheus_down", [])]
    p += ["Prüfung fehlgeschlagen: %s" % t for t in f.get("probes_failed", [])]
    p += ["Gerät offline: %s" % d for d in f.get("tailscale_offline", [])]
    p += ["Neues Gerät im Tailnet: %s" % d for d in f.get("tailscale_new", [])]
    p += ["Viel Verkehr: %s" % t for t in f.get("traffic", [])]
    p += ["nicht prüfbar: %s" % x for x in f.get("nicht_pruefbar", [])]
    return p


def collect():
    now = datetime.datetime.now(datetime.timezone.utc)
    f = {"zeit": now.astimezone().strftime("%Y-%m-%d %H:%M"), "nicht_pruefbar": []}

    def check(name, fn):
        try:
            fn()
        except Exception as e:  # any failing check is reported, never fatal
            print("check %s failed: %s" % (name, e), file=sys.stderr)
            f["nicht_pruefbar"].append(name)

    def failed():
        f["failed_units"] = sorted(l.split()[0] for l in run("systemctl", "--failed", "--plain", "--no-legend").splitlines() if l.strip())

    def backups():
        f["backups"] = backup_facts(os.environ.get("BACKUP_UNITS", "").split(), now)

    def tailscale():
        f["tailscale_offline"], f["tailscale_new"] = tailscale_facts(json.loads(run("tailscale", "status", "--json")), now)

    check("systemd", failed)
    check("Backups", backups)
    check("Tailscale", tailscale)
    try:
        auth = grafana_auth()
    except Exception:
        f["nicht_pruefbar"] += ["Grafana-Alarme", "Prometheus", "Verkehr"]
        return f

    def alerts():
        a = http_json(GRAFANA + "/api/alertmanager/grafana/api/v2/alerts?active=true&silenced=false&inhibited=false", headers=auth)
        if not isinstance(a, list):
            raise RuntimeError("keine Alarmliste")
        f["grafana_alerts"] = sorted({x.get("labels", {}).get("alertname", "?") for x in a})

    def down():
        f["prometheus_down"] = sorted("%s %s" % (r["metric"].get("job", "?"), r["metric"].get("instance", "?")) for r in prom("up == 0", auth))
        f["probes_failed"] = sorted(r["metric"].get("instance", "?") for r in prom("probe_success == 0", auth))

    def traffic():
        sel = '{device=~"%s"}' % IFACES
        q = "sum by (device) (increase(node_network_receive_bytes_total%s[%s]) + increase(node_network_transmit_bytes_total%s[%s]))"
        day = {r["metric"]["device"]: float(r["value"][1]) for r in prom(q % (sel, "24h", sel, "24h"), auth)}
        week = {r["metric"]["device"]: float(r["value"][1]) / 7 for r in prom(q % (sel, "7d", sel, "7d"), auth)}
        f["traffic"] = ["%s %.1f GB in 24 h (sonst %.1f GB/Tag)" % (d, v / 1e9, week[d] / 1e9)
                        for d, v in sorted(day.items())
                        if v > TRAFFIC_FLOOR and week.get(d) and v > TRAFFIC_FACTOR * week[d]]

    check("Grafana-Alarme", alerts)
    check("Prometheus", down)
    check("Verkehr", traffic)
    return f


PROMPT = """Du schreibst den Morgenbericht für einen Heimserver. Fakten als JSON:
{facts}

Schreibe höchstens 5 kurze, einfache deutsche Sätze. Probleme zuerst. Wenn es keine Probleme gibt,
schreibe "Alles ruhig." Nutze nur diese Fakten, erfinde nichts, keine Ratschläge. Nur der Text."""


def digest(facts):
    h = {}
    cred = os.environ.get("CREDENTIALS_DIRECTORY")
    if cred and os.path.exists(os.path.join(cred, "bnet-token")):  # no token (dry run): LLM_URL is plain Ollama
        with open(os.path.join(cred, "bnet-token")) as f:
            h["Authorization"] = "Bearer " + f.read().strip()
    try:
        r = http_json(LLM_URL + "/chat/completions", {
            "model": MODEL, "temperature": 0,
            "messages": [{"role": "user", "content": PROMPT.format(facts=json.dumps(facts, ensure_ascii=False))}]},
            headers=h, timeout=600)
        text = r["choices"][0]["message"]["content"].strip()
        return text or None
    except Exception as e:
        print("llm failed:", e, file=sys.stderr)
        return None


def message(facts, text):
    p = problems(facts)
    facts_part = "Fakten:\n" + ("\n".join("- " + x for x in p) if p else "- keine Probleme")
    return (text + "\n\n" + facts_part) if text else facts_part


def selftest():
    now = datetime.datetime(2026, 12, 8, 7, 30, tzinfo=datetime.timezone.utc)
    st = {"Peer": {
        "a": {"HostName": "pong", "Online": False, "LastSeen": "2026-12-06T10:00:00.123456789Z", "Created": "2026-01-01T00:00:00Z"},
        "b": {"HostName": "alt", "Online": False, "LastSeen": "2026-10-01T10:00:00Z", "Created": "2026-01-01T00:00:00Z"},
        "c": {"HostName": "neu", "Online": True, "LastSeen": "0001-01-01T00:00:00Z", "Created": "2026-12-08T01:00:00.5Z"},
        "d": {"HostName": "kurz", "Online": False, "LastSeen": "2026-12-08T05:00:00Z", "Created": "2026-01-01T00:00:00Z"},
        "e": {"HostName": "es-vlc-wg-001", "Tags": ["tag:mullvad-exit-node"], "Online": True, "Created": "2026-12-08T02:00:00Z"}}}
    off, new = tailscale_facts(st, now)
    assert [o.split(" ")[0] for o in off] == ["pong"] and new == ["neu"], (off, new)
    f = {"failed_units": ["restic-backups-peer.service"], "nicht_pruefbar": ["Verkehr"],
         "backups": [{"unit": "restic-backups-peer", "result": "start-limit-hit", "state": "failed", "last": "x"},
                     {"unit": "minecraft-backup", "result": "success", "state": "inactive", "last": "y"}]}
    p = problems(f)
    assert p == ["Dienst ausgefallen: restic-backups-peer.service", "Backup restic-backups-peer: start-limit-hit (zuletzt x)",
                 "nicht prüfbar: Verkehr"], p
    old = {"backups": [{"unit": "restic-backups-lab", "result": "success", "state": "inactive", "last": "16.11. 03:00", "age_h": 30 * 24},
                       {"unit": "postgresqlBackup", "result": "success", "state": "inactive", "last": "08.12. 03:15", "age_h": 4},
                       {"unit": "minecraft-backup", "result": "success", "state": "inactive", "last": "", "age_h": None}]}
    assert problems(old) == ["Backup restic-backups-lab: zu alt (zuletzt 16.11. 03:00)"], problems(old)
    assert message({}, None) == "Fakten:\n- keine Probleme"
    assert message(f, "Hallo.").startswith("Hallo.\n\nFakten:\n- Dienst")


def main():
    selftest()
    facts = collect()
    msg = message(facts, digest(facts))
    if os.environ.get("DRY_RUN") == "1" or not os.environ.get("NTFY_TOKEN"):
        print("--- facts ---\n" + json.dumps(facts, ensure_ascii=False, indent=1) + "\n--- message ---\n" + msg)
        return
    prio = "high" if problems(facts) else "default"
    req = urllib.request.Request("%s/%s" % (os.environ.get("NTFY_URL", "http://127.0.0.1:2586"), os.environ.get("NTFY_TOPIC", "mcbots")),
                                 data=msg.encode(), headers={"Authorization": "Bearer " + os.environ["NTFY_TOKEN"],
                                                            "Title": "Lab-Tagesbericht", "Priority": prio})
    urllib.request.urlopen(req, timeout=20).close()


if __name__ == "__main__":
    main()
