# LiteLLM on 127.0.0.1:4100 (model qwen4-35b) in front of the PCs that serve Qwen4, one whole copy each
# (bandit-cluster laptop/). slayerpc joins the list once its server has been measured.
{inputs, ...}: {
  imports = [inputs.bandit-cluster.nixosModules.qwen4-proxy];
  bandit.qwen4-proxy = {
    enable = true;
    pcs = ["bandit-lab" "albert"];
  };
}
