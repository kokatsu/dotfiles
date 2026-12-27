{
  config,
  pkgs,
  lib,
  isWSL,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  configDir = config.home.sessionVariables.CLAUDE_CONFIG_DIR;

  # devcontainer の Claude の設定 volume にある jsonl と、jsonl に残らないコストを持つ
  # cc-statusline の statusline-unlogged/*.bin を、ホストの cc-statusline が読む場所へ写す。
  # Codex と Pi の jsonl は、ccusage だけが読む場所へ写す (zeno のスニペット)。ホストの Codex の
  # sessions に入れると、索引に載って記憶の材料になりうる。
  # `*-claude` などは compose で付けた名前、`claude-code-config-*` などは Anthropic の
  # devcontainer の例に倣った名前。Claude の写し先に `devcontainer-` を付けるのは、
  # ホストと同じパスにマウントしたコンテナのセッションがホストの /resume の一覧に混ざらないため。
  # docker CLI を Nix から渡すのは、WSL の docker が apt 由来でスケジューラの PATH に無いため
  sync = pkgs.writeShellScript "devcontainer-transcripts-sync" ''
    set -euo pipefail
    export PATH="${lib.makeBinPath [pkgs.docker-client pkgs.coreutils]}"
    unlogged="${configDir}/statusline-unlogged"
    volumes=$(docker volume ls --quiet)
    mounts=()
    while IFS= read -r volume; do
      case $volume in
        *-claude | claude-code-config-*)
          copies="${configDir}/projects/devcontainer-$volume"
          mounts+=(--volume "$volume:/claude/$volume:ro" --volume "$copies:/projects/$volume")
          ;;
        *-codex | codex-config-*)
          copies="${config.xdg.dataHome}/ccusage/codex/sessions/$volume"
          mounts+=(--volume "$volume:/codex/$volume:ro" --volume "$copies:/sessions/$volume")
          ;;
        *-pi | pi-config-*)
          copies="${config.xdg.dataHome}/ccusage/pi/$volume"
          mounts+=(--volume "$volume:/pi/$volume:ro" --volume "$copies:/sessions/$volume")
          ;;
        *) continue ;;
      esac
      # 先に作らないと docker が root の所有で作る
      mkdir -p "$copies" "$unlogged"
    done <<<"$volumes"
    [ ''${#mounts[@]} -gt 0 ] || exit 0
    # 比較よりコンテナの起動のほうが重いので、全部の volume を 1 つのコンテナで写す。
    # volume の projects はコンテナのユーザーだけが読める (700) ので root で読み、
    # 写したものをホストのユーザーの所有に変える
    docker run --rm --network none --env OWNER="$(id -u):$(id -g)" \
      "''${mounts[@]}" --volume "$unlogged:/unlogged" \
      alpine:3.25 sh -euo pipefail -c '
        # cp と touch の間に追記されると、同じ更新時刻でもコピー先が短いので、大きさも比べる
        list() {
          find . -type f "$@" -exec stat -c "%Y %s %n" {} + | sort
        }
        copy() {
          src=$1 dst=$2
          shift 2
          [ -d "$src" ] || return 0
          # 1 件ずつ比べると、数千件では stat の起動だけで数秒かかる
          (cd "$dst" && list "$@") >/tmp/copied
          cd "$src"
          list "$@" | comm -23 - /tmp/copied | cut -d " " -f 3- | while IFS= read -r f; do
            d="$dst/$f"
            [ ! "$d" -nt "$f" ] || continue
            mkdir -p "$(dirname "$d")"
            # cc-statusline は *.jsonl を読み、statusline-unlogged の古い *.tmp を消すので、
            # どちらでもない名前で書いてから置き換える
            cp "$f" "$d.part"
            chown "$OWNER" "$d.part"
            touch -r "$f" "$d.part"
            mv "$d.part" "$d"
          done
          find "$dst" -type d ! -user "''${OWNER%:*}" -exec chown "$OWNER" {} +
        }
        for volume in /claude/*; do
          copy "$volume/projects" "/projects/''${volume##*/}" -name "*.jsonl"
          # cc-statusline は 25 時間更新のない *.bin を消す。それより古いものを写すと、消すたびに写し直す
          copy "$volume/statusline-unlogged" /unlogged -name "*.bin" -mmin -1500
        done
        for volume in /codex/* /pi/*; do
          copy "$volume/sessions" "/sessions/''${volume##*/}" -name "*.jsonl"
        done
      '
  '';
in
  lib.mkMerge [
    (lib.mkIf isWSL {
      systemd.user.services.devcontainer-transcripts = {
        Unit.Description = "Copy devcontainer transcripts for cc-statusline and ccusage";
        Service = {
          Type = "oneshot";
          ExecStart = toString sync;
        };
      };

      systemd.user.timers.devcontainer-transcripts = {
        Unit.Description = "Copy devcontainer transcripts every minute";
        Timer.OnCalendar = "minutely";
        Install.WantedBy = ["timers.target"];
      };
    })

    (lib.mkIf isDarwin {
      launchd.agents.devcontainer-transcripts = {
        enable = true;
        config = {
          ProgramArguments = [(toString sync)];
          # スリープ中の発火は落ちるが、次の実行で差分をまとめて写す
          StartInterval = 60;
          RunAtLoad = true;
          ProcessType = "Background";
        };
      };
    })
  ]
