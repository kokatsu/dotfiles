{
  writeShellApplication,
  coreutils,
  curl,
  jq,
  status-dir,
}:
writeShellApplication {
  name = "status-watch";
  runtimeInputs = [coreutils curl jq status-dir];
  text = builtins.readFile ./status-watch;
}
