{
  writeShellApplication,
  coreutils,
  jq,
}:
writeShellApplication {
  name = "dc-tabs";
  runtimeInputs = [coreutils jq];
  text = builtins.readFile ./dc-tabs;
}
