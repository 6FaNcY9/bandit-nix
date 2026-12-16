#!/usr/bin/env python3
"""UserPromptSubmit gate: A block/confirm, B risk checklist (pentest folders), C vague -> Venice rewrite.

Fail-open: every error ends in exit 0 without output.
Privacy: only the raw prompt text is sent to Venice. No scope.md, no CLAUDE.md,
no STATE.md, no memory, no file contents. Nothing is sent from ~/src/sec/live or ~/pentest/heimnetz.
Skip the whole gate with "#roh" at the start of the prompt; "#ok" at the start skips only stage A.
Roles: this hook gives context and asks; the hard stop for real commands is the PreToolUse Bash hooks.
"""
import json
import os
import re
import sys
import importlib.util
import time
import urllib.request

HOME = os.path.expanduser("~")
CONF = os.environ.get("PROMPT_GATE_CONF") or os.path.join(HOME, ".claude/prompt-gate.conf")
LOG = os.environ.get("PROMPT_GATE_LOG") or os.path.join(HOME, ".claude/logs/prompt-gate.log")
KEY_FILE = os.path.join(HOME, ".config/venice/api-key")
# realpath: cwd is resolved too, so a symlinked folder must not slip past the check
NO_EGRESS = [os.path.realpath(os.path.join(HOME, d)) for d in ("src/sec/live", "pentest/heimnetz")]
RISK_DIRS = [os.path.realpath(os.path.join(HOME, d)) for d in ("pentest", "src/sec")]

HARD = [  # destructive: block
    r"\brm\s+-[a-z]*(rf|fr)[a-z]*\s+[/~]", r"\bmkfs\b", r"\bdd\s+if=.*of=/dev/", r":\(\)\s*\{",
    r"git\s+push\b.*\s(--force(?!-with-lease)|-f)\b", r"git\s+reset\s+--hard", r"git\s+clean\s+-[a-z]*f",
    r"chmod\s+-R\s+777\s+/", r">\s*/dev/sd",
]
SOFT = [  # deliberate but heavy: no block, ask for host + consequences
    r"\breboot\b", r"\bshutdown\b", r"\bpoweroff\b", r"nixos-rebuild\s+switch", r"docker\s.*prune",
    r"factory.?reset", r"firmware.?update",
]
SOFT_TEXT = ("[BESTÄTIGEN] Schwere Aktion erkannt ({}). Nenne in einem Satz Ziel-Host und Folgen, "
             "dann ausführen. Bei unklarem Ziel einmal kurz fragen.")
QUESTION = re.compile(r"\?\s*$|^\s*(warum|wieso|weshalb|was|wie|wo|welche\w*|erklär\w*|why|what|how|explain)\b",
                      re.I)
RISK = [
    r"deauth", r"masscan", r"(^|\s)-T[45]\b", r"exploit", r"payload", r"\bmsf", r"hydra",
    r"\bjohn\b", r"hashcat", r"privesc", r"mitm", r"arp.?spoof", r"cred", r"passwort",
    r"ntlm", r"tddp", r"reset", r"wipe",
]
RISK_ALWAYS = [  # Misa (.182) and router .1 read-only: every folder, never bound to cwd
    r"(?<![\d.])\.182\b", r"auth.{0,40}192\.168\.0\.1\b", r"192\.168\.0\.1\b.{0,40}auth",
]
RISK_TEXT = ("[RISIKO-PFAD] Vor der Ausführung prüfen und in der Antwort nennen: (1) Ziel in scope.md? "
             "(2) in .claude/readonly-hosts.txt? (3) irreversibel? dann erst mein OK abwarten. "
             "(4) Misa ausgeschlossen? (5) Tempo: nmap -T3, masscan <=1000 pps, Deauth <=3 pro Client. "
             "Erst danach Befehle liefern.")
NO_TARGET = "Kein Ziel erkannt — frag mich nach genau einer IP, bevor du scannst."
TARGET = re.compile(r"\b\d{1,3}(\.\d{1,3}){3}\b|(?<![\w.])\.\d{1,3}\b|\blocalhost\b"
                    r"|\b[\w-]+\.(lan|local|home|box|internal)\b", re.I)
SYSTEM = ("Du baust Prompts für einen Pentest-Workflow auf NixOS um. Antworte ausschließlich mit JSON: "
          "{\"risk\":\"low|high\",\"rewritten\":\"...\",\"reason\":\"...\"}. rewritten ist ein knapper "
          "deutscher Auftrag in du-Form: Ergebnis zuerst, genau ein nächster Schritt, konkrete absolute "
          "Pfade und Befehle, keine Erfindungen, keine Secrets. Ziele nur aus 192.168.0.0/24 oder "
          "localhost. risk=high bei allem Destruktiven oder bei fehlendem Ziel.")


def log(stage, decision, n):  # never the prompt text
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a") as f:
            f.write(f"{time.strftime('%F %T')} {stage} {decision} len={n}\n")
    except OSError:
        pass


def conf():
    c = {"GATE": "on", "REWRITE": "on", "RISK": "on", "VENICE_BASE": "https://api.venice.ai/api/v1",
         "VENICE_TIMEOUT": "6", "VENICE_MODEL": ""}
    try:
        for line in open(CONF):
            if "=" in line and not line.lstrip().startswith("#"):
                k, v = line.split("=", 1)
                c[k.strip()] = v.strip()
    except OSError:
        pass
    return c


def api_key():
    if os.environ.get("VENICE_API_KEY") is not None:  # set but empty = deliberately off (T5)
        return os.environ["VENICE_API_KEY"].strip()
    try:
        return open(KEY_FILE).read().strip()
    except OSError:
        return ""


def under(cwd, dirs):
    return any((cwd + "/").startswith(d + "/") for d in dirs)


def is_vague(data):
    """Single vague check lives in vage-prompt.py next to this file."""
    spec = importlib.util.spec_from_file_location(
        "vage_prompt", os.path.join(os.path.dirname(os.path.realpath(__file__)), "vage-prompt.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.vage(data)[0]


def venice(p, c, key):
    body = json.dumps({
        "model": c["VENICE_MODEL"], "temperature": 0, "max_tokens": 350,
        "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": p}],
        "venice_parameters": {"strip_thinking_response": True, "include_venice_system_prompt": False},
    }).encode()
    req = urllib.request.Request(c["VENICE_BASE"].rstrip("/") + "/chat/completions", data=body,
                                 headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=float(c["VENICE_TIMEOUT"])) as r:
        text = json.load(r)["choices"][0]["message"]["content"]
    m = re.search(r"\{.*\}", text, re.S)
    return json.loads(m.group(0)) if m else None


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return 0
    p = data.get("prompt") or (data.get("message") or {}).get("content") or ""
    if not isinstance(p, str) or not p.strip() or p.lstrip().lower().startswith("#roh"):
        return 0
    c, n, blocks = conf(), len(p), []
    if c["GATE"] != "on":
        return 0

    cwd = os.path.realpath(data.get("cwd") or os.getcwd())
    if not p.lstrip().lower().startswith("#ok") and not QUESTION.search(p):
        # shortcut: long prompts are pasted text (handoffs, logs), not orders; PreToolUse still guards commands
        hit = len(p) < 300 and next((r for r in HARD if re.search(r, p, re.I)), None)
        if hit:
            print(f"prompt-gate: blockiert (Stufe A, Muster '{hit}'). '#ok' am Anfang gibt frei.", file=sys.stderr)
            log("A", "block", n)
            return 2
        soft = next((m.group(0) for r in SOFT if (m := re.search(r, p, re.I))), None)
        if soft:
            blocks.append(SOFT_TEXT.format(soft))
            log("A", "confirm", n)

    risky = any(re.search(r, p, re.I) for r in RISK_ALWAYS) or (
        under(cwd, RISK_DIRS) and any(re.search(r, p, re.I) for r in RISK))
    if c["RISK"] == "on" and risky:
        blocks.append(RISK_TEXT if TARGET.search(p) else RISK_TEXT + "\n" + NO_TARGET)
        log("B", "context", n)

    key = api_key()
    if c["REWRITE"] == "on" and key and c["VENICE_MODEL"] and not under(cwd, NO_EGRESS):
        err, r = "not-vague", None
        try:
            if is_vague(data):
                err = "no-json"
                r = venice(p, c, key)
        except Exception as e:
            r, err = None, type(e).__name__ + (f"-{e.code}" if hasattr(e, "code") else "")
        if isinstance(r, dict) and isinstance(r.get("rewritten"), str):
            umbau = "[UMBAU] " + r["rewritten"][:400]
            # deviation from spec: risk=high only warns; blocking would break T1 (vague prompts lack a target)
            if r.get("risk") == "high":
                umbau += f"\n[UMBAU-RISIKO] {str(r.get('reason', ''))[:200]}"
            blocks.append(umbau)
            log("C", f"rewrite risk={r.get('risk')}", n)
        elif err != "not-vague":
            log("C", f"fail-open err={err}", n)

    if blocks:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit",
                                                 "additionalContext": "\n".join(blocks)}}, ensure_ascii=False))
    else:
        log("-", "pass", n)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception:
        sys.exit(0)
