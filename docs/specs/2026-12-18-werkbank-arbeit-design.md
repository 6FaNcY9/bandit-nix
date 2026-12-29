# Werkbank: tidy home, one HEAD, one session per folder

Date: 2026-12-18. Author: planner (Fable), owner asleep, full authority given. Assumptions are marked **A1…**.
Plan: `~/tmp/werkbank/plan.md`. Facts: `~/tmp/werkbank/home-inventar.md`, `~/tmp/werkbank/werkzeuge.md`.

## Kurz (für vino)

- Du brauchst 2 Befehle: `arbeit` (Sitzungen) und `aufraeumen` (Home). Dazu `pult` wie bisher.
- Tasten in tmux: `Alt+s` Sitzungen, `Alt+a` Claude, `Alt+0` HEAD, `Alt+z` zurück, `Alt+n` nächste, die auf dich wartet.
- Idee? In den HEAD-Chat tippen. HEAD startet dafür eine benannte Sitzung im richtigen Ordner.
- Zwei Sitzungen im selben Ordner gehen nicht mehr: die zweite bekommt einen eigenen Worktree oder darf nicht schreiben.
- Lose Dateien in `~` wandern von selbst nach `~/Eingang/<Datum>/`. Nichts wird gelöscht. Alles geht zurück.

## 1. Why

- 5 live Claude sessions, all with cwd `/home/vino` (`~/.claude/sessions/*.json`, 2026-12-18). No tool names a session or checks the folder (werkzeuge.md "Lücken").
- `~` has 224 visible entries, 191 unreferenced; 88 loose scripts, 39 documents, 30 data files (home-inventar.md "Zahlen").
- The owner loses track of which session does what. He wants one HEAD that delegates, named sessions in tmux, few German commands, one overview.

## 2. Decisions at a glance

| # | Decision | Why |
|---|---|---|
| D1 | New tool `arbeit` (bash, bandit-nix `tools/arbeit`) is the way to start a work session. A Claude started without it is taken in: it gets a claim at its next hook and can be jumped to, read and closed from the picker (2026-12-25). The name `werkbank` is taken (Mod+W kitty layout, scripts.nix:343). | one entry point |
| D2 | One Claude session = one tmux session named `<projekt>` or `<projekt>/<wt>`; HEAD is tmux session `HEAD`. One kitty window shows them all. | matches "one task, one worktree, one branch, one tmux session" (R2) |
| D3 | Lock = live interactive session with the same checkout root. Source: `~/.claude/sessions/*.json` (pid, cwd, kind; already used by session-zahl.sh:10-17) plus `arbeit`'s own claim files. They stay the source for the lock and the times (`procStart`, `statusUpdatedAt`); the official list is the cross-check, see A1 (2026-12-25). | no new daemon |
| D4 | Enforcement by hook: SessionStart cannot block (R5), so it flags the session and a PreToolUse hook denies Write/Edit while the other session lives. | only PreToolUse can block |
| D5 | State (arbeitet / fragt / wartet / fertig / zu) comes from official hooks (UserPromptSubmit, Notification, Stop, SessionEnd), not from the internal `.status` field. Precedence since 2026-12-25: the hooks win for the meaning (`fertig`, the question, `dialog`), Claude's own status wins for busy, idle and waiting (`richtig`). "still N min" = busy and nothing written to the conversation for 10 minutes; it is shown and decides nothing, because a long command looks the same. | documented interface (R5) |
| D6 | Registry = small JSON files in `~/.local/state/arbeit/sitzungen/`. Local, works for no-egress projects. `memory-aktiv.sh` keeps writing `aktiv/…` to bm unchanged. | no network needed to list sessions |
| D7 | Follow-ups: `arbeit sag <name> "text"` writes the existing bm chat and, only when the target is in state `wartet`, wakes it with one line through `tmux send-keys`. | chat hook shows messages only on the next prompt (memory-chat.sh) |
| D8 | One tool `aufraeumen` does the first cleanup and the daily sweep. Dry run is the default. Manifest TSV + undo for every run. | one mechanism to trust |
| D9 | Delegated sessions run in `--permission-mode auto`, never with `--dangerously-skip-permissions`. `ccraw` stays untouched for now (owner habit), see 9.3. | unattended + bypass is the worst mix |
| D10 | No new dependency: no sesh, tmuxinator, zoxide wiring, tmux-resurrect. fzf, flock, jq, tmux are installed. | ~250 lines of bash do the job |

## 3. Home layout

### 3.1 Target top level

| Folder | What goes in | Who writes |
|---|---|---|
| `~/src/<repo>` | every project and repo; worktrees only in `~/src/<repo>/.worktrees/<name>` (existing rule) | owner, agents |
| `~/Ablage/<projekt>/` | reports, handoffs, audits, exports, long outputs of a project: `<JJJJ-MM-TT>-<thema>.md` | agents |
| `~/Ablage/alt-2026-12/<klasse>/` | everything the first cleanup moves | `aufraeumen` only |
| `~/Eingang/<JJJJ-MM-TT>/` | loose files the daily sweep found in `~` | `aufraeumen` only |
| `~/liefern-skripte/` | deploy scripts for `liefern add` (exists, 2 queue entries point into it) | agents |
| `~/tmp/<thema>/` | scratch, intermediate results (exists, referenced by hooks) | agents |
| `~/Archive` | old material, 145 GB. Not touched. | owner |
| `Desktop Documents Downloads Pictures Videos Media` | XDG. Not touched. | owner |

Stays where it is, because referenced or outside this plan: `claude-standard` (outside `~/src`, referenced by settings.json; exception to the "every repo in ~/src" rule stays), `basic-memory`, `bin`, `tools`, `logs`, `cluster`, `pentest`, `loot`, `re`, `nuclei-templates`, `vms`, `AGENTS.md`, `NOTFALL-OHNE-CLAUDE.md` (must stay visible), symlinks `p`, `nixcfg`, `bandit-linux-system`.

Noted only, never moved (≥ 1 GiB or media/VM): `Archive` 148 GB, `Projects` 100 GB, `win-vm` 66 GB, `Switch` 23 GB, `Downloads` 22 GB, `win10-analysis` 21 GB, `Documents` 10 GB, `payload-library` 4.4 GB, `mini-win` 3.8 GB, `pi-small-2026-12-16.img` 3.7 GB, `pentest` 1.6 GB.

For the owner later (not in this plan): `Dokumente` duplicates `Documents`; `beszel-pcs` is an unreferenced git repo in `~` (candidate for `~/src`); `win10-analysis`, `mini-win`, `payload-*`, `llm-test` are large and unreferenced.

### 3.2 Rules for agents (go into `claude-standard/core/AGENTS.md`)

1. Never create a file or folder directly in `~`.
2. Deploy script: `~/liefern-skripte/<ziel>-<thema>.sh`, then `liefern add`. `liefern` stores the realpath (tools/liefern:56), so the queue keeps working.
3. Report, handoff, audit, long result: `~/Ablage/<projekt>/<JJJJ-MM-TT>-<thema>.md`. No-egress projects (`~/src/sec/live`, pentest): inside the project folder, `notizen/`.
4. Scratch: `~/tmp/<thema>/`.
5. Docs that belong to the code: the repo's `docs/`.
6. New project: `arbeit neu <name>` (creates `~/src/<name>` with `git init`), then work there.
7. Project work never runs in `~`. A session in `~` delegates with `arbeit <projekt> "auftrag"`.

Enforced, not only written: `write-path-guard.sh` gets one more rule: Write/Edit of a new non-dot file whose parent is exactly `$HOME` → deny, with the four target folders in the reason. Existing files in `~` stay editable (AGENTS.md etc.). Bash redirects are not caught; the daily sweep catches those.

## 4. Cleanup tool `aufraeumen`

```
aufraeumen                  dry run: shows what would move, writes plan-<id>.tsv, moves nothing
aufraeumen --apply          moves, writes <id>.tsv and zurueck-<id>.sh
aufraeumen zurueck <id>     undoes one run (reverse order, never overwrites)
aufraeumen --zahl           one line for pult: "Eingang: 12 · lose in ~: 3"
Options: --tage N (default 3) · --ziel DIR (default ~/Eingang/<today>) · --ordner (also move folders)
         --inventar FILE (only entries marked "free" there are candidates)
```

### 4.1 An entry STAYS if any of these is true (first match is the reason in the plan)

1. dotfile, symlink, or not owned by the user;
2. listed in `~/.config/aufraeumen/bleibt.txt` (seed: every folder of 3.1, every inventory entry whose Referenz is not `free`);
3. name shorter than 4 characters (false-hit names: `p`, `re`, `tmp`, `bin`, `src`);
4. name matches `secret|schluessel|key|keyring|token|passw|-pw-|credential|loot|backup|sicher` (case-insensitive) → reason `geheim?`, goes on the "für vino" list. The tool never opens these files;
5. folder with a `.git` in it (depth ≤ 2);
6. size ≥ 1 GiB;
7. younger than N days (file mtime; for folders the newest mtime inside);
8. referenced: realpath is line 1 of any `*.eintrag` in `liefern/{warten,geparkt,zurueckgestellt}`; or the name is found as a whole word in the reference set (`~/.claude/{hooks,agents,skills,settings.json}` without `.trash` and `synced`, `~/claude-standard`, bandit-nix `origin/main` via `git grep`, `~/.config/systemd/user`, `crontab -l`, `~/.local/bin`, `.zshrc`, `.zshenv`, `~/.config/hypr`); or another top-level loose script or any `~/liefern-skripte/*.sh` names it;
9. in use: any `/proc/<pid>/cwd` or `/proc/<pid>/fd/*` of the user points to it or into it (same data `lsof` reads; `lsof` is not installed, `wt` does the same at tools/wt:179);
10. target is on another filesystem, or the target name exists (then suffix `-2`; if still taken, stays);
11. with `--inventar`: not marked `free` there, or not in the file at all.

Folders move only with `--ordner`. The daily timer never passes it.

### 4.2 Where a moved entry goes

`<ziel>/<klasse>/<name>`; class by extension: `skripte` (.sh .py .bak of those), `patches` (.patch .diff), `berichte` (.md .pdf .html), `daten` (.txt .log .tsv .json, no extension), `pakete` (.zip .tar.* .img .iso), `ordner` (folders). Move = `mv -n` on the same filesystem (a rename; no copy, no data path).

### 4.3 Manifest and undo

- `~/.local/state/aufraeumen/plan-<id>.tsv` (dry run) and `<id>.tsv` (apply): `zeit  status  alt  neu  klasse  bytes  grund`, status `UMZUG` or `BLEIBT`. `<id>` = `JJJJMMTT-HHMMSS`.
- `zurueck-<id>.sh`: plain `mv -n -- neu alt` lines in reverse order, so undo works without the tool. `aufraeumen zurueck <id>` runs the same logic and reports what could not go back.
- `~/.local/state/aufraeumen/log`: one line per run.

### 4.4 First cleanup (one time)

1. Dry run: `aufraeumen --inventar ~/tmp/werkbank/home-inventar.md --tage 7 --ordner --ziel ~/Ablage/alt-2026-12`. Result: `~/tmp/werkbank/umzug-plan.tsv` + a 10-line German summary (counts per class, the "geheim?" list, the big ones).
2. Architect reviews the TSV. Owner says yes.
3. Same command with `--apply`. Then `ls ~ | wc -l` before/after, `liefern -n` still lists the same entries, spot-check 3 undo lines with a dry `zurueck`.

Expected: about 150 small entries move; everything from 2026-12-11 on stays and is picked up by the daily sweep later.

### 4.5 Daily sweep

- systemd user timer `aufraeumen.timer` (home-manager, bandit-nix), `OnCalendar=daily`, `Persistent=true`, runs `aufraeumen --apply --tage 3`.
- Files only. Circuit breaker: more than 40 candidates in one run → move nothing, log `ZU VIELE`, pult shows it.
- `pult` shows one line from `aufraeumen --zahl`. Over 20 files in `~/Eingang`: HEAD offers once to sort them into `~/Ablage/<projekt>/`.

## 5. Launcher `arbeit`

```
arbeit                          picker (same as Alt+s; arbeit wahl --claude: Alt+a)
arbeit <projekt>                jump to the project's session; none there: start one
arbeit <projekt> "auftrag"      start a session with this task; folder busy: new worktree
arbeit liste                    all sessions: Name · Zustand · seit · Auftrag  (+ "wild": sessions not started by arbeit)
arbeit head                     open/jump to HEAD
arbeit sag <name> "text"        follow-up to a session
arbeit fertig "satz"            (called by a delegated session) mark done, tell HEAD
arbeit neu <name>               new project ~/src/<name> (git init), then start there
arbeit zu <name>                close a session (asks; the owner may also close one that works)
arbeit einreihen [sid] [name]   take in another Claude, or bring a closed conversation back (claude --resume)
arbeit unter HEAD NAME|alle     HEAD gets the news of this session
arbeit aus HEAD NAME|alle       HEAD gets them no more; it stands beside HEAD
```

### 5.1 Resolve the project

Candidates: `~/src/*/` , `~/src/sec/{re,ctf,live}/*/`, `~/claude-standard`. Exact name wins, then unique prefix, then unique substring. Several hits: fzf when a terminal is there, else exit 2 with the list. No hit: exit 2, hint `arbeit neu`.

### 5.2 Lock

- Key of a folder = `git rev-parse --show-toplevel` (a worktree has its own), else realpath.
- Busy = a `~/.claude/sessions/*.json` with a live pid (`kill -0` and `procStart` equal to field 22 of `/proc/<pid>/stat`), `kind == "interactive"`, same key; or a claim file younger than 60 s whose tmux session exists (covers the seconds before Claude writes its file).
- Check and start run under `flock ~/.local/state/arbeit/lock`.

| Situation | What `arbeit` does |
|---|---|
| free | start in the main checkout, tmux session `<projekt>` |
| busy, no auftrag | jump to the running session |
| busy, auftrag, git repo | `wt new <slug>` (slug: the topic of the auftrag as `thema` finds it, without "Ziel (vino, date):", filler words and the project name; whole words, a-z0-9-, ≤ 24 chars, `-2` on clash), start there, tmux session `<projekt>/<slug>` |
| busy, auftrag, no git | refuse, jump to the running session, print one line why |

### 5.3 Start

- tmux session (exact targets `-t "=name"`, tmux matches prefixes otherwise; `.` and `:` become `_` as in cockpit, scripts.nix:112). Window 1: Claude on top, 8-line shell below (what `ccraw` does today, zsh.nix:215-217; `zeig` uses that pane, tools/zeig:29-37).
- The auftrag is written to `sitzungen/<name>.auftrag`; the pane runs `arbeit _lauf <name>`, which reads the file and execs Claude with it as one argument. No task text ever passes through a shell command string.
- Command: the env scrub of `ccraw` (zsh.nix:218) + `claude --name <name> --permission-mode auto [--model opus] "<auftrag>"`. Extra flags from `ARBEIT_CLAUDE_ARGS`.
- Environment for the session: `ARBEIT_NAME`, `ARBEIT_VON` (who delegated).
- Claim file `sitzungen/<name>.json`: `name, projekt, ordner, branch, auftrag (200 chars), von, start, zustand, zustand_seit, ergebnis, sid`. File name: `/` → `__`.
- Client: a kitty window of class `cockpit` exists → `tmux switch-client`; else open one attached to the session.
- The auftrag text gets a fixed tail: "Wenn du fertig bist: `arbeit fertig "<ein Satz Ergebnis>"`."

### 5.4 Hook `ordner-sperre.sh` (claude-standard)

- SessionStart: finds another live interactive session with the same key (own session excluded by `sessionId`). Found → writes flag `~/.local/state/arbeit/doppelt/<sid>` (content: other pid and name) and prints context: "STOPP. In diesem Ordner arbeitet schon »X«. Ändere hier keine Dateien. Starte `arbeit <projekt> "<auftrag>"` und nenne dem Owner den Namen."
- cwd is `$HOME`: the same flag for every session except `ARBEIT_NAME=HEAD`. Text: "In ~ arbeitet nur HEAD. Projektarbeit: `arbeit <projekt> "auftrag"`."
- PreToolUse (Write, Edit, MultiEdit, NotebookEdit): flag exists and the other pid still lives (for `~`: always) → `permissionDecision: deny` with the same sentence. Other session gone → flag removed, allow.
- Not flagged, never blocked: non-interactive sessions (`claude -p`, timers, bg jobs), subagents (same session id), HEAD.
- Fails open: any error in the hook → allow. Switch: `~/.config/arbeit/sperre` = `block` (default) | `warn` | `aus`.
- Limit: Bash writes are not blocked. The lock stops the common case, not a determined session.

### 5.5 "Claude started in ~ with a project task"

It cannot move a running session to another folder in a clean way (the registered cwd stays `~`). So it hands over: the hook text above makes it call `arbeit <projekt> "<auftrag>"` and tell the owner the session name. That is the same one step HEAD uses.

## 6. HEAD and delegation

- `arbeit head`: tmux session `HEAD`, cwd `~`, `claude --agent head --name HEAD`. Agent file `claude-standard/agents/head.md` (Opus, medium, per the existing "main session" rule): you talk, decide, delegate; at most 3 small lookups yourself; never edit project files.
- Skill `delegier` (`claude-standard/skills/delegier/SKILL.md`): (1) pick the project (`pult`, `ls ~/src`), (2) write the auftrag: goal, paths, check, limits, "report with `arbeit fertig`", (3) `arbeit <projekt> "<auftrag>"`, (4) tell the owner one line: name + `Alt+s`.
- An idea typed into HEAD ("Idee: …" or plain) → HEAD runs `delegier` at once when the project is clear; unclear → parks it with `idee` as today.
- List: `arbeit liste`. States:

| Zustand | Set by | Meaning |
|---|---|---|
| `arbeitet` | UserPromptSubmit hook | Claude is busy |
| `fragt` | Notification hook (`permission_prompt`, `elicitation_dialog`, `agent_needs_input`) | needs a click or answer |
| `wartet` | Stop hook | turn ended, your move |
| `fertig` | `arbeit fertig "satz"` | task done, sentence stored in `ergebnis` |
| `zu` | SessionEnd hook, or pid gone | Claude closed, shell remains |

  One hook script `arbeit-zustand.sh` for these events and SessionStart; exits at once outside tmux and `arbeit`. It also stores `session_id` as `sid` in the claim file.
- Follow-up: `arbeit sag <name> "text"` → `bm write chat/<device>-<sid8>/<ts>-<von>.md` (skipped for no-egress folders, lib-egress.sh) and, only in state `wartet`, types `[<von>] <text>` + Enter into the Claude pane. State `arbeitet`/`fragt`: nothing is typed; the chat hook delivers it with the next prompt, and `arbeit liste` shows `✉`.
- `arbeit fertig`: sets state, writes `chat/<ARBEIT_VON>/…` with the sentence. HEAD sees it before its next prompt (memory-chat.sh).
- Stale claim (no tmux session): moved to `sitzungen/alt/<name>.json`, never deleted; an older one of that name becomes `<name>.<time>.json`. The conversation comes back with `arbeit einreihen` (`e` in `Alt+a`).
- Another tmux server (since 2026-12-27): a claim whose `server` is not the one asked here stays in every list while its Claude lives there, marked `anderes tmux` (no tmux session in the row). Enter, the preview and `sag` ask that server. `arbeit einreihen SID` (`e` in `Alt+a`) treats it like a Claude outside tmux: the owner is asked, that Claude ends, the conversation goes on here with its name, task and `von`; the old claim goes to `alt/`.
- Authority for HEAD (Vollmacht, 2026-12-25, the owner's yes the same day): `arbeit vollmacht NAME|alle TIME` (at most 12h, asks once, needs a terminal, refuses under any Claude), `arbeit vollmacht` shows it, `weg [NAME]` ends it. File `~/.local/state/arbeit/vollmacht`, bound to pane and claim start, not to the name. While it holds, HEAD may use `antwort`, `plan`, `stopp`, `zu --ja`, and `sag` also after `fertig`. Never for no-egress folders or sessions that touched one, also not with `alle`. All uses and refusals: `arbeit protokoll`. The hook `vollmacht-sperre.sh` (claude-standard) refuses granting and touching the file to every Claude. Rules and checks, no lock: all sessions run as one user.
- The interface (picker, bar) adds no authority and no guard. A key pressed there is the owner's: the popup runs under the tmux server, which runs under no Claude, and only the process tree says who acts. A Claude can still drive tmux; that limit is the same as before.
- What is open: Claude writes AskUserQuestion and ExitPlanMode into the conversation file only after the answer. So `arbeit-zustand.sh` notes them in the claim (`dialog`, PreToolUse to PostToolUse). `antwort` and `plan` need that note, Claude's own status `waiting`, and the same question with the same options on the screen before each key. A permission prompt has no note and is never answered. `stopp` works only while the status is `busy`.
- The state in the list is the claim's, corrected by Claude's own status in `~/.claude/sessions/<pid>.json` (busy, idle, waiting): no hook runs after "Yes" to a permission prompt nor after Esc.
- The script must run with the bash of the package (`runtimeShell`), which has no `compgen`; `test-arbeit` uses that one.
- `arbeit lies <name> [lines]` (2026-12-25): last answers from the conversation file, for HEAD and the owner's own shell. The process tree says who asks, not the environment. It is a rule, not a barrier: all sessions run as one user. No-egress folders, and sessions that touched one, are refused. `lies`, `sag`, `zu` go to `~/.local/state/arbeit/protokoll`, also the owner's own closes and every close by the timer. Every state change goes to `~/.local/state/arbeit/verlauf.tsv` (time, name, sid, from, to, source; names and states only, written by `arbeit-zustand.sh` and `arbeit`); `arbeit-messen` turns it into the report.
- `arbeit wache [alle]`: waits until a session that HEAD started asks, waits, is done or closed, prints it and ends. HEAD runs it as a background command (the Monitor tool ends after 30 minutes), its end wakes HEAD. `~/.local/state/arbeit/wache` keeps what was told, so nothing between two runs is lost. Since 2026-12-27 it does not wake for a session that was closed while it waited, only summed up its conversation, or ended its turn with a message to HEAD; `wartet` is held for a minute so that several come as one, `fragt` and `fertig` come at once. HEAD itself starts with `--autocompact 200k` (its conversation is summed up at about 167k tokens) and from 120k after an hour of quiet; the hook `head-uebergabe.sh` in claude-standard keeps the note `notizen/head-uebergabe`.
- `arbeit unter HEAD NAME|alle` sets `von` to HEAD: `wache` tells HEAD about the session, and it stands directly below HEAD also when another session started it. It gives no authority (`arbeit vollmacht` stays the owner's word). `arbeit aus HEAD NAME|alle` (2026-12-29) sets `von` to vino: HEAD hears nothing more of it, what it started goes along, nothing closes and an authority that runs stays.
- "Trust this folder?": no hook runs before the answer, so the list looks at the screen of a session without a `sid` and shows `fragt`. Nothing is ever typed there; the owner answers.

### Names (2026-12-25)

- The claim belongs to the tmux pane. `ARBEIT_NAME` stays in the process after a rename, so it only counts without tmux.
- `arbeit-zustand.sh` calls `arbeit _haken` on SessionStart, UserPromptSubmit and Stop. It keeps tmux name, claim, the children's `von` and Claude's own title (`sessionTitle`) the same.
- Form `<projekt>` or `<projekt>/<topic>`; a worktree's name is its topic. A new topic comes from the first real prompt after a start without `arbeit` and after `/clear` ("ja, weiter", commands and system text do not count). A lasting change of project or worktree changes the name at the next prompt or turn end.
- A Claude in somebody else's tmux session (a window in HEAD) moves into its own. `sicht`, `claude -p`, background jobs and subagents are left alone. HEAD keeps its name.
- A name by hand stays (`/rename`, `tmux rename-session`, a tmux session named before Claude started; claim field `hand`). A taken name gets `-2`, `-3`.
- Claude Code takes no title at SessionStart after `/clear`; it follows with the next prompt.

## 7. tmux interface

- Two menus in `display-popup` (2026-12-27), 90 % x 80 %, the whole window under 70 columns. HEAD first, indented below it only what it started or was given, also through another session that may have closed since; every other session stands beside HEAD (2026-12-29). The sessions of a project stand together where the first of them would, in the order `fragt`, `wartet`, `arbeitet`, `fertig`, `zu`: its own session on top, the others indented below it with only their topic. The list is read again every 2 s.
  - `Alt+s`, `arbeit wahl`: every tmux session, also those without Claude (`▪ Terminal`, always last). State, time, context in percent (`–` without a number), windows, program, folder, and on the right when it closes by itself or why it stays. Enter go there, `n` new with Claude, `t` new terminal, `r` rename, `u` out of HEAD or below it, `x` close (one question). `l s a e` say that they are in `Alt+a` now, the same key again goes there.
  - `Alt+a`, `arbeit wahl --claude`: every Claude, also one that `arbeit` did not start. Question, step, result, context as a bar (yellow from 60 %, red from 80 %), model, changed files. `l` read, `s` write, `a` stop, `d` changes, `e` take in, `h` help. Opens and closes nothing.
  - Both: `m` or the right button shows the keys of the row in words, `/` searches. The first line names all menus; Alt and the letter goes there. Git, Einsatz and Rechner belong to `~/.local/bin/tafel` and are only shown when it is installed.
  - Claims that cannot be read: `Alt+s` still lists every tmux session and says `Claude-Daten fehlen`.
- Stream (`$XDG_RUNTIME_DIR/bar-stream-manual` or `bar-stream-auto`): of a session in `~/pentest`, `~/src/sec` or below, also behind a symlink, the menus show `•••` instead of name, folder, program, task, question, step and screen. It counts where the session started and where any of its parts is now. `l` and `d` open nothing there. `arbeit zeilen --json` is not changed by it.
- Keys without prefix (added to `modules/shared/tmux.conf`; all existing Alt keys stay):

| Key | Does |
|---|---|
| `Alt+s` | Sitzungen (alle tmux-Sitzungen) |
| `Alt+a` | Claude (was jedes Claude tut und fragt) |
| `Alt+0` | HEAD |
| `Alt+z` | zurück (last session) |
| `Alt+n` | nächste Sitzung, die `fragt` oder `wartet` |
| `Alt+x` | diese Sitzung schließen (fragt vorher) |

- Closing by itself (the owner, 2026-12-25): `arbeit _auto_zu`, run by a user timer, closes sessions that are `fertig` or `zu` for 15 minutes. Never `wartet`, `fragt`, `arbeitet`, HEAD, or a session without a claim (a terminal). It stays open while a screen is attached, its Claude works or has a command in the background, a question or a message is open, a program other than its shells and its Claude runs in one of its parts, or `arbeit _halten NAME` was said. Minutes or `aus`: `~/.config/arbeit/auto-zu`. `arbeit _auto_zu --probe` names the reason for each. The claim goes to `alt/` (an older one of that name keeps its files), the conversation comes back with `e` in `Alt+a`.
- Status line (tools.nix:43-44, two-line status stays): left `#S` + branch of the pane's folder; right `arbeit zeile` → `2 arbeiten · 1 wartet · 1 fragt` (red when someone asks), then `Alt+s Sitzungen · Alt+0 HEAD · %H:%M`. Refresh 5 s.
- `zeig` / `sicht`: no code change. Every `arbeit` session has its own shell pane, and `zeig` already uses the pane below its own Claude (tools/zeig:29-37). The shared session `sicht` remains only as the fallback for a Claude outside tmux.
- Hyprland: `Mod+C` → `arbeit head`, `Mod+Ctrl+C` → `arbeit` (picker). The `cockpit` script stays installed for one week as fallback, then the owner decides. `Mod+W` werkbank (code view) stays.
- Tiling: yes, it can shrink to "one full-screen terminal + browser on the next workspace". Nothing in Hyprland has to be removed for that; this plan changes two bindings only.

## 8. Research

Bounded: 4 searches, 6 page fetches. Search results were weak; four sources were fetched directly.

| # | Source | What it says |
|---|---|---|
| R1 | https://github.com/joshmedeski/sesh | session manager: connect creates the session, fzf popup picker, "last session" toggle, frecency list, and an agent skill so coding agents start work through it instead of raw tmux |
| R2 | http://amirahmadzadeh.com/blog/worktrees-tmux-and-parallel-tasks | "One task. One worktree. One branch. One instance. One clean diff." Per task a worktree, a branch and a tmux session; several agents in one folder collide |
| R3 | https://github.com/x-motemen/ghq | all clones under one root as `host/user/repo`; `list` for pickers; `migrate` moves an existing repo into the layout |
| R4 | https://fortelabs.com/blog/para/ | organise by actionability: Projects, Areas, Resources, Archives; the system must be simpler than the work |
| R5 | https://code.claude.com/docs/en/hooks | SessionStart: "No blocking or decision control", context only (also `sessionTitle`); PreToolUse can deny; Notification has `permission_prompt`, `idle_prompt`, `agent_needs_input` |
| R6 | `claude --help` (2.1.345, local) | `--dangerously-skip-permissions`: "Recommended only for sandboxes with no internet access"; `--permission-mode auto` exists; `--name` sets the session name |

Not found in budget: a citable source for pentest engagement folder templates. The statement in 9.4 about it is from general practice and **unverified**.

## 9. Review of the current setup

### 9.1 Good, keep

- `liefern` (queue, owner runs it), `wt` (one place for worktrees, sweep with archive refs), `zeig` (visible commands, redaction), `pult` (one page), bm notes and chat, `write-path-guard` (prevention before the write), tests next to every tool, everything in Nix.
- `~/src/scope.md` and the no-egress rules: clear separation of security work.

### 9.2 Redundant

- Three ways to open a work window: `cockpit` (Mod+C), `werkbank` (Mod+W), plain kitty + `ccraw`. After this plan: `arbeit` starts sessions, `werkbank` only shows code, `cockpit` retires.
- `session-zahl.sh` (warns over 3 sessions) overlaps with the picker and the status line. Keep it; change nothing now.
- `idee` vs HEAD: both stay. `idee` = park for later, HEAD = do it now.
- The old spec `docs/archiv/2026-12-11-werkbank-design.md` rejected a tmux-only layout; the owner now asks for tmux. This spec replaces that point only.

### 9.3 Risky

- `ccraw` = `claude --dangerously-skip-permissions` on the host as the daily default (zsh.nix:218). It skips every prompt including the `ask` rules; only hooks and deny rules remain. A prompt injection from a web page or tool result then runs as vino with tailnet, SSH agent and the liefern queue in reach. The CLI itself recommends it only for sandboxes without internet (R6). Proposal: `arbeit` uses `auto`; keep `ccraw` for lab VMs; let the owner decide after a week whether `ccraw` loses the flag. Not changed in this plan.
- `arbeit sag` types into a pane. Guard: state `wartet` only, exact tmux target, pane command is `claude`. Needs architect review.
- A hook that can deny all writes (`ordner-sperre`) can lock the owner out of work when wrong. Guard: fails open, switch file, never for HEAD.
- Local bandit-nix checkout is 206 commits behind with uncommitted changes: all work in worktrees from `origin/main`.

### 9.4 Top 5 to adopt

1. One task = one worktree = one branch = one tmux session = one agent (R2). → `arbeit` + lock.
2. A session manager with a popup picker and a "last session" key, and agents that start work through it (R1). → `arbeit wahl`, `Alt+s`/`Alt+z`, skill `delegier`.
3. One root for all code, predictable paths (R3). → `~/src/<repo>` flat; host/org nesting is not worth it for one owner with ~37 repos.
4. Organise by actionability with an archive and an inbox (R4). → `src` / `Ablage/<projekt>` / `Archive` / `Eingang`.
5. Permission bypass only in sandboxes; enforce rules with hooks that can really block (R5, R6). → `auto` mode, PreToolUse lock.

Unverified addition: pentesters keep one folder per engagement with scope, notes, scans, loot and report inside, tools outside. The owner's `~/src/sec/{re,ctf,live}` + `scope.md` + loot rules already do this.

## 10. Assumptions

- **A1** `~/.claude/sessions/*.json` keeps `pid`, `cwd`, `kind`, `sessionId`, `procStart`. Internal format; `arbeit` self-checks the fields and `pult` warns when they are gone. Since 2026-12-25 `arbeit liste` compares them with `claude agents --json`, which is also the fallback for the list when the fields vanish. It cannot replace them: in 2.1.358 it has no `procStart` and no `statusUpdatedAt`.
- **A2** `claude -p` and background jobs have `kind != "interactive"`. Verified in plan task 4, step 1, before the hook is written.
- **A3** `ARBEIT_NAME` set in the tmux session reaches Claude's hooks (hooks inherit Claude's environment).
- **A4** `Alt+s`, `Alt+0`, `Alt+z`, `Alt+n` are free in Claude Code and kitty. Checked in plan task 7.
- **A5** kitty class `cockpit` can be reused for the one terminal window.
- **A6** HEAD runs on Opus; delegated sessions on Opus (as `ccraw` today).
- **A7** Blocking Write/Edit for every non-HEAD session in `~` is what the owner wants. One-line switch to `warn`.
- **A8** `~/Ablage` and `~/Eingang` are acceptable names and are on the same filesystem as `~` (`/home`, checked).
- **A9** Files younger than 7 days stay in the first cleanup, because live sessions still use them.

## 11. Not built (on purpose)

sesh/tmuxinator/zoxide, tmux-resurrect, per-project pane layouts, desktop notifications from `arbeit` (the bar shows those of all programs since 2026-12-25, `arbeit` sends none), moving referenced folders, changing `ccraw`, removing `cockpit`, sorting `~/Ablage/alt-2026-12` by project, a `liefern` change (scripts in `~/liefern-skripte` stay after delivery; the folder is listed by `aufraeumen --zahl` when it passes 40 files).
