import { defineConfig, type Snippet } from 'jsr:@yuki-yano/zeno@^0.4.1';

const isDarwin = Deno.build.os === 'darwin';
const isLinux = Deno.build.os === 'linux';
// defineConfig の env は PWD・HOME・SHELL・ZENO_* しか渡さない
const isWSL = !!Deno.env.get('WSL_DISTRO_NAME');

export default defineConfig(() => {
  const snippets: Snippet[] = [
    // -------------------------------------------------------------------------
    // Tools
    // -------------------------------------------------------------------------
    { name: 'bat', keyword: 'bag', snippet: 'bat --style grid' },
    {
      // Claude Code と Codex は 1 つのディレクトリしか受け付けないので、nono-agent の記録と
      // devcontainer から写した記録 (devcontainer-transcripts.nix) の場所は ccusage にだけ渡す
      name: 'ccusage (with nono-agent and devcontainers)',
      keyword: 'ccu',
      snippet: [
        'CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR,$XDG_DATA_HOME/nono-agent/claude"',
        'CODEX_HOME="$CODEX_HOME,$XDG_DATA_HOME/nono-agent/codex,$XDG_DATA_HOME/ccusage/codex"',
        'PI_AGENT_DIR="$PI_CODING_AGENT_DIR/sessions,$XDG_DATA_HOME/nono-agent/pi/sessions,$XDG_DATA_HOME/ccusage/pi"',
        'bunx ccusage@latest',
      ].join(' '),
    },
    { name: 'codex --no-daemon', keyword: 'ca', snippet: 'codex --no-daemon' },
    { name: 'fd', keyword: 'fd', snippet: 'fd --hidden' },
    { name: 'eza', keyword: 'e', snippet: 'eza --icons --git' },
    { name: 'eza -a', keyword: 'ea', snippet: 'eza -a --icons --git' },
    {
      name: 'eza -aahl',
      keyword: 'ee',
      snippet: "eza -aahl --icons --git --time-style='+%Y-%m-%d %H:%M:%S'",
    },
    { name: 'lazydocker', keyword: 'lzd', snippet: 'lazydocker' },
    {
      name: 'git-graph',
      keyword: 'gg',
      snippet:
        `git-graph --model catppuccin --style bold --color always --max-count 50 --format '%H%d %s' --highlight-head 'bold,black,bg:bright_yellow' HEAD`,
    },
    { name: 'lazygit', keyword: 'lg', snippet: 'lazygit' },
    { name: 'neovim', keyword: 'vi', snippet: 'nvim' },
    {
      name: 'rg (exclude uuid)',
      keyword: 'rgu',
      snippet:
        "rg -P '^(?!.*[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}).*\\K{{pattern}}'",
    },
    { name: 'yazi', keyword: 'y', snippet: 'yazi' },

    // -------------------------------------------------------------------------
    // Git
    // -------------------------------------------------------------------------
    {
      name: 'git status',
      keyword: 'gs',
      snippet: 'git status --short --branch',
    },
    { name: 'git add', keyword: 'ga', snippet: 'git add' },
    { name: 'git commit', keyword: 'gc', snippet: 'git commit' },
    {
      name: 'git commit -m',
      keyword: 'gcm',
      snippet: "git commit -m '{{message}}'",
    },
    {
      name: 'git commit --amend',
      keyword: 'gca',
      snippet: 'git commit --amend',
    },
    { name: 'git push', keyword: 'gp', snippet: 'git push' },
    { name: 'git pull', keyword: 'gpl', snippet: 'git pull' },
    { name: 'git diff', keyword: 'gd', snippet: 'git diff' },
    { name: 'git checkout', keyword: 'gco', snippet: 'git checkout' },
    { name: 'git switch', keyword: 'gsw', snippet: 'git switch' },
    { name: 'git branch', keyword: 'gb', snippet: 'git branch' },
    {
      name: 'git log --oneline',
      keyword: 'gl',
      snippet: 'git log --oneline',
    },
    { name: 'git stash', keyword: 'gst', snippet: 'git stash' },

    // -------------------------------------------------------------------------
    // Dev Container
    // -------------------------------------------------------------------------
    {
      name: 'devcontainer up',
      keyword: 'dcu',
      snippet: 'devcontainer up --workspace-folder .',
    },
    {
      name: 'devcontainer up (rebuild)',
      keyword: 'dcur',
      snippet:
        'devcontainer up --workspace-folder . --remove-existing-container && docker image prune -f --filter label=devcontainer.metadata',
    },
    {
      name: 'devcontainer up (rebuild without cache)',
      keyword: 'dcurn',
      snippet:
        'devcontainer up --workspace-folder . --remove-existing-container --build-no-cache && docker image prune -f --filter label=devcontainer.metadata',
    },
    {
      name: 'devcontainer exec',
      keyword: 'dce',
      snippet: 'devcontainer exec --workspace-folder . {{command}}',
    },
    {
      name: 'devcontainer claude',
      keyword: 'dcc',
      snippet: 'dc-agent claude',
    },
    {
      name: 'devcontainer claude (skip permissions)',
      keyword: 'dcy',
      snippet: 'dc-agent claude --dangerously-skip-permissions',
    },
    {
      name: 'devcontainer codex',
      keyword: 'dcx',
      snippet: 'dc-agent codex',
    },
    {
      name: 'devcontainer codex (bypass approvals and sandbox)',
      keyword: 'dcxy',
      snippet: 'dc-agent codex --dangerously-bypass-approvals-and-sandbox',
    },
    {
      // devcontainer exec はポートを転送せず、ブラウザ経由の localhost:1455 コールバックが届かない
      name: 'devcontainer codex login (device auth)',
      keyword: 'dcxl',
      snippet:
        'devcontainer exec --workspace-folder . codex login --device-auth',
    },
    {
      name: 'devcontainer pi',
      keyword: 'dcp',
      snippet: 'dc-agent pi',
    },

    // -------------------------------------------------------------------------
    // nono
    // -------------------------------------------------------------------------
    { name: 'nono claude', keyword: 'noc', snippet: 'nono-agent claude' },
    { name: 'nono codex', keyword: 'nox', snippet: 'nono-agent codex' },
    {
      name: 'nono codex login (device auth)',
      keyword: 'noxl',
      snippet: 'nono-agent codex login --device-auth',
    },
    { name: 'nono pi', keyword: 'nopi', snippet: 'nono-agent pi' },

    // -------------------------------------------------------------------------
    // Utility (global snippets)
    // -------------------------------------------------------------------------
    {
      name: 'null',
      keyword: 'N',
      snippet: '>/dev/null 2>&1',
      context: { lbuffer: '.+\\s' },
    },
    {
      name: 'exclude uuid',
      keyword: 'nuid',
      snippet:
        "| rg -v '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'",
      context: { lbuffer: '.+\\s' },
    },
  ];

  // ---------------------------------------------------------------------------
  // OS-specific snippets
  // ---------------------------------------------------------------------------
  if (isLinux) {
    snippets.push({
      name: 'clear & fastfetch',
      keyword: 'c',
      snippet: 'clear && fastfetch',
    });
  }

  if (isWSL) {
    snippets.push({
      name: 'copy (WSL)',
      keyword: 'copy',
      // WSLg が X クリップボードと Windows クリップボードを双方向同期するため、
      // win32yank.exe (Windows プロセス起動で実測 462ms) ではなく xsel (実測 9ms) を使う
      snippet: 'xsel -ib',
    });
    snippets.push({
      name: 'home-manager switch',
      keyword: 'hm',
      snippet: "home-manager switch --flake '.#wsl'",
    });
  }

  if (isDarwin) {
    snippets.push({
      name: 'home-manager switch',
      keyword: 'hm',
      snippet: "home-manager switch --flake '.#mac'",
    });
    snippets.push({
      name: 'darwin-rebuild',
      keyword: 'rebuild',
      snippet: "sudo darwin-rebuild switch --flake '.#mac'",
    });
  }

  return {
    snippets,
    history: {
      // 履歴の行は ID や時刻も持つので、fzf.nix の Ctrl+Y (行全体) の代わりにコマンドの列を写す。
      // zeno は列の中のタブと改行を U+001F と U+001E に置き換えている
      fzfOptions: isWSL
        ? [
          `--bind='ctrl-y:execute-silent(printf %s {s7} | tr "\\037\\036" "\\t\\n" | xsel -ib)'`,
        ]
        : [],
    },
  };
});
