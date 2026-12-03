{
  writeShellApplication,
  jq,
  curl,
  coreutils,
  openssh,
  tailscale,
  gnugrep,
}:
writeShellApplication {
  name = "angie-watch";
  runtimeInputs = [jq curl coreutils openssh tailscale gnugrep];
  text =
    ''
      CHECK_SCRIPT=''${CHECK_SCRIPT:-${./check-mac.sh}}
    ''
    + builtins.readFile ./watch.sh;
}
