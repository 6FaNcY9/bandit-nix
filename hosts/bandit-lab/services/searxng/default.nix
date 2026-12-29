# Private web search for the `recherche` Claude skill: agents ssh to the lab and query
# http://127.0.0.1:8888/search?q=...&format=json, then rate the hits with the bnet router.
# The searches leave from the home network, not from the phone or a cloud API.
# Loopback only (ci/lab-surface.nix): no Traefik route, no tailnet port, no firewall rule.
{pkgs, ...}: let
  seedDir = "/var/lib/searx-seed";
in {
  services.searx = {
    enable = true;
    # One more engine: SearXNG only loads engines from its own directory.
    package = pkgs.searxng.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + "\ncp ${./you.py} searx/engines/you.py\n";
    });
    # SearXNG refuses the default key; searx-seed writes a random one once (root 0600).
    environmentFile = "${seedDir}/env";
    settings = {
      server = {
        bind_address = "127.0.0.1";
        port = 8888;
        secret_key = "$SEARX_SECRET_KEY";
        # Single local user: no bot limiter (it would need valkey) and no image proxy.
        limiter = false;
        image_proxy = false;
        public_instance = false;
      };
      # json is what the skill reads; html stays for a look in the browser over an ssh tunnel.
      search.formats = ["html" "json"];
      # Tested from the lab on 2026-12-14 (engines=<name>, one query each): only google cse
      # and yandex return usable web hits. brave answers with relative /go/v1 links and then
      # rate-limits, wikidata gives 403. duckduckgo: CAPTCHA on every query (2026-12-16), off.
      # gmx, bing, seznam, mojeek: CAPTCHA after 3 queries, off-topic, or Czech shops only.
      engines = [
        {
          name = "yandex";
          disabled = false;
        }
        {
          name = "brave";
          disabled = true;
        }
        {
          name = "wikidata";
          disabled = true;
        }
        {
          name = "duckduckgo";
          disabled = true;
        }
        # 100 queries a day without a key: only for requests that name it (engines=you), see bandit-search.
        {
          name = "you";
          engine = "you";
          shortcut = "you";
          disabled = true;
          timeout = 8.0;
        }
      ];
    };
  };

  # SearXNG logs the full address of every failed engine request, search terms included, and has no
  # setting against it. Lines with an address never reach the journal; the ErrorContext lines stay.
  systemd.services.searx.serviceConfig.LogFilterPatterns = "~https?://";

  systemd.services.searx-seed = {
    description = "Generate the SearXNG secret key once on this host";
    before = ["searx-init.service" "searx.service"];
    requiredBy = ["searx-init.service" "searx.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "searx-seed";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
    path = [pkgs.coreutils];
    script = ''
      f=${seedDir}/env
      if [ ! -s "$f" ]; then
        printf 'SEARX_SECRET_KEY=%s\n' "$(head -c 32 /dev/urandom | sha256sum | cut -c1-64)" > "$f.tmp"
        mv "$f.tmp" "$f"
      fi
    '';
  };
}
