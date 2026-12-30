#!/usr/bin/env python3
"""The ports menu of the desktop bar (modules/user/desktop/leiste/PortsMenue.qml): who listens on this laptop, for whom, and what
goes through. Prints one JSON object per line until it is stopped; the bar runs it only while the menu is open.

Everything comes from ss, /proc and systemctl, without root. The kernel counts bytes per TCP connection, so the numbers of a port
are the sum of its connections: the open ones from each look, the ended ones from the events of `ss -E`, which bring the final
count. UDP has no such counter: null, never a guess."""
import ipaddress
import json
import os
import re
import select
import signal
import subprocess
import sys
import time
from pathlib import Path

PROC = Path(os.environ.get("LEISTE_PROC", "/proc"))
TAKTE = int(os.environ.get("LEISTE_PORTS_TAKTE", "0"))  # tests: end after so many lines
PAUSE = float(os.environ.get("LEISTE_PORTS_PAUSE", "0"))  # tests: seconds between two looks
HEIM = Path.home()
EINSATZ = [os.path.realpath(HEIM / x) for x in ("src/sec/live", "pentest")]
ICH = os.getuid()
RANG = ["alle", "lan", "vpn", "tailscale", "vm", "laptop"]  # the widest first
TAILSCALE = [ipaddress.ip_network(n) for n in ("100.64.0.0/10", "fd7a:115c:a1e0::/48")]
CLAUDE = re.compile(r"(^|/)claude(/versions/[\d.]+)?$")
INTERPRETER = re.compile(r"(node|python[\d.]*|ruby|perl|bash|sh)$")
ALT = 60  # s an ended connection stays in the list of who was connected
MAX_PORTS, MAX_MIT, MAX_TEXT = 300, 8, 200


def sauber(text):
    return "".join(c if c.isprintable() else "?" for c in str(text))[:MAX_TEXT]


def lese(pfad):
    try:
        return Path(pfad).read_text("utf-8", "replace")
    except OSError:
        return ""


def lauf(*argv):
    """The output of a command, None when it is missing, fails or hangs."""
    try:
        r = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def als_json(text, sonst):
    try:
        neu = json.loads(text or "")
    except ValueError:
        return sonst
    return neu if isinstance(neu, type(sonst)) else sonst


# ── processes ──

def boot():
    m = re.search(r"^btime (\d+)", lese(PROC / "stat"), re.M)
    return int(m[1]) if m else 0


def privat(ordner):
    return any((ordner + "/").startswith(e + "/") for e in EINSATZ)


def ohne_heim(pfad):
    return "~" + pfad[len(str(HEIM)):] if (pfad + "/").startswith(str(HEIM) + "/") else pfad


def huelle_weg(name):  # .librewolf-wrapped, cut to 15 characters by the kernel
    return re.sub(r"^\.(.+?)-w(r(a(p(p(ed?)?)?)?)?)?_*$", r"\1", name)


class Prozesse:
    """What /proc says about a process, read once per process."""

    def __init__(self):
        self.boot = boot()
        self.da = {}

    def hole(self, pid, comm=""):
        stat = lese(PROC / str(pid) / "stat")
        teile = stat[stat.rfind(")") + 2:].split()
        start = int(teile[19]) if len(teile) > 19 else 0
        if (pid, start) not in self.da:
            self.da[pid, start] = self.neu(pid, start, comm or stat[stat.find("(") + 1:stat.rfind(")")], bool(teile[4:5]) and teile[4] != "0")
        return self.da[pid, start]

    def neu(self, pid, start, comm, tty):
        p = {"pid": pid, "comm": sauber(comm), "programm": sauber(huelle_weg(comm)), "tty": tty, "ordner": "", "befehl": "", "privat": False,
             "claude": comm == "claude", "name": "", "seit": int(self.boot + start / os.sysconf("SC_CLK_TCK")) if start else None}
        try:
            ordner = os.path.realpath(os.readlink(PROC / str(pid) / "cwd").removesuffix(" (deleted)"))
        except OSError:
            return p
        if privat(ordner):  # nothing more of it is read
            return p | {"privat": True, "name": "Einsatz"}
        argv = [x for x in lese(PROC / str(pid) / "cmdline").split("\0") if x]
        p["ordner"] = sauber(ohne_heim(ordner))
        if argv:
            argv = argv[0].split(" ") + argv[1:]  # a program that renames itself writes all into the first: "claude bg-spare"
            p["programm"] = sauber(huelle_weg(os.path.basename(argv[0])) or comm)
            p["befehl"] = sauber(" ".join([p["programm"], *argv[1:]]))
            if CLAUDE.search(argv[0]):  # the process itself is named after its version
                p["claude"], p["programm"] = True, "claude"
            elif INTERPRETER.match(p["programm"]) and not INTERPRETER.match(comm) and comm != "MainThread":
                p["programm"] = sauber(huelle_weg(comm))  # a program that gave itself a name, or the wrapper of Nix
        p["name"] = sauber(self.sitzung(pid, p) if p["claude"] else self.projekt(ordner))
        return p

    def sitzung(self, pid, p):
        s = als_json(lese(HEIM / ".claude/sessions" / f"{pid}.json"), {})
        if not s:
            return "Claude ohne Sitzung"
        if privat(os.path.realpath(str(s.get("cwd") or "/"))):
            p.update(privat=True, ordner="", befehl="")
            return "Einsatz"
        name = str(s.get("name") or "")
        if str(s.get("sessionId") or "").startswith(name):  # nobody gave it a name: the folder says more
            name = ""
        return name or os.path.basename(str(s.get("cwd") or "")) or "Claude ohne Namen"

    def projekt(self, ordner):
        if ordner in ("/", str(HEIM)):
            return ""
        for o in [Path(ordner), *Path(ordner).parents]:
            if o in (HEIM, Path("/")):
                break
            if (o / ".git").exists():
                return o.name
        return os.path.basename(ordner)


# ── addresses ──

def klasse_geraet(name):
    if name == "lo":
        return "laptop"
    if name.startswith("tailscale"):
        return "tailscale"
    if re.match(r"(tun|tap|wg|ppp)", name):
        return "vpn"
    return "vm" if re.match(r"(virbr|docker|br-|veth|vnet|podman|cni)", name) else "lan"


def ohne_v4_huelle(text):
    """The address as object, ::ffff:1.2.3.4 as 1.2.3.4; None for * and what is none."""
    try:
        a = ipaddress.ip_address(text)
    except ValueError:
        return None
    return getattr(a, "ipv4_mapped", None) or a


class Netz:
    """The laptop's own addresses, and the names of others that are known without asking anybody."""

    def __init__(self):
        self.eigene, self.netze, self.namen = {}, [], {}
        for z in lese("/etc/hosts").splitlines():
            teile = z.split("#")[0].split()
            if len(teile) > 1:
                self.namen.setdefault(teile[0], sauber(teile[1]))

    def lies(self):
        eigene, netze = {}, []
        for g in als_json(lauf("ip", "-j", "addr"), []):
            for a in g.get("addr_info", []):
                if a.get("local"):
                    eigene[a["local"]] = g["ifname"]
                    netze.append((ipaddress.ip_network(f"{a['local']}/{a['prefixlen']}", strict=False), g["ifname"]))
        if eigene:
            self.eigene, self.netze = eigene, netze

    def lies_tailscale(self):
        s = als_json(lauf("tailscale", "status", "--json"), {})
        for g in (s.get("Peer") or {}).values():
            for a in g.get("TailscaleIPs") or []:
                self.namen[a] = sauber(g.get("HostName") or "")

    def hier(self, a):
        return a.is_loopback or str(a) in self.eigene

    def geraet(self, a):
        if a.is_loopback:
            return "lo"
        return self.eigene.get(str(a)) or next((g for n, g in self.netze if a.version == n.version and a in n and n.prefixlen < n.max_prefixlen), "")

    def reichweite(self, text, dev):
        """Who can reach a socket bound to this address."""
        a = ohne_v4_huelle(text)
        if dev:
            return klasse_geraet(dev), dev
        if a is None or a.is_unspecified:
            return "alle", ""
        g = self.geraet(a)
        return (klasse_geraet(g) if g else "lan"), g  # without a device: multicast

    def art(self, a, dev):
        """Where the other end of a connection is."""
        if self.hier(a):
            return "laptop"
        if any(a.version == n.version and a in n for n in TAILSCALE):
            return "tailscale"
        g = dev or self.geraet(a)
        return klasse_geraet(g) if g else "fern"

    def kopie(self, adressen, port):
        """What somebody else types to get here."""
        beste = min(adressen, key=lambda x: (RANG.index(x["reichweite"]), ":" in x["adresse"]))
        a = beste["adresse"]
        if a in ("0.0.0.0", "::"):  # all of them, or all of one device
            v4 = [(g, x) for x, g in self.eigene.items() if ":" not in x and beste["geraet"] in ("", g)]
            a = next((x for k in ("lan", "tailscale", "vpn", "vm") for g, x in v4 if klasse_geraet(g) == k), "127.0.0.1")
        return f"[{a}]:{port}" if ":" in a else f"{a}:{port}"


# ── ss ──

def teile_adresse(text):
    """'[fe80::1]%wlan0:53' -> ('fe80::1', 'wlan0', '53')"""
    a, _, port = text.rpartition(":")
    a, _, dev = a.partition("%")
    if "%" not in text and a.startswith("[") and not a.endswith("]"):
        dev = ""
    return a.strip("[]"), dev.strip("[]"), port


def zerlege(zeile):
    """One line of ss as a dict, None when it is none."""
    # the name of a program is free text: out with it first, so that it cannot look like another field
    wer = re.search(r'users:\(\((.*)\)\)(?= |$)', zeile)
    rest = zeile.replace(wer[0], " ") if wer else zeile
    t = rest.split()
    if len(t) < 5:
        return None

    def feld(name, sonst=""):
        m = re.search(rf" {name}:(\S+)", rest)
        return m[1] if m else sonst

    pids = re.findall(r'"(.*?)",pid=(\d+),fd=\d+', wer[1]) if wer else []
    comm, pid = min(pids, key=lambda x: int(x[1])) if pids else ("", 0)
    cgroup = feld("cgroup")
    adresse, dev, port = teile_adresse(t[3])
    dort, dort_dev, dort_port = teile_adresse(t[4])
    if not port.isdigit():
        return None
    return {"zustand": t[0], "adresse": adresse, "dev": dev, "port": int(port), "dort": dort, "dort_dev": dort_dev, "dort_port": dort_port,
            "pid": int(pid), "comm": comm, "uid": int(feld("uid", "0")), "sk": feld("sk"), "einheit": einheit(cgroup),
            "ebene": "" if not cgroup else "user" if "/user@" in cgroup else "system",
            "rein": int(feld("bytes_received", "0")), "raus": int(feld("bytes_sent", "0"))}


def einheit(cgroup):
    for t in reversed(cgroup.split("/")):
        if t.endswith((".service", ".socket")) and not t.startswith("user@"):
            return sauber(re.sub(r"\\x([0-9a-f]{2})", lambda m: chr(int(m[1], 16)), t))
    return "init.scope" if cgroup == "/init.scope" else ""


def zeilen(text):
    return [z for z in map(zerlege, (text or "").splitlines()) if z]


class Ereignisse:
    """`ss -E`: a line for each TCP socket that ends, with its final count."""

    def __init__(self):
        self.versuche, self.kind, self.rest = 2, None, b""
        self.starte()

    def starte(self):
        self.versuche -= 1
        self.rest = b""
        try:
            self.kind = subprocess.Popen(["ss", "-E", "-tineHO", "--cgroup"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            self.kind = None

    def warte(self, sekunden):
        """Waits so long and returns the lines that came meanwhile."""
        aus, ende = [], time.monotonic() + sekunden
        while (rest := ende - time.monotonic()) > 0:
            if not self.kind:
                time.sleep(rest)
                break
            if not select.select([self.kind.stdout], [], [], rest)[0]:
                break
            neu = os.read(self.kind.stdout.fileno(), 1 << 16)
            if not neu:  # it died: once more, then without
                self.beende()
                if self.versuche > 0:
                    self.starte()
                continue
            *ganze, self.rest = (self.rest + neu).split(b"\n")
            aus += ganze
        return zeilen(b"\n".join(aus).decode("utf-8", "replace"))

    def beende(self):
        if self.kind:
            self.kind.kill()
            self.kind.wait()
            self.kind.stdout.close()
            self.kind = None


# ── the table ──

class Tabelle:
    def __init__(self):
        self.prozesse, self.netz = Prozesse(), Netz()
        self.start = time.time()
        self.verb = {}  # cookie -> a connection of a port, open or ended
        self.topf = {}  # port id -> [in, out] of the connections that ended long ago
        self.vorher, self.vorher_um = None, 0.0
        self.horcher = []
        self.dienst_pid = {}
        self.takt = 0

    def id(self, proto, z):
        return f"{proto}:{z['port']}:" + (f"p{z['pid']}" if z["pid"] else z["einheit"] or f"u{z['uid']}")

    def horcher_von(self, v):
        """The listener a connection came in through, None for one this laptop opened."""
        da = [h for h in self.horcher if h["port"] == v["port"]]
        a = str(ohne_v4_huelle(v["adresse"]))
        genau = [h for h in da if str(ohne_v4_huelle(h["adresse"])) == a]
        alle = [h for h in da if h["adresse"] in ("*", "::", "0.0.0.0")]
        da = genau or alle
        return next((h for h in da if v["pid"] and h["pid"] == v["pid"]), da[0] if da else None)

    def wer(self, z):
        """Short name of the program at one end of a connection."""
        if z["pid"]:
            p = self.prozesse.hole(z["pid"], z["comm"])
            return "Einsatz" if p["privat"] else p["programm"]
        return re.sub(r"\.(service|socket)$", "", z["einheit"]) or "anderer Benutzer"

    def merke(self, v, gegen, zu):
        """A connection as seen now, or as it ended."""
        if v["dort_port"] == "*" or not v["sk"]:
            return
        e = self.verb.get(v["sk"])
        if not e:
            h = self.horcher_von(v)
            a = ohne_v4_huelle(v["dort"])
            if not h or a is None:
                return
            art = self.netz.art(a, v["dort_dev"])
            e = self.verb[v["sk"]] = {"id": self.id("tcp", h), "adresse": str(a), "art": art, "wer": "", "zu": None}
            if art == "laptop":
                e["wer"] = self.wer(gegen) if gegen else ""
        if e["art"] != "laptop":
            e["wer"] = self.netz.namen.get(e["adresse"], "")
        e["rein"], e["raus"] = v["rein"], v["raus"]
        e["offen"] = not zu and v["zustand"] == "ESTAB"
        if zu:
            e["zu"] = time.monotonic()

    def lies(self, ereignisse):
        """One look: the object to print."""
        tcp, udp = lauf("ss", "-HOtanpie", "--cgroup"), lauf("ss", "-HOulnpe", "--cgroup")
        jetzt = time.monotonic()
        if tcp is None or udp is None:
            return self.zeile("ss", [])
        if self.takt % 10 == 0:
            self.netz.lies()
        if self.takt % 30 == 1:  # not before the first line: it may take a while
            self.netz.lies_tailscale()
        tcp, udp = zeilen(tcp), zeilen(udp)
        neu = [z for z in tcp if z["zustand"] == "LISTEN"]
        alt = [h for h in self.horcher if h not in neu]  # a connection may have ended together with its listener
        self.horcher = neu + alt
        offen = [z for z in tcp if z["zustand"] not in ("LISTEN", "TIME-WAIT")]
        enden = {(z["adresse"], str(z["port"]), z["dort"], z["dort_port"]): z for z in offen}
        for v in offen:
            self.merke(v, enden.get((v["dort"], v["dort_port"], v["adresse"], str(v["port"]))), False)
        for e in self.verb.values():
            if not e["zu"]:
                e["da"] = False
        for v in offen:
            if v["sk"] in self.verb:
                self.verb[v["sk"]]["da"] = True
        for v in ereignisse:
            self.merke(v, None, True)
        for sk, e in list(self.verb.items()):
            if not e["zu"] and not e["da"]:  # gone, its event is late or was missed: the last count stays
                e["offen"] = False
                e["fort"] = e.get("fort") or jetzt
            if jetzt - (e["zu"] or e.get("fort") or jetzt) > ALT:
                t = self.topf.setdefault(e["id"], [0, 0])
                t[0], t[1] = t[0] + e["rein"], t[1] + e["raus"]
                del self.verb[sk]
        self.horcher = neu
        self.frage_dienste(neu + udp)
        ports = self.ports([("tcp", z) for z in neu] + [("udp", z) for z in udp])
        summen = {p["id"]: (p["summeRein"], p["summeRaus"]) for p in ports if p["proto"] == "tcp"}
        for p in ports:
            if p["proto"] == "tcp" and self.vorher is not None:
                rein, raus = self.vorher.get(p["id"], (0, 0))
                p["rein"] = round(max(0, p["summeRein"] - rein) / (jetzt - self.vorher_um), 1)
                p["raus"] = round(max(0, p["summeRaus"] - raus) / (jetzt - self.vorher_um), 1)
        self.vorher, self.vorher_um = summen, jetzt
        self.takt += 1
        return self.zeile("", ports)

    def frage_dienste(self, sockets):
        """The main process of the services whose processes belong to somebody else: ss does not name those."""
        fragen = {z["einheit"] for z in sockets if not z["pid"] and z["ebene"] == "system" and z["einheit"].endswith(".service")} - set(self.dienst_pid)
        if not fragen:
            return
        self.dienst_pid.update(dict.fromkeys(fragen, 0))
        for block in (lauf("systemctl", "show", "-p", "Id,MainPID", "--", *sorted(fragen)) or "").split("\n\n"):
            m = dict(z.split("=", 1) for z in block.splitlines() if "=" in z)
            if m.get("Id") in fragen and m.get("MainPID", "").isdigit():
                self.dienst_pid[m["Id"]] = int(m["MainPID"])

    def ports(self, sockets):
        aus = {}
        for proto, z in sockets:
            k = self.id(proto, z)
            if k not in aus:
                aus[k] = self.port(k, proto, z)
            reich, geraet = self.netz.reichweite(z["adresse"], z["dev"])
            a = {"adresse": "0.0.0.0" if z["adresse"] == "*" else z["adresse"], "geraet": geraet, "reichweite": reich}
            if a not in aus[k]["adressen"]:
                aus[k]["adressen"].append(a)
        for p in aus.values():
            p["adressen"].sort(key=lambda a: (RANG.index(a["reichweite"]), ":" in a["adresse"], a["adresse"]))
            p["reichweite"] = p["adressen"][0]["reichweite"]
            p["kopie"] = self.netz.kopie(p["adressen"], p["port"])
            if p["proto"] == "tcp":
                self.verkehr(p)
        return sorted(aus.values(), key=lambda p: (p["proto"], p["port"], p["id"]))[:MAX_PORTS]

    def port(self, k, proto, z):
        dienst = re.sub(r"\.(service|socket)$", "", z["einheit"])
        dienst = "systemd" if dienst == "init.scope" else dienst
        pid = z["pid"] or self.dienst_pid.get(z["einheit"], 0)
        p = self.prozesse.hole(pid, z["comm"]) if pid else {"comm": "", "programm": "", "tty": False, "ordner": "", "befehl": "", "privat": False, "claude": False, "name": "", "seit": None}
        if p["privat"]:
            gruppe = "hand" if p["tty"] and not p["claude"] else "sitzung" if p["claude"] else "dienst"
        elif p["claude"]:
            gruppe = "sitzung"
        elif z["pid"] and p["tty"]:
            gruppe = "hand"
        else:
            gruppe = "dienst" if z["uid"] == ICH else "system"
        name = p["name"] if p["privat"] or p["claude"] else dienst or p["name"] or p["programm"]
        return {"id": k, "proto": proto, "port": z["port"], "nummern": [z["port"]], "gruppe": gruppe, "name": name or benutzer(z["uid"]),
                "programm": p["programm"], "comm": p["comm"], "pid": pid or None, "pidArt": "socket" if z["pid"] else "dienst" if pid else None,
                "benutzer": benutzer(z["uid"]), "einheit": "" if p["privat"] else z["einheit"], "ebene": z["ebene"], "ordner": p["ordner"], "befehl": p["befehl"],
                "privat": p["privat"], "seit": p["seit"], "adressen": [], "reichweite": "", "kopie": "",
                "rein": None, "raus": None, "summeRein": None, "summeRaus": None, "verbindungen": None, "mit": [], "mitMehr": 0}

    def verkehr(self, p):
        rein, raus = self.topf.get(p["id"], (0, 0))
        offen, mit = 0, {}
        for e in self.verb.values():
            if e["id"] != p["id"]:
                continue
            rein, raus, offen = rein + e["rein"], raus + e["raus"], offen + e["offen"]
            m = mit.setdefault((e["wer"], e["art"] if e["art"] == "laptop" else e["adresse"]),
                               {"wer": e["wer"], "adresse": e["adresse"], "art": e["art"], "n": 0, "summeRein": 0, "summeRaus": 0})
            m["n"] += e["offen"]
            m["summeRein"] += e["rein"]
            m["summeRaus"] += e["raus"]
        p.update(summeRein=rein, summeRaus=raus, verbindungen=offen)
        if not p["privat"]:  # the other end may be the target
            liste = sorted(mit.values(), key=lambda m: (-(m["n"] > 0), -m["summeRein"] - m["summeRaus"], m["adresse"]))
            p.update(mit=liste[:MAX_MIT], mitMehr=max(0, len(liste) - MAX_MIT))

    def zeile(self, fehler, ports):
        return {"um": round(time.time(), 1), "start": round(self.start, 1), "fehler": fehler, "ohneEreignisse": False, "ports": ports}


def benutzer(uid):
    if uid not in benutzer.namen:
        m = re.search(rf"^([^:]*):[^:]*:{uid}:", lese("/etc/passwd"), re.M)
        benutzer.namen[uid] = m[1] if m else f"Benutzer {uid}"
    return benutzer.namen[uid]


benutzer.namen = {}


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    tabelle, ereignisse, neu, n = Tabelle(), Ereignisse(), [], 0
    try:
        while True:
            d = tabelle.lies(neu)
            d["ohneEreignisse"] = ereignisse.kind is None
            print(json.dumps(d, ensure_ascii=False), flush=True)
            n += 1
            if n == TAKTE:
                break
            neu = ereignisse.warte(PAUSE or (1 if n == 1 else 2))  # the first rate comes soon
    except (BrokenPipeError, KeyboardInterrupt):
        os.dup2(os.open(os.devnull, os.O_WRONLY), 1)  # or Python complains once more at the end
    finally:
        ereignisse.beende()


if __name__ == "__main__":
    main()
