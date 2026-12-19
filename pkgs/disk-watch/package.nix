{
  writeShellApplication,
  coreutils,
  gawk,
  jq,
  status-dir,
}:
writeShellApplication {
  name = "disk-watch";
  runtimeInputs = [coreutils gawk jq status-dir];
  text = builtins.readFile ./disk-watch;
}
