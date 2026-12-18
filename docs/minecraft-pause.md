# Minecraft: Pause und wieder an

Stand 2026-12-18. Minecraft auf bandit-lab ist **aus** (seit 2026-12-12).
Aus heißt: Server, Velocity, Sandbox und Bots laufen nicht und starten nicht von selbst.
Die Welt ist **nicht gelöscht**.

## Die 3 Befehle

```bash
mc status    # Ist es an oder aus? Läuft etwas? Gibt es das Backup?
mc an        # Einschalten vorbereiten. Danach: liefern
mc aus       # Ausschalten vorbereiten. Danach: liefern
```

`mc pruefen` prüft das Backup. Es fragt nach deinem Passwort für das Lab.

## Einschalten, Schritt für Schritt

1. `mc status` → zeigt „AUS“.
2. `mc an` → sagt „Vorbereitet. Jetzt tippen: liefern“.
3. `liefern` → du unterschreibst (gpg) und legst den Finger auf (lab-apply).
4. Nach ein paar Minuten: `mc status` → zeigt „AN“ und die laufenden Dienste.

Das Lab braucht danach mehr RAM. Ausschalten geht genauso mit `mc aus`.

## Wo liegt was

- Schalter: `hosts/bandit-lab/default.nix`, Zeile `minecraft = false;`.
- Welt und Daten auf dem Lab: `/srv/minecraft`, `/var/lib/mcbots` u. a.
- Backup: `/srv/archiv/minecraft/minecraft-<datum>.tar.zst` (vom 13.12.2026), mit `.sha256`.
- Backup zurückspielen (nur wenn `/srv/minecraft` fehlt): Kopf von `tools/mc-archive.sh`.
- Code: Repo `bandit-craft`. Offene Branches warten, siehe Memory `projects/bandit-craft`.
