# musik-suche and lagebericht (bandit-lab)

Two small read-mostly services on bandit-lab. Python stdlib only, no audio downloads.

## musik-suche (weekly, Sun 03:00, Persistent; manual `systemctl start musik-suche`)

- Based on `musik-tools/empfehlungen.py` (norm, split_artists, name_candidates, dedupe,
  mood, Deezer `get` with cache, 0.13 s gap, retry and quota handling, find_artist,
  track_of, selftest). Deezer public API, no key, User-Agent `musik-suche/1`.
- Input: Grist doc `5ci9s1HyCTQD` on http://127.0.0.1:8484 (Bearer key from
  `/var/lib/musik-suche/grist-key`), tables `Likes` and `Empfehlungen`.
  Fallback when the key is missing or Grist fails: Likes from `LIKES_TSV`,
  Empfehlungen from `EMPF_TSV` (else empty), output to
  `/var/lib/musik-suche/neu-YYYY-MM-DD.tsv`, ntfy names the reason.
- Candidates: ~40 liked seed artists per run (random, seeded by date), related
  artists' top tracks (10) plus deeper seed top tracks. Dedupe (norm artist+title)
  against Likes and Empfehlungen; max 4 per artist over existing+new. Pool ~200,
  genre mix proportional to likes.
- LLM scoring: batches of 10, 5 liked songs of the same genre as reference, strict
  JSON per candidate: score 1-10, stimmung (MOOD value), grund (German, max 12 words).
  OpenAI-compatible `/v1/chat/completions`, temperature 0, JSON response format.
  All LLM calls go through the bnet router (127.0.0.1:47810, token via LoadCredential):
  a PC llama-server with `gemma4:12b-it-qat` when healthy, else the lab Ollama. The
  router's `X-Bnet-Host` header fills `rechner`. Bad JSON: retry once, then drop the
  batch. Keep score >= 6, sort, max 60.
- Output: Grist Empfehlungen, existing columns plus `bewertung`, `grund`,
  `gefunden_am`, `rechner` (created if missing), POSTs of 100 rows.
- ntfy (topic mcbots, token from publisher.env): one German line with count and machine,
  or the failure reason.
- systemd: DynamicUser, StateDirectory=musik-suche (cache.json), hardened. Selftest at start.
- Success: a dry run yields >= 50 new rows.

## lagebericht (daily 07:30, Persistent) - read and report only

- Facts, deterministic: `systemctl --failed`; backup units (backup-units.nix plus
  restic-backups-lab): last Result and run time; Grafana firing alerts (as
  grafana-ntfy); Prometheus via the Grafana datasource proxy: `up == 0`,
  `probe_success == 0`; `tailscale status --json`: devices offline > 24 h but seen in
  the last 7 days, devices created in the last 24 h; traffic of the main interfaces
  over 24 h vs the 7-day daily average, flag > 3x. A failing check becomes
  "nicht prüfbar: X".
- LLM (gemma4:12b-it-qat via the bnet router, temperature 0): max 5 short German sentences
  from the facts JSON, problems first, "Alles ruhig" if none. LLM failure: plain facts.
- ntfy title "Lab-Tagesbericht": LLM text, then "Fakten:" with the real problems, so a
  hallucination cannot hide one. `DRY_RUN=1` prints instead of sending.
- Least privilege: DynamicUser; the Grafana admin password comes in via LoadCredential.
