{writeShellApplication}:
writeShellApplication {
  name = "memo";
  text = builtins.readFile ./memo;
}
