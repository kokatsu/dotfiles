{writeShellApplication}:
writeShellApplication {
  name = "flake-outdated";
  text = builtins.readFile ./flake-outdated;
}
