# The push command of the lab's jobs (lab-push.sh). The unit supplies NTFY_TOKEN, NTFY_URL and NTFY_TOPIC.
{
  writeShellApplication,
  curl,
}:
writeShellApplication {
  name = "lab-push";
  runtimeInputs = [curl];
  text = builtins.readFile ./lab-push.sh;
}
