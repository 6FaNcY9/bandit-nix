#!/usr/bin/env python3
"""python3 tools/arbeit-messen.test.py"""
import importlib.machinery
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

TOOL = Path(__file__).resolve().parent / "arbeit-messen"
sys.dont_write_bytecode = True
lader = importlib.machinery.SourceFileLoader("arbeit_messen", str(TOOL))
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("arbeit_messen", lader))
lader.exec_module(m)

T0 = datetime(2026, 12, 20, 10, 0, tzinfo=timezone.utc).timestamp()


def iso(s):
    return datetime.fromtimestamp(T0 + s, timezone.utc).isoformat().replace("+00:00", "Z")


class Datei:
    def __init__(self, wurzel, sid, cwd="/home/x/proj", entry="cli"):
        self.pfad = wurzel / "-p" / f"{sid}.jsonl"
        self.basis, self.zeilen, self.sid = {"cwd": cwd, "entrypoint": entry}, [], sid

    def add(self, s, typ, uuid=None, **k):
        self.zeilen.append(dict(self.basis, type=typ, timestamp=iso(s), uuid=uuid or f"{self.sid}-{len(self.zeilen)}", **k))

    def mensch(self, s, text="hi", quelle="typed", **k):
        self.add(s, "user", origin={"kind": "human"}, promptSource=quelle, message={"content": text}, **k)

    def claude(self, s, stop="end_turn", mid=None, inhalt=(), out=10):
        self.add(s, "assistant", message={"id": mid or f"{self.sid}m{len(self.zeilen)}", "stop_reason": stop,
                                          "content": list(inhalt), "usage": {"output_tokens": out, "input_tokens": 1}})

    def ende(self, s):
        self.add(s, "system", subtype="turn_duration")

    def abgelehnt(self, s, art, text, **pd):
        self.add(s, "user", toolDenialKind=art, permissionDecision=pd or None,
                 message={"content": [{"type": "tool_result", "content": text}]})

    def schreib(self):
        self.pfad.parent.mkdir(parents=True, exist_ok=True)
        self.pfad.write_text("".join(json.dumps(z) + "\n" for z in self.zeilen) + '{"half')


class Test(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.w = Path(self.tmp.name)
        self.p, self.st = self.w / "projekte", self.w / "state"
        (self.st / "sitzungen/alt").mkdir(parents=True)
        self.addCleanup(self.tmp.cleanup)

    def messen(self, bis=30 * 3600):
        for f in self.p.rglob("*.jsonl"):
            os.utime(f, (T0 + 1, T0 + 1))
        return m.messen(self.p, self.st, self.w / "none", T0 - 86400, T0 + bis)

    def test_warten(self):
        d = Datei(self.p, "a")
        d.mensch(0)
        d.claude(10, "tool_use")
        d.claude(20)
        d.ende(21)
        d.mensch(81)                                   # 60 s
        d.claude(90)
        d.ende(91)
        d.add(95, "user", origin={"kind": "peer"}, isMeta=True, message={"content": "x"})
        d.claude(100)
        d.ende(101)
        d.mensch(201)                                  # 100 s, not 110
        d.claude(210, "tool_use")
        d.mensch(220, quelle="queued")                 # Claude works: no wait
        d.claude(230)
        d.ende(231)
        d.add(240, "user", origin={"kind": "task-notification"}, message={"content": "x"})
        d.add(241, "user", isMeta=True, message={"content": "Stop hook feedback: x"})
        d.add(242, "user", isCompactSummary=True, message={"content": "This session"})
        d.claude(250)
        d.ende(251)
        d.mensch(251 + 9 * 3600)                       # pause
        d.claude(40000, "tool_use")
        d.claude(40010, "stop_sequence")
        d.zeilen[-1]["message"]["model"] = "<synthetic>"
        d.mensch(40011)                                # filler answer: no wait
        d.schreib()
        w = self.messen()["gesamt"]["warten_auf_vino"]
        self.assertEqual((w["anzahl"], w["median_s"], w["p90_s"], w["pausen_ueber_8h"]), (2, 80, 96, 1))

    def test_abbruch_und_arbeit_sag(self):
        d = Datei(self.p, "a")
        d.mensch(0)
        d.claude(5, "tool_use")
        d.add(6, "user", message={"content": [{"type": "text", "text": "[Request interrupted by user]"}]})
        d.mensch(50)                                   # after his own stop: no wait
        d.claude(60)
        d.ende(61)
        d.mensch(70, "[HEAD] mach weiter")             # typed by HEAD
        d.claude(80)
        d.ende(81)
        d.mensch(91, "[vino] und noch")                # his own, 10 s
        d.schreib()
        e = self.messen()
        self.assertEqual(e["gesamt"]["warten_auf_vino"]["median_s"], 10)
        self.assertEqual(e["gesamt"]["eigene_prompts"]["getippt"], 3)
        self.assertEqual(e["sitzungen"][0]["nach_abbruch"], 1)

    def test_ablehnungen(self):
        d = Datei(self.p, "a")
        d.mensch(0)
        d.claude(1, "tool_use", inhalt=[{"type": "tool_use", "id": "t1"}, {"type": "tool_use", "id": "t2"}])
        h = {"source": "hook", "reasonType": "hook"}
        d.abgelehnt(2, "permission-rule", "PreToolUse:Bash hook error: Potentially destructive command blocked by safety hook (rm -rf)", **h)
        d.abgelehnt(3, "permission-rule", 'PreToolUse:Bash hook error: [[ "${G}" ] || exit 0; /h/work/scope-hook.py]: BLOCKED', **h)
        d.abgelehnt(4, "permission-rule", "PreToolUse:Bash hook error: vollmacht-sperre: Eine", **h)
        d.abgelehnt(5, "permission-rule", "denied", source="config", reasonType="asyncAgent")
        d.abgelehnt(6, "interrupted", "x")
        d.schreib()
        g = self.messen()["gesamt"]
        self.assertEqual(g["werkzeug_aufrufe"], 2)
        self.assertEqual(g["abgelehnt"]["gruppen"], {"Hook: bash-guard.sh": 1, "Hook: scope-hook.py": 1,
                                                     "Hook: vollmacht-sperre": 1, "Rechte: asyncAgent": 1})

    def test_tokens_helfer_und_kopie(self):
        a, b = Datei(self.p, "a"), Datei(self.p, "b")
        a.mensch(0, uuid="u0")
        a.claude(1, "tool_use", mid="m1")
        a.claude(2, mid="m1")                          # second line of the same answer
        a.ende(3)
        a.add(4, "system", subtype="compact_boundary")
        a.schreib()
        b.zeilen = [dict(z) for z in a.zeilen]         # forked: same lines again
        b.mensch(20)
        b.claude(21, mid="m2")
        b.ende(22)
        b.schreib()
        sub = Datei(self.p, "agent-1")
        sub.claude(2, mid="s1", out=7)
        sub.add(3, "system", subtype="compact_boundary")   # not the session's own
        sub.pfad = self.p / "-p/a/subagents/agent-1.jsonl"
        sub.schreib()
        g = self.messen()["gesamt"]
        self.assertEqual((g["tokens"]["haupt"]["ausgabe"], g["tokens"]["helfer"]["ausgabe"]), (20, 7))
        self.assertEqual((g["turns"], g["kompaktierungen"], g["sitzungen"]), (2, 1, 2))

    def test_ausgelassen(self):
        for sid, cwd, entry in (("a", str(m.HOME / "pentest/x"), "cli"), ("b", str(m.HOME / "src/sec/live"), "cli"),
                                ("c", "/tmp/jb.1/default", "cli"), ("d", "/home/x", "sdk-cli")):
            d = Datei(self.p, sid, cwd, entry)
            d.mensch(0)
            d.schreib()
        e = self.messen()
        self.assertEqual(e["ausgelassen"], {"tabu": 2, "testlauf": 1, "ohne_fenster": 1})
        self.assertEqual(e["sitzungen"], [])

    def test_parallel(self):
        r = m.parallel([[0, 100], [50, 100], [90, 100], [500, 510]], 0, 1000)
        self.assertEqual((r["median"], r["maximum"]), (1, 3))
        self.assertIsNone(m.parallel([], 0, 1))

    def test_eintraege(self):
        def e(name, zustand, ergebnis, art="projekt"):
            (self.st / "sitzungen/alt" / f"{name}.json").write_text(json.dumps(
                {"name": name, "ordner": "/home/x", "zustand": zustand, "zustand_seit": T0, "start": T0 - 9, "ergebnis": ergebnis, "art": art}))
        e("eins", "fertig", "ok")
        e("zwei", "zu", "")
        e("drei", "zu", "ok")
        e("HEAD", "zu", "", "head")
        (self.st / "protokoll").write_text(datetime.fromtimestamp(T0 + 30).strftime("%Y-%m-%d %H:%M:%S") + "\tHEAD\tzu eins\n")
        jetzt = datetime.now().timestamp()
        g = m.messen(self.p, self.st, self.w / "none", min(T0, jetzt) - 1, max(T0, jetzt) + 60)["gesamt"]
        self.assertEqual(g["fertig_bis_geschlossen"]["belegt"], {"anzahl": 1, "median_s": 30, "maximum_s": 30})
        self.assertEqual(g["mit_ergebnis"], {"beendet": 3, "mit_ergebnis": 2, "anteil_prozent": 67})

    def verlauf(self, *zeilen):
        """(seconds, name, sid, from, to, event) → verlauf.tsv"""
        (self.st / "verlauf.tsv").write_text("".join("\t".join([str(int(T0 + z[0])), *z[1:]]) + "\n" for z in zeilen))

    def test_warten_auf_ja(self):
        self.verlauf((0, "a", "s1", "", "arbeitet", "SessionStart"),
                     (10, "a", "s1", "arbeitet", "fragt", "Notification"),
                     (100, "a", "s1", "fragt", "arbeitet", "status"))
        g = self.messen()["gesamt"]["warten_auf_ja"]
        self.assertEqual(g, {"anzahl": 1, "median_s": 90, "p90_s": 90, "ohne_ende": 0})

    def test_warten_auf_ja_ohne_ende(self):
        self.verlauf((0, "a", "s1", "arbeitet", "fragt", "Notification"),
                     (50, "a", "s1", "fragt", "fragt", "Notification"),        # the first answer was not seen
                     (60, "b", "s2", "arbeitet", "fragt", "PreToolUse"),
                     (80, "b-neu", "s2", "fragt", "arbeitet", "PostToolUse"),  # renamed: the sid counts, 20 s
                     (900, "a", "s1", "fragt", "wartet", "Stop"),              # answered some time before
                     (950, "c", "s3", "arbeitet", "fragt", "Notification"),
                     (999, "c", "s3", "fragt", "zu", "SessionEnd"),            # closed without an answer
                     (1000, "d", "s4", "arbeitet", "fragt", "Notification"))   # still open
        g = self.messen()["gesamt"]["warten_auf_ja"]
        self.assertEqual((g["anzahl"], g["median_s"], g["ohne_ende"]), (1, 20, 3))

    def test_fertig_bis_weg_und_tasten(self):
        self.verlauf((0, "a", "s1", "arbeitet", "fertig", "fertig"),
                     (5, "a", "s1", "fertig", "arbeitet", "UserPromptSubmit"),  # went on: the first one does not count
                     (100, "a", "s1", "arbeitet", "fertig", "fertig"),
                     (130, "a", "s1", "fertig", "zu", "SessionEnd"),            # keeps the time of fertig
                     (400, "a", "s1", "zu", "weg", "zu-auto"),
                     (500, "b", "", "wartet", "weg", "zu-vino"),
                     (510, "b", "", "", "", "taste:l"), (511, "b", "", "", "", "taste:l"), (512, "b", "", "", "", "taste:x"))
        with open(self.st / "verlauf.tsv", "a") as f:
            f.write("half a li\nx\ty\tz\t\t\t\n")
        g = self.messen()["gesamt"]
        self.assertEqual(g["fertig_bis_weg"], {"anzahl": 1, "median_s": 300, "maximum_s": 300})
        self.assertEqual(g["geschlossen"], {"alle": 2, "von_selbst": 1})
        self.assertEqual(g["tasten"], {"l": 2, "x": 1})
        self.assertIn("| 9. Taste l | 2 | 2 |", m.bericht(self.messen()))

    def test_verlauf_fenster_und_tabu(self):
        (self.st / "sitzungen/geheim.json").write_text(json.dumps(
            {"name": "geheim", "sid": "s9", "ordner": str(m.HOME / "pentest/x"), "zustand": "zu", "zustand_seit": T0, "start": T0}))
        self.verlauf((-9 * 86400, "a", "s1", "arbeitet", "fragt", "PreToolUse"), (-9 * 86400 + 5, "a", "s1", "fragt", "arbeitet", "PostToolUse"),
                     (0, "geheim", "s8", "arbeitet", "fragt", "PreToolUse"), (5, "geheim", "s8", "fragt", "arbeitet", "PostToolUse"),
                     (0, "umbenannt", "s9", "arbeitet", "fragt", "PreToolUse"), (5, "umbenannt", "s9", "fragt", "arbeitet", "PostToolUse"))
        d = Datei(self.p, "s7", str(m.HOME / "src/sec/live"))   # only the transcript shows the folder
        d.mensch(0)
        d.schreib()
        with open(self.st / "verlauf.tsv", "a") as f:
            f.write(f"{int(T0)}\tlive\ts7\tarbeitet\tfragt\tPreToolUse\n{int(T0) + 5}\tlive\ts7\tfragt\tarbeitet\tPostToolUse\n")
        e = self.messen()
        self.assertEqual(e["gesamt"]["warten_auf_ja"]["anzahl"], 0)
        self.assertNotIn("geheim", json.dumps(e))

    def test_eine_rueckfrage_zwei_zeugen(self):
        self.verlauf((94, "a", "s1", "arbeitet", "fragt", "status"),           # Claude's own status is first
                     (100, "a", "s1", "arbeitet", "fragt", "Notification"),
                     (130, "a", "s1", "fragt", "arbeitet", "status"),          # 36 s, the claim still says fragt
                     (200, "a", "s1", "arbeitet", "fragt", "status"),
                     (206, "a", "s1", "fragt", "fragt", "Notification"),
                     (236, "a", "s1", "fragt", "arbeitet", "status"))          # 36 s again
        g = self.messen()["gesamt"]["warten_auf_ja"]
        self.assertEqual((g["anzahl"], g["median_s"], g["ohne_ende"]), (2, 36, 0))

    def test_esc_ist_keine_antwort(self):
        self.verlauf((0, "a", "s1", "arbeitet", "fragt", "Notification"),
                     (30000, "a", "s1", "fragt", "arbeitet", "UserPromptSubmit"))
        g = self.messen()["gesamt"]["warten_auf_ja"]
        self.assertEqual((g["anzahl"], g["ohne_ende"]), (0, 1))

    def test_ausgelassene_sitzungen_ueberall(self):
        """The claim names only the repository above sec/live; trial runs count nowhere."""
        def eintrag(name, sid, ordner):
            (self.st / "sitzungen/alt" / f"{name}.json").write_text(json.dumps(
                {"name": name, "sid": sid, "ordner": ordner, "zustand": "fertig", "zustand_seit": T0, "start": T0, "ergebnis": "x"}))
        eintrag("geheim", "s7", str(m.HOME / "src/sec"))
        eintrag("probe", "s8", "/tmp/x")
        self.verlauf(*[(t, n, s, "arbeitet", z, q) for n, s in (("geheim", "s7"), ("probe", "s8"), ("lauf", "s6"))
                       for t, z, q in ((0, "fertig", "fertig"), (60, "weg", "zu-auto"))])
        d = Datei(self.p, "s7", str(m.HOME / "src/sec/live"))
        d.pfad = self.p / re.sub("[^A-Za-z0-9]", "-", str(m.HOME / "src/sec/live")) / "s7.jsonl"
        d.mensch(0)
        d.schreib()
        t = Datei(self.p, "s6", "/tmp/y")
        t.mensch(0)
        t.schreib()
        jetzt = datetime.now().timestamp()
        for f in self.p.rglob("*.jsonl"):
            os.utime(f, (T0 + 1, T0 + 1))
        for alt in (T0 - 9, T0 + 50):   # the second window starts after the last write to the transcript
            e = m.messen(self.p, self.st, self.w / "none", alt, max(T0, jetzt) + 60)
            self.assertNotIn("geheim", json.dumps(e))
            self.assertEqual(e["gesamt"]["mit_ergebnis"]["beendet"], 0)
            self.assertEqual(e["gesamt"]["geschlossen"]["alle"], 0 if alt < T0 else 1)  # old trial run without a claim: unknown

    def test_ohne_verlauf(self):
        d = Datei(self.p, "a")
        d.mensch(0)
        d.schreib()
        e = self.messen()
        self.assertIsNone(e["gesamt"]["warten_auf_ja"])
        self.assertIn("| 7. Warten auf dein Ja: Mitte (Anzahl) | – | – |", m.bericht(e))

    def test_hilfe(self):
        a = subprocess.run([sys.executable, TOOL, "--hilfe"], capture_output=True, text=True)
        z = a.stdout.splitlines()
        self.assertEqual(a.returncode, 0)
        self.assertTrue(z[0].startswith("arbeit-messen ") and len(z) <= 15 and any("Beispiel:" in x for x in z))

    def test_bericht_ohne_prompttext(self):
        d = Datei(self.p, "a")
        d.mensch(0, "GEHEIMER TEXT")
        d.claude(1)
        d.ende(2)
        d.mensch(5, "GEHEIMER TEXT")
        d.schreib()
        e = self.messen()
        self.assertNotIn("GEHEIM", json.dumps(e) + m.bericht(e))


if __name__ == "__main__":
    unittest.main()
