# ── cachix: inject token from sops secret ─────────────
cachix() {
  if [[ -r /run/secrets/cachix-secret ]]; then
    CACHIX_AUTH_TOKEN=$(< /run/secrets/cachix-secret) command cachix "$@"
  else
    command cachix "$@"
  fi
}

# ── shodan: init from sops secret on first use; the CLI only ──────
# ── reads ~/.config/shodan/api_key (no env-var support). ──────────
# ── PYTHONWARNINGS hides the pkg_resources deprecation warning ────
# ── from the setuptools_80 pin ────────────────────────────────────
shodan() {
  if [[ ! -s ~/.shodan/api_key && ! -s ~/.config/shodan/api_key && -r /run/secrets/shodan-api-key ]]; then
    command shodan init "$(< /run/secrets/shodan-api-key)"
  fi
  PYTHONWARNINGS="ignore::UserWarning" command shodan "$@"
}

# ── Context7 API key from sops (read by MCP clients via bearerTokenEnvVar) ──
if [[ -r /run/secrets/context7_api_key ]]; then
  export CONTEXT7_API_KEY="$(< /run/secrets/context7_api_key)"
fi

# ── Cloudflare API token from sops (REST API via curl) ──
if [[ -r /run/secrets/cloudflare-api-key ]]; then
  export CLOUDFLARE_API_TOKEN="$(< /run/secrets/cloudflare-api-key)"
fi

# ── Venice API key from sops (venice CLI) ──
if [[ -r /run/secrets/venice_api_key ]]; then
  export VENICE_API_KEY="$(< /run/secrets/venice_api_key)"
fi

# ── Kimi Code — TokenRouter secondary model ───────────────
export KIMI_CODE_EXPERIMENTAL_SECONDARY_MODEL=1

# ── ccraw: Claude Code straight to Anthropic, without the ccr/LiteLLM router env ──
# -u CLAUDECODE: a tmux server started from a Claude session (zeig) passes it on, and Claude then refuses to start.
# In a one-pane tmux window it first opens a shell below Claude's status line (zeig types into that {bottom} pane).
ccraw() {
  if [[ -n $TMUX && $(tmux display -p -t "$TMUX_PANE" '#{window_panes}') == 1 ]]; then
    tmux split-window -d -v -l 8 -t "$TMUX_PANE" -c "$PWD"
  fi
  env -u CLAUDECODE -u ANTHROPIC_BASE_URL -u ANTHROPIC_AUTH_TOKEN -u ANTHROPIC_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_SMALL_FAST_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CONFIG_DIR -u ANTHROPIC_API_KEY claude --model opus --dangerously-skip-permissions "$@"
}

# ── nsp: open a nix shell with nixpkgs packages ──────
nsp() {
  if [[ $# -eq 0 ]]; then
    print "Usage: nsp <package> [package ...]" >&2
    return 1
  fi

  local packages=()
  local package

  for package in "$@"; do
    packages+=("nixpkgs#$package")
  done

  NIXPKGS_ALLOW_UNFREE=1 nix shell --impure "${packages[@]}"
}
