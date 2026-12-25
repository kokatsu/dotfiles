import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import process from 'node:process';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { stripVTControlCharacters } from 'node:util';

// Pi resolves this specifier through a jiti alias; outside Pi it has to point
// at the installed copy, which also serves as the width oracle because Pi
// throws when a rendered line is wider than the terminal.
const piTui = pathToFileURL(process.env.PI_TUI ?? '').href;
registerHooks({
  resolve: (specifier, context, next) =>
    specifier === '@earendil-works/pi-tui'
      ? { url: piTui, shortCircuit: true }
      : next(specifier, context),
});
const { visibleWidth } = (await import(piTui)) as {
  visibleWidth(s: string): number;
};
const { default: statusline } = await import('./statusline.ts');

type Render = (width: number) => string[];

async function setup(opts: {
  cwd: string;
  sessionName?: string;
  branch?: string;
  statuses?: Map<string, string>;
  level?: string;
}) {
  // biome-ignore lint/suspicious/noExplicitAny: Pi supplies event-specific handlers and footer arguments.
  const handlers: Record<string, (event: any, ctx: any) => void> = {};
  let render: Render | undefined;
  const ctx = {
    hasUI: true,
    model: { id: 'gpt-6.1-sol', provider: 'openai-codex', reasoning: true },
    getContextUsage: () => ({
      tokens: 61_000,
      contextWindow: 500_000,
      percent: 12.3,
    }),
    sessionManager: {
      getCwd: () => opts.cwd,
      getSessionName: () => opts.sessionName,
      getEntries: () => [],
    },
    ui: {
      // biome-ignore lint/suspicious/noExplicitAny: Pi supplies event-specific handlers and footer arguments.
      setFooter(factory: any) {
        render = factory(
          { requestRender() {} },
          {},
          {
            getGitBranch: () => opts.branch ?? 'main',
            getExtensionStatuses: () => opts.statuses ?? new Map(),
            onBranchChange: () => () => {},
          },
        ).render;
      },
    },
  };
  await statusline({
    // biome-ignore lint/suspicious/noExplicitAny: Pi supplies event-specific handlers and footer arguments.
    on: (event: string, handler: any) => {
      handlers[event] = handler;
    },
    getThinkingLevel: () => opts.level ?? 'medium',
  });
  handlers.session_start({}, ctx);
  handlers.provider_stream_event(
    {
      provider: 'openai-codex',
      data: {
        type: 'codex.rate_limits',
        rate_limits: {
          primary: { used_percent: 42, window_minutes: 300, reset_at: 0 },
          secondary: { used_percent: 5, window_minutes: 10080, reset_at: 0 },
        },
      },
    },
    ctx,
  );
  assert.ok(render);
  return render;
}

const cases = [
  { name: 'ascii', cwd: '/tmp/project' },
  { name: 'japanese session name', cwd: '/tmp/project', sessionName: '日本語' },
  { name: 'japanese path', cwd: '/tmp/日本語のとても長いディレクトリ名' },
  { name: 'japanese branch', cwd: '/tmp/project', branch: '機能/ステータス行' },
  {
    name: 'emoji presentation selector',
    cwd: '/tmp/project',
    sessionName: '❤️☀️',
  },
  {
    name: 'themed status',
    cwd: '/tmp/project',
    statuses: new Map([['a', '\x1b[2mReady\x1b[22m '.repeat(20)]]),
  },
];

for (const c of cases) {
  test(`footer fits the terminal: ${c.name}`, async () => {
    const render = await setup(c);
    for (const width of [0, 1, 2, 3, 20, 40, 80, 81, 120]) {
      for (const line of render(width)) {
        assert.ok(
          visibleWidth(line) <= width,
          `${visibleWidth(line)} > ${width}: ${JSON.stringify(line)}`,
        );
      }
    }
  });
}

test('themed status keeps its escape sequences whole', async () => {
  const render = await setup({
    cwd: '/tmp/project',
    statuses: new Map([['a', '\x1b[2mReady\x1b[22m']]),
  });
  const line = render(120)[1];
  // biome-ignore lint/suspicious/noControlCharactersInRegex: Match terminal escape sequences.
  assert.match(line.replace(/\x1b\[[0-9;]*m/g, ''), /\| Ready /);
  // biome-ignore lint/suspicious/noControlCharactersInRegex: Match terminal escape sequences.
  assert.doesNotMatch(line, /(?<!\x1b)\[[0-9;]*m/);
});

test('every thinking level except off stands out from the dim text', async () => {
  const draw = async (level: string) => {
    const render = await setup({ cwd: '/tmp/project', level });
    const [before, after] = render(120)[0].split('⚡');
    return {
      color: before.slice(before.lastIndexOf('\x1b')),
      text: stripVTControlCharacters(after),
    };
  };
  const off = await draw('off');
  for (const level of ['minimal', 'low', 'medium', 'high', 'xhigh', 'max']) {
    const { color, text } = await draw(level);
    assert.ok(text.startsWith(level), text);
    assert.notEqual(color, off.color, level);
  }
});

test('footer has one column of padding on both sides', async () => {
  const render = await setup({ cwd: '/tmp/project' });
  for (const width of [2, 3, 20, 80, 120]) {
    for (const line of render(width)) {
      assert.ok(line.startsWith(' '));
      assert.ok(line.endsWith(' '));
    }
  }
});
