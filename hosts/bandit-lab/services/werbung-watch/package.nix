{
  writeShellApplication,
  callPackage,
  jq,
  curl,
  coreutils,
}:
writeShellApplication {
  name = "werbung-watch";
  runtimeInputs = [jq curl coreutils (callPackage ../ntfy/lab-push.nix {})];
  text = builtins.readFile ./watch.sh;
}
