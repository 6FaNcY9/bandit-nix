# LiteLLM on 127.0.0.1:4100 (bandit-cluster laptop/): model qwen4-35b, one whole copy on each PC below, and klein,
# the small gemma4 on slayerpc (only while no game needs its card), otherwise on the lab. Command: zusammen.
{inputs, ...}: {
  imports = [inputs.bandit-cluster.nixosModules.qwen4-proxy];
  bandit.qwen4-proxy = {
    enable = true;
    pcs = ["bandit-lab" "albert"];
  };
}
