#!/usr/bin/env python3
"""UserPromptSubmit-Hook für Claude Code.

Prüft mit einfachen Heuristiken, ob ein Prompt vage ist. Wenn ja, bekommt Claude
einen Hinweis, den Skill "prompt-verbessern" (Modus B) zu nutzen.
Der Prompt selbst wird nie blockiert oder verändert.

Überspringen: Prompt mit "!" oder "/" beginnen oder "#roh" hineinschreiben.
Einzige Stelle für "vage": prompt-gate.py (Stufe C) nutzt vage() von hier.
"""
import json
import re
import sys

VAGE_WOERTER = {
    "das", "dies", "es", "irgendwie", "irgendwas", "sowas", "so", "halt", "mal",
    "besser", "fix", "fixen", "mach", "machen", "ding", "zeug", "sachen",
    "it", "this", "that", "thing", "stuff", "better", "fix", "make",
}
MIN_WOERTER = 8  # darunter gilt ein Prompt als kurz
# Kurze Antworten im Gespräch ("j", "s" = schau, "ok weiter", "liefern geht")
ANTWORT_WOERTER = {
    "j", "n", "s", "y", "ja", "nein", "jo", "jap", "nö", "ok", "okay", "passt", "danke",
    "weiter", "yes", "no", "go", "schau", "liefern", "geht", "gut", "stimmt", "genau",
    "klar", "fertig", "mach", "bitte",
}


def ist_vage(prompt: str) -> tuple[bool, str]:
    text = prompt.strip()
    if not text or text[0] in "!/" or "#roh" in text.lower():
        return False, ""
    # Reine Bestätigungen/Antworten im laufenden Gespräch nicht anfassen
    if set(re.findall(r"\w+", text.lower())) <= ANTWORT_WOERTER:
        return False, ""
    # Code oder lange Einfügungen sind meist konkret genug
    if "```" in text or len(text) > 400:
        return False, ""
    # Backtick, Bild oder Pfad (/, ~/, C:\) zeigt auf etwas Konkretes
    if "`" in text or "[Image #" in text or re.search(r"(^|\s)(~?/|[A-Za-z]:\\)", text):
        return False, ""

    woerter = re.findall(r"\w+", text.lower())
    vage = sum(1 for w in woerter if w in VAGE_WOERTER)
    gruende = []
    if len(woerter) < MIN_WOERTER:
        gruende.append(f"nur {len(woerter)} Wörter")
    if woerter and vage / len(woerter) > 0.25:
        gruende.append("viele unspezifische Wörter")
    # Kurz UND vage → melden; nur eins davon reicht nicht
    if len(gruende) >= 2 or (len(woerter) < 4 and woerter):
        return True, ", ".join(gruende) or "sehr kurz"
    return False, ""


def im_gespraech(transcript_path) -> bool:
    """True, wenn Claude in dieser Session schon geantwortet hat (dann ist ein kurzer Prompt eine Antwort)."""
    try:
        with open(transcript_path, "rb") as f:
            f.seek(0, 2)
            f.seek(max(0, f.tell() - 262144))  # shortcut: nur das Ende lesen, Transcripts werden groß
            return b'"type":"assistant"' in f.read()
    except (OSError, TypeError):
        return False


def vage(daten: dict) -> tuple[bool, str]:
    if im_gespraech(daten.get("transcript_path")):
        return False, ""
    p = daten.get("prompt", "")
    return ist_vage(p) if isinstance(p, str) else (False, "")


def main() -> None:
    try:
        daten = json.load(sys.stdin)
    except json.JSONDecodeError:
        sys.exit(0)
    vage_, grund = vage(daten)
    if not vage_:
        sys.exit(0)
    hinweis = (
        f"Hinweis vom prompt-verbessern-Hook: Die Nachricht wirkt vage ({grund}). "
        "Nutze den Skill 'prompt-verbessern' im Modus B: Absicht aus dem Kontext "
        "rekonstruieren, in einer Zeile 'So verstehe ich's: …' bestätigen, dann erledigen."
    )
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "UserPromptSubmit",
            "additionalContext": hinweis,
        }
    }))


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception:  # fail-open: never break the prompt
        sys.exit(0)
