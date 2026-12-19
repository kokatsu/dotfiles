# `nix fmt` の整形。設定は各ツールのファイル (.biome.jsonc、.editorconfig、.taplo.toml、
# .yamlfmt) を読ませ、ここでは対象のファイルと引数だけを決める。
{inputs, ...}: {
  imports = [inputs.treefmt-nix.flakeModule];

  perSystem = {pkgs, ...}: {
    treefmt = {
      projectRootFile = "flake.nix";
      # 全 OS の CI で formatter を揃ってビルドすることになるので、検査は
      # `just fmt-check` (nix fmt -- --ci) に任せる
      flakeCheck = false;

      programs = {
        alejandra.enable = true;
        stylua.enable = true;
        gofmt.enable = true;
        taplo.enable = true;
        yamlfmt.enable = true;
        deno = {
          enable = true;
          includes = [
            "config/zeno/config.ts"
            "scripts/fetch-deno-deps.ts"
            "tests/test-zeno.ts"
          ];
        };
      };

      settings.formatter = {
        deno.options = ["--single-quote"];

        # programs.biome は生成した設定を --config-path で渡し、.biome.jsonc を読まない
        biome = {
          command = pkgs.biome;
          options = [
            "check"
            "--write"
            "--linter-enabled=false"
            "--no-errors-on-unmatched"
            "--files-ignore-unknown=true"
          ];
          includes = ["*.js" "*.cjs" "*.mjs" "*.jsx" "*.ts" "*.tsx" "*.json" "*.jsonc" "*.css"];
        };

        # 拡張子のない pkgs/*/<name> なども対象にするため、glob ではなく shfmt -f (shebang 検出) で絞る。
        # 書式は .editorconfig から読ませる
        shfmt = {
          command = pkgs.writeShellApplication {
            name = "shfmt-shell-files";
            runtimeInputs = [pkgs.shfmt];
            text = ''
              mapfile -t files < <(shfmt -f "$@" | grep -v '\.zsh$')
              ((''${#files[@]} == 0)) || exec shfmt -w "''${files[@]}"
            '';
          };
          includes = ["*"];
        };

        pkl = {
          command = pkgs.pkl;
          options = ["format" "-w"];
          includes = ["*.pkl"];
        };
      };
    };
  };
}
