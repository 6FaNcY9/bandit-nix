# Offline AI tier for freecode (`freecode --laptop`): a small coding model on the
# laptop itself, for when there is no internet and bandit-lab is down.
# Port 11435, because 11434 is the SSH tunnel to the lab's Ollama.
{
  lib,
  pkgs,
  ...
}: {
  services.ollama = {
    enable = true;
    package = pkgs.ollama-vulkan; # Radeon 760M iGPU; Ollama falls back to CPU if Vulkan fails
    host = "127.0.0.1";
    port = 11435;
    loadModels = ["qwen3.5:4b-q4_K_M"];
    environmentVariables = {
      # Ollama skips iGPUs by default; on the 760M prompt eval is 3x faster than CPU (222 vs 75 tok/s)
      OLLAMA_IGPU_ENABLE = "1";
      # opencode's system prompt alone is ~23k tokens
      OLLAMA_CONTEXT_LENGTH = "32768";
      OLLAMA_MAX_LOADED_MODELS = "1";
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_KEEP_ALIVE = "5m"; # give the RAM back soon after a session
    };
  };
  # The loader waits for the network; started by ollama.service alone it no longer holds up multi-user.target.
  systemd.services.ollama-model-loader.wantedBy = lib.mkForce ["ollama.service"];
  # 14 GB laptop: a runaway model must not take the desktop with it
  systemd.services.ollama.serviceConfig.MemoryMax = "7G";
}
