{inputs, ...}: {
  imports = [
    ./sops.nix
    ./secrets-workstation.nix
    ./restic-peer-server.nix
    ./backup-peer.nix
    ./lab-apply.nix
    ./lab-admin.nix
    ./slayer-builder.nix # opt-in Nix builds on the gaming PC (nix-slayer) while it runs the Swiss USB stick
    # pc-admin: admin on the gaming PCs only with the finger (bandit-craft tools/winpc/README.md)
    inputs.bandit-craft.nixosModules.pc-admin
    ./mcp.nix
    ./cli-tools.nix
    ./dsh.nix
    ./core.nix
    ./cachix.nix
    ./boot.nix
    ./hardening.nix
    ./network.nix
    ./tailnet-dns.nix
    ./firmware.nix
    ./users.nix
    ./health-check.nix
    ./local-ai.nix # offline freecode tier: Ollama on 127.0.0.1:11435
    ./qwen4-proxy.nix # LiteLLM for Qwen4 on 127.0.0.1:4100
  ];
}
