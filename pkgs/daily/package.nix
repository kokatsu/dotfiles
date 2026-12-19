{writeShellApplication}:
writeShellApplication {
  name = "daily";
  text = builtins.readFile ./daily;
}
