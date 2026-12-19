{writeShellApplication}:
writeShellApplication {
  name = "wsl-open";
  text = builtins.readFile ./wsl-open;
}
