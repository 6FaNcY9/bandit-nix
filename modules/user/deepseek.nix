# `deepseek "prompt"` or `cmd | deepseek "prompt"`: one-shot DeepSeek chat from the terminal.
# Key comes from sops (modules/system/secrets-workstation.nix, secret deepseek_api_key).
{pkgs, ...}: let
  client = pkgs.writers.writePython3 "deepseek-client" {libraries = [pkgs.python3Packages.requests];} ''
    import os
    import sys

    import requests

    prompt = " ".join(sys.argv[1:])
    piped = "" if sys.stdin.isatty() else sys.stdin.read()
    text = "\n\n".join(p for p in (prompt, piped) if p.strip())
    if not text:
        sys.exit('usage: deepseek "prompt"  or  cmd | deepseek ["prompt"]')

    r = requests.post(
        "https://api.deepseek.com/chat/completions",
        headers={"Authorization": "Bearer " + os.environ["DEEPSEEK_API_KEY"]},
        json={
            "model": "deepseek-chat",
            "messages": [{"role": "user", "content": text}],
        },
        timeout=120,
    )
    if not r.ok:
        sys.exit(f"deepseek: HTTP {r.status_code}: {r.text[:300]}")
    print(r.json()["choices"][0]["message"]["content"])
  '';

  deepseek = pkgs.writeShellApplication {
    name = "deepseek";
    text = ''
      key=/run/secrets/deepseek_api_key
      if [ ! -r "$key" ]; then
        echo "deepseek: $key fehlt (sops-Secret deepseek_api_key)" >&2
        exit 1
      fi
      DEEPSEEK_API_KEY="$(<"$key")"
      export DEEPSEEK_API_KEY
      exec ${client} "$@"
    '';
  };
in {
  home.packages = [deepseek];
}
