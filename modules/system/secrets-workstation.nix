{config, ...}: let
  inherit (config.bandit.workstation) homeDirectory username;
in {
  # Laptop-only secrets, kept in files the lab key cannot decrypt
  # (docs/runbooks/sops-split.md). bandit-lab never imports this module.
  sops = {
    defaultSopsFile = ../../secrets/bandit.yaml;

    secrets = {
      "github_ssh_key" = {
        sopsFile = ../../secrets/github.yaml;
        owner = username;
        path = "${homeDirectory}/.ssh/github";
        mode = "0600";
      };
      "github_ssh_key_banditstudent" = {
        sopsFile = ../../secrets/github.yaml;
        owner = username;
        path = "${homeDirectory}/.ssh/github-banditstudent";
        mode = "0600";
      };
      "cachix-secret" = {
        owner = username;
        mode = "0400";
      };
      "context7_api_key" = {
        owner = username;
        mode = "0400";
      };
      "thehost-sshkey" = {
        owner = username;
        path = "${homeDirectory}/.ssh/thehost_mrija";
        mode = "0600";
      };
      "firecrawl-api-key" = {
        owner = username;
        mode = "0400";
      };
      "shodan-api-key" = {
        owner = username;
        mode = "0400";
      };
      "deepseek_api_key" = {
        owner = username;
        mode = "0400";
      };
      "cloudflare-api-key" = {
        owner = username;
        mode = "0400";
      };
      # Venice API (DeepSeek), read by ~/.local/bin/venice via VENICE_API_KEY.
      "venice_api_key" = {
        owner = username;
        mode = "0400";
      };
      # Tailscale API access token (admin console > Settings > Keys); kept at the old file path
      # so tools reading ~/.config/tailscale-api-token keep working.
      "tailscale_api_token" = {
        owner = username;
        mode = "0400";
        path = "${homeDirectory}/.config/tailscale-api-token";
      };
      # Bearer token for `nix run .#mcbots-worker` (same value as the lab's).
      "mcbots-worker-token" = {
        owner = username;
        mode = "0400";
      };
      # Telegram bot token of coc-bot's phone control (Plan 3), read by the coc-bot telegram process.
      coc_telegram_token = {
        owner = username;
        mode = "0400";
      };
      # SSH key of the bandit-job user on albert/slayer, read by tools/auslagern.
      "auslagern-key" = {
        owner = username;
        mode = "0400";
      };
    };
  };
}
