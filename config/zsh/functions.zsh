# ------------------------------------------------------------------------------
# Claude Code (https://github.com/anthropics/claude-code)
# ------------------------------------------------------------------------------

function _wezterm_set_user_var() {
  printf "\033]1337;SetUserVar=%s=%s\007" "$1" "$(printf '%s' "$2" | base64)"
}

# IS_CLAUDE user varでWezTermのマウス動作を切り替え
# (herdr 配下ではマウスは herdr が処理するため実質 no-op、生シェルでは従来通り)
function claude() {
  if [[ $# -gt 0 ]]; then
    command claude "$@"
  else
    local rc=0
    _wezterm_set_user_var IS_CLAUDE 1
    command claude || rc=$?
    _wezterm_set_user_var IS_CLAUDE 0
    return $rc
  fi
}

# ------------------------------------------------------------------------------
# herdr (https://herdr.dev)
# ------------------------------------------------------------------------------

# クライアント起動だけ HERDR_CLIENT user var を立てるラッパーを通す
function herdr() {
  if [[ $# -gt 0 ]]; then
    command herdr "$@"
  else
    "$HOME/.config/herdr/scripts/herdr-client.sh"
  fi
}

# ------------------------------------------------------------------------------
# Yazi (https://github.com/sxyazi/yazi)
# ------------------------------------------------------------------------------

# https://yazi-rs.github.io/docs/quick-start/#shell-wrapper
function yi() {
  local tmp cwd rc=0
  tmp=$(mktemp -t "yazi-cwd.XXXXXX") || return
  yazi "$@" --cwd-file="$tmp" || rc=$?
  if cwd="$(command cat -- "$tmp")" && [ -n "$cwd" ] && [ "$cwd" != "$PWD" ]; then
    builtin cd -- "$cwd"
  fi
  rm -f -- "$tmp"
  return $rc
}

# ------------------------------------------------------------------------------
# Pkl (https://pkl-lang.org)
# ------------------------------------------------------------------------------

# .pkl を JSON / YAML へ変換し、入力と同じ場所に <basename>.json / .yaml を書き出す
# 例: pkl2json config.pkl  → config.json を作成/更新
#     pkl2yaml a.pkl b.pkl → a.yaml, b.yaml を一括変換

function pkl2json() {
  pkl eval -f json -o '%{moduleDir}/%{moduleName}.json' "$@"
}

function pkl2yaml() {
  pkl eval -f yaml -o '%{moduleDir}/%{moduleName}.yaml' "$@"
}
