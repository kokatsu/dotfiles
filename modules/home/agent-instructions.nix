# Codex と Pi のグローバル指示は、一字一句同じ段落を agent-instructions.md に置き、各エージェントの
# 段落をスロットに差し込んで作る。言い回しと配置で挙動が変わるので、共有は同じ段落に限る。
{
  lib,
  pkgs,
}: name: slots: let
  names = ["title" "memory" "afterEnvironment" "testingHeading" "afterTesting"];
  text =
    builtins.replaceStrings
    (map (n: "<!-- slot:${n} -->\n\n") names)
    (map (n: slots.${n}) names)
    (builtins.readFile ./agent-instructions.md);
in
  assert lib.assertMsg (builtins.attrNames slots == lib.sort lib.lessThan names) "${name}: slots must be exactly ${toString names}";
  assert lib.assertMsg (!lib.hasInfix "<!-- slot:" text) "${name}: a slot in agent-instructions.md was left unfilled";
    pkgs.writeText name text
