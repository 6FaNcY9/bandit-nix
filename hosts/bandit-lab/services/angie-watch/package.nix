{
  writeShellApplication,
  callPackage,
  jq,
  coreutils,
  openssh,
  tailscale,
  gnugrep,
}:
writeShellApplication {
  name = "angie-watch";
  runtimeInputs = [jq coreutils openssh tailscale gnugrep (callPackage ../ntfy/lab-push.nix {})];
  text =
    ''
      CHECK_SCRIPT=''${CHECK_SCRIPT:-${./check-mac.sh}}
    ''
    + builtins.readFile ./watch.sh;
}
