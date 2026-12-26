# bandit-nix: Wo ist was

Ein Repo für alle Rechner: NixOS, die Benutzer-Einstellungen (Home Manager) und die eigenen Befehle.
Diese Seite ist die Landkarte. Regeln für Agenten stehen in `AGENTS.md`.

## Rechner

| Rechner | Was ist das | Ort |
| --- | --- | --- |
| `bandit` | Laptop (Framework 13) | `hosts/bandit/` |
| `bandit-lab` | Server zu Hause | `hosts/bandit-lab/` |
| `bandit-linux` | zweiter PC | `hosts/bandit-linux/` |
| `bandit-pi` | Raspberry Pi | `hosts/bandit-pi/` |
| `pong` | Handy (nur Home Manager) | `hosts/pong/` |

## Am Laptop: ich will … ändern

| Was | Ort |
| --- | --- |
| Tasten (Super+…) | `modules/user/desktop/hyprland/bindings.nix` |
| Fenster: Abstände, Ränder, Verhalten | `modules/user/desktop/hyprland/settings.nix` |
| Farben | `themes/`, umschalten mit `farbe` (`hosts/bandit/farben.nix`), Rollen dazu in `lib/repository.nix` und `modules/user/look.nix` |
| Leiste oben und Seitenmenü (Super+I) | `modules/user/desktop/leiste/`, Tasten und Zeilen in `modules/user/desktop/leiste/logik.js` |
| Alte Leisten (Waybar, nur mit `desktop.leiste = "waybar"`) | `modules/user/desktop/waybar.nix` |
| Starter und alle Auswahl-Listen | `modules/user/desktop/rofi-wayland.nix`, `tools/launcher.sh` |
| Meldungen | `modules/user/desktop/mako.nix` |
| Terminal (kitty) | `modules/user/terminal/kitty.nix` |
| tmux | `modules/shared/tmux.conf`, `modules/user/terminal/tools.nix` |
| Shell (zsh) | `modules/user/terminal/zsh.nix`, Kürzel in `modules/user/terminal/aliases.nix` |
| Editor (nvim) | `modules/user/editor/nixvim/` |
| Browser | `modules/user/desktop/firefox/`, `modules/user/desktop/librewolf/` |
| Welche Programme da sind | `modules/user/default.nix`, `modules/user/terminal/tools.nix`, `modules/desktop/` |
| Strom, Akku, Deckel | `modules/desktop/power.nix` |
| Netz und DNS | `modules/system/network.nix` |

## Eigene Befehle

Alle Skripte liegen in `tools/`, jedes mit seinem Test daneben (`X.test.sh`).
Wie sie gebaut werden, steht in `tools/default.nix`. Welcher Befehl was kann, sagt `wie WORT` (Liste: `tools/werkzeuge.txt`).

## Server bandit-lab

| Was | Ort |
| --- | --- |
| Ein Dienst | `hosts/bandit-lab/services/`, ein Ordner je Dienst |
| Übersicht der Dienste | `docs/services.md` |
| Bilder in Grafana | `hosts/bandit-lab/services/monitoring/dashboards/` |
| Alarme | `hosts/bandit-lab/services/monitoring/alerting.nix` |
| Updates einspielen, zurückgehen | `docs/runbooks/bandit-lab-updates.md` |
| Neu installieren | `docs/runbooks/lab-installieren.md` |
| Sicherung und Rückholen | `docs/runbooks/backup-restore.md` |
| Zugang von außen (Cloudflare) | `docs/runbooks/cloudflare-access.md` |

## Der Rest

| Was | Ort |
| --- | --- |
| Was für alle Rechner gilt | `modules/system/`, nur Server: `modules/server/` |
| Namen, Pfade, Farben als feste Werte | `lib/repository.nix`, Schalter: `modules/options.nix` |
| Geheimnisse (verschlüsselt) | `secrets/`, Einbau: `modules/system/sops.nix`, Anleitung: `docs/runbooks/sops-split.md` |
| Eigene Pakete | `pkgs/` |
| Prüfungen | `ci/`, eingetragen in `flake.nix` |
| Anleitungen | `docs/runbooks/` |
| Alte Pläne und Entwürfe | `docs/archiv/` |
| Übungs-VM für Sicherheit | `labs/security/` |

## Prüfen und einbauen

```bash
bash tools/arbeit.test.sh                              # ein Skript testen (Beispiel)
nix build .#checks.x86_64-linux.test-arbeit            # dieselbe Prüfung wie in der CI
tools/gleich origin/main                               # hat ein Umbau etwas verändert?
liefern                                                # einbauen, was fertig ist
```

Der volle `nix flake check` braucht am Laptop zu viel Speicher und wird abgebrochen. Die CI auf GitHub baut die Prüfungen einzeln, außer denen für das Lab: Die baut `liefern` vor dem Push am Laptop.
