# Werkbank Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:subagent-driven-development (or superpowers:executing-plans). Steps use checkboxes. Spec: `~/tmp/werkbank/spec.md`. This plan holds no implementation code on purpose (owner order): each task names the tests to write first, then the behaviour to build.

**Goal:** a tidy home that stays tidy, one named Claude session per folder, one HEAD that delegates.

**Architecture:** two bash tools in bandit-nix (`aufraeumen`, `arbeit`), two hooks + one agent + one skill in claude-standard, small edits to tmux.conf, tools.nix, bindings.nix, pult.py. State in `~/.local/state/{aufraeumen,arbeit}`.

**Tech:** bash, jq, fzf, flock, tmux, systemd user timer, Nix home-manager. No new dependency.

## Global rules for every task

- bandit-nix: never the main checkout (206 commits behind, dirty). One worktree: `git -C ~/src/bandit-nix fetch origin && git -C ~/src/bandit-nix worktree add -b werkbank .worktrees/werkbank origin/main`. Read existing sources there.
- claude-standard: worktree `~/claude-standard/.worktrees/werkbank` from `origin/main`. `hooks/`, `core/`, `sync.sh` are trust files (write-path-guard.sh): they change only on the branch and go live by PR + owner merge. `sync.sh` then copies to `~/.claude`.
- Commits unsigned: `git commit --no-gpg-sign`. No push to main. `/ponytail-review` over the diff before each ship.
- Tests: bash test next to the tool (`tools/<name>.test.sh`, fake `$HOME` in `mktemp -d`, stubs for tmux/claude/kitty as in `tools/cockpit.test.sh`), wired in `ci/script-tests.nix` like `test-liefern` (line 42). Hooks: `hooks/<name>.test.sh` like `session-zahl.test.sh`.
- TDD per task: write the listed tests → run, see them fail → build → run, see them pass → `shellcheck` → commit.
- New tool = entry in `tools/werkzeuge.txt` (check `checks.werkzeuge`) and `--hilfe` in German, same form as `wt`/`liefern`.
- Deploy: never run `liefern`. Write `~/liefern-skripte/laptop-werkbank-<n>.sh`, queue with `liefern add`.
- Nothing is deleted. No secret file is opened.
- Risk marks: **[ARCHITECT]** = `architect` reviews before ship/apply. **[OWNER]** = needs the owner's yes.

## Task list

| # | Task | Repo | liefern | Risk |
|---|---|---|---|---|
| 1 | `aufraeumen`: plan, manifest, undo | bandit-nix wt | no (runs from worktree) | |
| 2 | Cleanup dry run on the real home | home cleanup | no | |
| 3 | `arbeit` core: resolve, lock, worktree, start | bandit-nix wt | no (runs from worktree) | **[ARCHITECT]** |
| 4 | Hook `ordner-sperre.sh` | claude-standard wt | no (PR) | **[ARCHITECT]** |
| 5 | Hook `arbeit-zustand.sh` + `arbeit liste` | both | no | |
| 6 | HEAD agent, skill `delegier`, `arbeit head/sag/fertig/zu/neu` | both | no | **[ARCHITECT]** (`sag`) |
| 7 | tmux keys, picker, status line, Hyprland bindings | bandit-nix wt | no | |
| 8 | `pult` lines, timer, Nix wiring, ship script | bandit-nix wt | **yes** | |
| 9 | Guard rule + agent rules | claude-standard wt | no (PR) | **[ARCHITECT]** |
| 10 | Cleanup apply | home cleanup | no | **[ARCHITECT] [OWNER]** |
| 11 | Switch over + final check | both | no | **[OWNER]** |

---

### Task 1: `aufraeumen` (plan, manifest, undo)

**Repo:** bandit-nix worktree. **Files:** create `tools/aufraeumen`, `tools/aufraeumen.test.sh`; modify `ci/script-tests.nix`, `tools/werkzeuge.txt`. Spec section 4.

- [ ] **Step 1: tests first** (fake home, `AUFRAEUMEN_HOME`, `AUFRAEUMEN_STATE`, `AUFRAEUMEN_PROC` pointing to a fake `/proc` tree, `LIEFERN_DIR`):
  - `dry_run_moves_nothing`: default run leaves the tree byte-identical, writes `plan-<id>.tsv` with 7 columns.
  - one test per stay rule of spec 4.1, each asserting `BLEIBT` and the reason word: `dotfile`, `symlink`, `allowlist`, `short_name`, `geheim` (e.g. `login.keyring.bak`, `schluessel-x.sh`), `git_dir`, `big` (sparse 1 GiB file), `young`, `liefern_queue` (path in `warten/*.eintrag`, also `geparkt`), `referenced_word` (name in a fake hook file; `foo.sh` must not match `foo.sh.bak`), `sibling_script` (script A names script B → B stays), `in_use_cwd`, `in_use_fd`, `inventar_not_free`, `inventar_unknown`.
  - `class_by_extension`: `.sh→skripte`, `.patch→patches`, `.md→berichte`, `.log→daten`, no extension → `daten`, `.tar.gz→pakete`, folder → `ordner`.
  - `folders_need_flag`: a free folder stays without `--ordner`.
  - `apply_moves_and_logs`: files land in `<ziel>/<klasse>/`, `<id>.tsv` and `zurueck-<id>.sh` exist, one log line.
  - `no_overwrite`: target exists → `-2` suffix; source content intact.
  - `undo_roundtrip`: apply, then `zurueck <id>` → tree identical to the start (compare `find | sort` + checksums). Same for running `zurueck-<id>.sh` directly.
  - `undo_never_overwrites`: a new file at the old path → that entry is reported, not moved.
  - `breaker`: 41 candidates without `--inventar` → nothing moves, exit 0, log has `ZU VIELE`.
  - `zahl`: prints `Eingang: N · lose in ~: M`.
  - `names_with_spaces_and_newline`: handled, manifest stays one line per entry.
- [ ] **Step 2:** run `bash tools/aufraeumen.test.sh tools/aufraeumen` → all fail.
- [ ] **Step 3:** build the tool to spec 4. `set -euo pipefail`; moves only with `mv -n --`; refuse to run when `$HOME` is empty or `/`; never follows symlinks; reads file content only of the reference set, never of candidates.
- [ ] **Step 4:** tests pass; `shellcheck tools/aufraeumen`.
- [ ] **Step 5:** add `test-aufraeumen` in `ci/script-tests.nix`, the `werkzeuge.txt` line; commit `feat(aufraeumen): dry-run home sweep with manifest and undo`.

### Task 2: Cleanup dry run on the real home

**Repo:** none (reads `~`, writes only under `~/.local/state/aufraeumen` and `~/tmp/werkbank`). No liefern.

- [ ] **Step 1:** `bash ~/src/bandit-nix/.worktrees/werkbank/tools/aufraeumen --inventar ~/tmp/werkbank/home-inventar.md --tage 7 --ordner --ziel ~/Ablage/alt-2026-12` (no `--apply`).
- [ ] **Step 2: checks:** `ls -A ~ | wc -l` same before and after; `~/Ablage` does not exist; copy the plan to `~/tmp/werkbank/umzug-plan.tsv`.
- [ ] **Step 3: cross-check:** every `UMZUG` row is `free` in the inventory; `lab-pflege-deploy.sh`, `wohnung-weg-deploy.sh`, `liefern-skripte`, `handy-kamera.sh`, `open-surround-bauen.sh`, `slayer-notify.sh`, `handoff-prompt-gate.md`, `NOTFALL-OHNE-CLAUDE.md`, `AGENTS.md` are `BLEIBT`. Any miss = bug in Task 1, fix there first.
- [ ] **Step 4:** write `~/tmp/werkbank/umzug-kurz.md` (German, ≤ 12 lines: count per class, "geheim?" list, the big ones, how to undo). Add one line to the lage board under `## Für dich`.

### Task 3: `arbeit` core **[ARCHITECT]**

**Repo:** bandit-nix worktree. **Files:** create `tools/arbeit`, `tools/arbeit.test.sh`; modify `ci/script-tests.nix`, `tools/werkzeuge.txt`. Spec 5.1–5.3.

- [ ] **Step 1: tests first** (fake `~/src` with two git repos and one plain folder, `ARBEIT_SESSIONS` = fake `~/.claude/sessions`, `ARBEIT_STATE`, stub `tmux`/`claude`/`kitty`/`wt` that log their arguments; a live pid = a `sleep` the test starts):
  - resolve: `exact`, `unique_prefix`, `unique_substring`, `ambiguous_exit2_lists_hits`, `unknown_exit2_hints_neu`, `sec_subfolder` (`sec/ctf/x`).
  - lock: `free_starts_in_main_checkout`; `dead_pid_is_free`; `pid_reuse_is_free` (procStart differs); `bg_kind_is_ignored`; `subfolder_same_key` (session in `repo/sub` blocks `repo`); `worktree_is_other_key`; `fresh_claim_counts` (claim < 60 s + tmux session exists, no sessions json yet).
  - table of 5.2: `busy_no_auftrag_jumps` (no `wt`, no new tmux session); `busy_auftrag_git_makes_worktree` (`wt new <slug>` called once, cwd of the new session = worktree path, name `<projekt>/<slug>`); `busy_auftrag_nogit_refuses`; `slug_rules` (umlauts, spaces, length 24, clash → `-2`).
  - start: `auftrag_not_in_command_string` (auftrag `'; touch PWNED; $(id) "` → tmux stub sees only `arbeit _lauf <name>`, no `PWNED` file, claude stub receives the text as exactly one argument); `env_scrub` (the unset list of zsh.nix:218 is applied); `no_skip_permissions` (claude args contain `--permission-mode auto`, never `--dangerously-skip-permissions`); `exact_tmux_target` (every `-t` starts with `=`); `dots_and_colons_replaced`; `claim_file_fields`; `two_starts_race` (two `arbeit x "a"` in parallel → exactly one in the main checkout, one worktree).
  - `selfcheck`: sessions json without `kind` → `arbeit liste` prints the A1 warning, exit 0.
- [ ] **Step 2:** run → fail.
- [ ] **Step 3:** build to spec. Subcommands in this task: default/`<projekt>`/`<projekt> "auftrag"`, `_lauf`, `--hilfe`. `flock` around check + start.
- [ ] **Step 4:** tests pass; shellcheck.
- [ ] **Step 5: manual check in a scratch repo:** `ARBEIT_SRC=~/tmp/werkbank/spiel` with one git repo; `arbeit spiel "sag hallo"` twice → sessions `spiel` and `spiel/sag-hallo`, the second in `.worktrees/sag-hallo`; `tmux ls` shows both.
- [ ] **Step 6:** architect question: "Can two interactive sessions end up with the same checkout root through `arbeit`, and can task text reach a shell? Diff + tests attached." Fix findings. Commit `feat(arbeit): named tmux session per project with folder lock`.

### Task 4: Hook `ordner-sperre.sh` **[ARCHITECT]**

**Repo:** claude-standard worktree. **Files:** create `hooks/ordner-sperre.sh`, `hooks/ordner-sperre.test.sh`; modify `sync.sh` (wire SessionStart + PreToolUse `Write|Edit|MultiEdit|NotebookEdit` into settings.json with the existing `put` helper), `sync.test.sh`. Spec 5.4.

- [ ] **Step 1: facts first:** start `claude -p "hi"` in `~/tmp/werkbank/spiel`, a `claude --bg` job, and one subagent; note for each what `~/.claude/sessions/*.json` shows (`kind`, `entrypoint`, own file or not) into the task notes. If A2 is wrong, stop and report.
- [ ] **Step 2: tests first** (fixtures: sessions dir, hook JSON on stdin, `ORDNER_SPERRE_STATE`):
  - SessionStart: `alone_no_output`; `second_same_dir_flag_and_text` (text names the other session and `arbeit`); `subdir_same_repo_flag`; `worktree_no_flag`; `own_session_excluded`; `other_dead_no_flag`; `noninteractive_self_no_flag`; `noninteractive_other_no_flag`; `home_non_head_flag`; `home_head_no_flag`; `resume_event_rechecks`.
  - PreToolUse: `flag_and_other_alive_deny` (valid JSON, `permissionDecision: deny`); `flag_and_other_dead_allow_and_flag_removed`; `no_flag_allow_fast` (no jq call, no sessions scan); `mode_warn_never_denies`; `mode_aus_silent`; `broken_sessions_json_allows`; `missing_jq_allows`.
  - sync: `settings_gets_both_entries_once` (idempotent, existing hooks untouched, guard check of `put` still passes).
- [ ] **Step 3:** run → fail. **Step 4:** build. `set -u`, no `set -e`; every error path ends in exit 0 without output. PreToolUse fast path: one `[ -e flag ]`.
- [ ] **Step 5:** tests pass; `bash sync.test.sh`.
- [ ] **Step 6:** architect question: "Can this hook block a session that is alone, block HEAD, or block headless jobs? Can it be bypassed by a second session without Bash?" Commit `feat(hooks): ordner-sperre, one writing session per folder`. Open PR (not merged here).

### Task 5: Hook `arbeit-zustand.sh` + `arbeit liste`

**Repo:** claude-standard worktree (`hooks/arbeit-zustand.sh`, `.test.sh`, `sync.sh` wiring for UserPromptSubmit, Stop, Notification, SessionEnd) and bandit-nix worktree (`tools/arbeit`, test). Spec 6 table.

- [ ] **Step 1: tests first.** Hook: `no_env_no_write`; one test per event → state word (`arbeitet`, `wartet`, `fragt` for the three notification types, other notification types change nothing, `zu`); `sid_stored_once`; `fertig_is_sticky` (Stop after `fertig` keeps `fertig`; a new UserPromptSubmit sets `arbeitet`); `atomic_write` (temp file + mv); `missing_claim_no_error`; runs under 50 ms.
  `arbeit liste`: `sorted_by_need` (fragt, wartet, fertig, arbeitet, zu); `shows_seit_and_auftrag_60`; `pid_gone_shows_zu`; `stale_claim_moves_to_alt` (not deleted); `wild_sessions_listed` (live sessions json without claim, with cwd); `--kurz` one line per session; `zeile` → `2 arbeiten · 1 wartet · 1 fragt`, empty when no sessions.
- [ ] **Step 2:** fail → **Step 3:** build → **Step 4:** pass, shellcheck.
- [ ] **Step 5:** commit in each repo: `feat(hooks): arbeit-zustand`, `feat(arbeit): liste and status line word`.

### Task 6: HEAD, `delegier`, follow-ups **[ARCHITECT for `sag`]**

**Repo:** claude-standard worktree (`agents/head.md`, `skills/delegier/SKILL.md`) and bandit-nix worktree (`tools/arbeit`, test). Spec 6.

- [ ] **Step 1: facts first:** in the scratch session of Task 3, trigger a permission prompt and an AskUserQuestion; confirm the state file says `fragt` both times. If a dialog shows while the state is `wartet`, stop: `sag` must not type then.
- [ ] **Step 2: tests first:**
  - `head_starts_once` (second `arbeit head` only switches); `head_cwd_home_agent_head` (claude args `--agent head --name HEAD`, env `ARBEIT_NAME=HEAD`).
  - `sag_wartet_types_once` (tmux stub: `send-keys -l` with `[HEAD] text`, then `Enter`, exact target, pane command checked = `claude`); `sag_arbeitet_types_nothing`; `sag_fragt_types_nothing`; `sag_writes_chat_note` (bm stub gets `chat/<device>-<sid8>/…`); `sag_no_egress_skips_bm` (folder under `sec/live`); `sag_unknown_name_exit2`; `sag_text_with_quotes_and_newlines` (newlines become spaces, no key names interpreted: `-l` used).
  - `fertig_sets_state_and_tells_von`; `fertig_outside_arbeit_session_exit2`.
  - `zu_refuses_while_arbeitet`; `zu_kills_only_exact_session`; claim goes to `alt/`.
  - `neu_creates_git_repo_in_src`; `neu_refuses_existing`; `neu_rejects_bad_name` (`/`, `..`, leading `-`).
- [ ] **Step 3:** fail → build → pass, shellcheck.
- [ ] **Step 4:** write `agents/head.md` (frontmatter as the other agents; body ≤ 40 lines: role, the three commands, "never edit project files", answer format for the owner) and `skills/delegier/SKILL.md` (≤ 40 lines, the 4 steps of spec 6, one worked example). Check with superpowers:writing-skills: a fresh agent given "Idee: X für bandit-search" calls `arbeit bandit-search "…"` and answers with name + `Alt+s`.
- [ ] **Step 5:** architect question: "`arbeit sag` types into another Claude pane. Which states make that unsafe, and do the guards cover them?" Commit both repos.

### Task 7: tmux interface

**Repo:** bandit-nix worktree. **Files:** `modules/shared/tmux.conf`, `modules/user/terminal/tools.nix:43-44`, `modules/user/desktop/hyprland/bindings.nix:134-135`, `tools/arbeit` (`wahl`), tests. Spec 7.

- [ ] **Step 1:** check A4: Claude Code keybinding docs (skill `keybindings-help` or `claude-code-guide`), kitty.nix, and `tmux list-keys -T root` for `M-s M-0 M-z M-n`. A clash → pick the next free letter and write it into the spec table.
- [ ] **Step 2: tests first:** `wahl_lists_sorted` (fzf stub gets the lines of `liste`); `wahl_enter_switches_exact`; `wahl_escape_no_switch`; `next_waiting_cycles` (`arbeit naechste`: from session A to the next `fragt`/`wartet`, wraps, no-op when none); config test in the style of `tools/hypr-cockpit.test.sh`: tmux.conf has the four `bind -n` lines, old binds unchanged (`git diff` shows additions only), `tmux -f <conf> -L test start-server \; list-keys` parses without error.
- [ ] **Step 3:** build: binds call `arbeit wahl` in `display-popup -E`, `arbeit head`, `switch-client -l`, `arbeit naechste`. Status: left `#S` + branch, right `#(arbeit zeile)` + short key hint, `status-interval 5`. Server tmux (modules/server/tmux.nix) must still load the shared file when `arbeit` is missing: binds guarded with `if-shell 'command -v arbeit'`.
- [ ] **Step 4:** Hyprland: `Mod+C` → `arbeit head`, `Mod+Ctrl+C` → `arbeit`; cockpit script stays in scripts.nix. Update `hypr-cockpit.test.sh`/keybinding help entries that name these keys.
- [ ] **Step 5:** tests pass; `nix flake check` for the touched checks only (script tests + the home-manager build of host bandit, no switch). Commit `feat(tmux): session picker, HEAD key, state in status line`.

### Task 8: pult, timer, Nix wiring, ship script (**liefern add**)

**Repo:** bandit-nix worktree. **Files:** `tools/pult.py`, `tools/pult.test.sh`, `modules/user/desktop/hyprland/scripts.nix` (wire `arbeit`, `aufraeumen` with `writeShellApplication`, runtimeInputs: git, coreutils, jq, fzf, tmux, util-linux, findutils), a user timer + service for `aufraeumen --apply --tage 3` next to the existing user units, `~/.config/aufraeumen/bleibt.txt` seed as a home file (copied once, not a store symlink, so the owner can edit it).

- [ ] **Step 1: tests first:** pult: `shows_sitzungen_block` (from `arbeit liste --kurz`, stubbed), `shows_eingang_line`, `tools_missing_no_crash`. Nix: the home-manager build contains `bin/arbeit`, `bin/aufraeumen`, `aufraeumen.timer` with `Persistent=true`.
- [ ] **Step 2:** build → tests pass → `/ponytail-review` over `git diff origin/main...werkbank` → fix.
- [ ] **Step 3:** ship the branch the usual way (PR, CI green). Then write `~/liefern-skripte/laptop-werkbank.sh` (pull merged main in the place the laptop builds from, home-manager/nixos switch as the other `laptop-*.sh` scripts do) and `liefern add ~/liefern-skripte/laptop-werkbank.sh "Neue Befehle arbeit und aufraeumen, neue tmux-Tasten, täglicher Aufräum-Timer. Laptop baut neu, tmux lädt neu."`
- [ ] **Step 4:** `liefern -n` shows the entry. Do not run it.

### Task 9: Guard rule + agent rules **[ARCHITECT]**

**Repo:** claude-standard worktree. **Files:** `hooks/write-path-guard.sh`, `hooks/write-path-guard.test.sh`, `core/AGENTS.md`, `core/CLAUDE.md` (delegation table: row "new session for an idea → `delegier`"), `core/agents-split.test.sh` if it checks sections. Spec 3.2.

- [ ] **Step 1: tests first:** `new_file_in_home_denied` (reason names `~/liefern-skripte`, `~/Ablage/<projekt>`, `~/tmp/<thema>`, repo `docs/`); `existing_file_in_home_allowed` (`~/AGENTS.md`); `dotfile_in_home_untouched_by_this_rule`; `file_in_subfolder_allowed`; `traversal_denied` (`~/tmp/../neu.sh`); `symlinked_home_path_denied`; all existing guard tests still pass.
- [ ] **Step 2:** fail → build (one rule, before the existing allow) → pass.
- [ ] **Step 3:** AGENTS.md: add section "Ablage" with the 7 rules of spec 3.2; change the Final-report line "Write the script, queue it" to name `~/liefern-skripte/`; add to "Context economy": parallel work = `arbeit`, not a second session in the same folder. Keep the file's style; no other edits.
- [ ] **Step 4:** architect question: "Does the new deny break any current workflow (liefern scripts, lage board, hooks writing to ~)?" Evidence: `grep -rn 'HOME/[a-z-]*\.\(sh\|md\)' ~/claude-standard/skills ~/claude-standard/agents`. Commit, add to the PR of Task 4.

### Task 10: Cleanup apply **[ARCHITECT] [OWNER]**

**Repo:** home cleanup. Runs only after Task 8 is delivered (tool installed) and the owner said yes to `umzug-kurz.md`.

- [ ] **Step 1:** fresh dry run (same command as Task 2); diff against `umzug-plan.tsv`; explain every difference.
- [ ] **Step 2:** architect reads the TSV: "Any row whose move breaks a script, a queue entry or a running session?"
- [ ] **Step 3:** `liefern -n > ~/tmp/werkbank/liefern-vorher.txt`; `ls -A ~ > ~/tmp/werkbank/home-vorher.txt`.
- [ ] **Step 4:** the command with `--apply`.
- [ ] **Step 5: checks:** `liefern -n` output identical; every `alt` path of the manifest is gone and every `neu` exists; `aufraeumen zurueck <id>` on a copy of 3 entries in a temp home works (test from Task 1); `ls ~ | wc -l` reported. Name the undo command in the final report.

### Task 11: Switch over + final check **[OWNER]**

- [ ] **Step 1:** after the owner ran `liefern` and merged the claude-standard PR: `bash ~/claude-standard/sync.sh`; `jq '.hooks' ~/.claude/settings.json | grep -c 'ordner-sperre\|arbeit-zustand'` ≥ 5.
- [ ] **Step 2: end-to-end, in this order:** `arbeit head` → type "Idee: schreib hallo in eine Datei im Projekt spiel" → a session `spiel` appears, `arbeit liste` shows `arbeitet` then `fertig`, HEAD gets the chat line. Second idea for `spiel` while the first is open → `spiel/<slug>` in a worktree. Plain `claude` in the busy folder → Write is denied with the German sentence. `Alt+s`, `Alt+0`, `Alt+z`, `Alt+n` work. `zeig "echo ok"` from a delegated session uses its own lower pane.
- [ ] **Step 3:** tell the owner which of the 5 old sessions in `~` can close (`claude --resume` keeps them). Do not close them.
- [ ] **Step 4:** update `projects/werkbank` in bm (Stand, Tasks: "cockpit nach 1 Woche entfernen? (vino)", "ccraw ohne skip-permissions? (vino)", "Ablage/alt-2026-12 sortieren (vino)"), `graphify update .` in both repos, `wt sweep` (dry) to show the branch state.

## Self-review

- Spec coverage: 3 → T9; 4 → T1, T2, T8 (timer), T10; 5 → T3, T4; 6 → T5, T6; 7 → T7; 9.3 ccraw → D9 in T3 test `no_skip_permissions`, decision left to owner in T11.
- Order: cleanup dry run (T1–T2) and launcher + lock (T3–T4) first, as ordered. T1–T7 need no deploy: tools run from the worktree, hooks are tested with fixtures.
- Open facts checked inside tasks before building on them: A2 (T4 step 1), dialog state (T6 step 1), A4 keys (T7 step 1).
