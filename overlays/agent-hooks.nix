# Claude Code / Codex のフック。ソースは pkgs/agent-hooks (1 つの Go モジュール)。
# - agent-guard: PreToolUse で禁止コマンドと Herdr 入力、Home Manager 管理下パスの編集を止める
# checkPhase で go test が走るので、`nix flake check` の home ビルドがテストを兼ねる
{
  agent-hooks = final: prev: {
    agent-hooks = prev.buildGoModule {
      pname = "agent-hooks";
      version = "0.1.0";

      src = ../pkgs/agent-hooks;

      # go.sum が変わったら (Renovate の gomod 更新を含む) 再計算する。
      # scripts/update-hashes.ts が go.sum の差分を検出して更新する。
      vendorHash = "sha256-BZXynYR5NLbcwL4feb7oW+gdq6a/LV71gRxHUc4aKmw=";

      # check-regex-dialect.sh が go run する補助ツールはプロファイルに入れない
      excludedPackages = ["cmd/regex-dialect"];

      # agent-guard のテストは Codex のケースを pkl eval で読む
      nativeCheckInputs = [final.pkl];

      meta.description = "Claude Code and Codex command guard";
    };
  };
}
