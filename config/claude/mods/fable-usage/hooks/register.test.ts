import type { On } from 'claude-code';
import { expect, mock, test } from 'claude-code/testing';

const NOW = Date.UTC(2026, 10, 10, 6, 0); // 2026-11-10 15:00 +0900
const RESET = Date.UTC(2026, 10, 16, 23, 0); // 11/17 08:00 +0900
const limit = (kind: string, percent: number, model?: string) => ({
  kind,
  percent,
  resets_at: '2026-11-16T22:59:59.612345+00:00',
  scope: model === undefined ? null : { model: { display_name: model } },
});
const usage = (rate_limits: { limits: unknown[] | null } | null) =>
  [
    { type: 'system' },
    { type: 'assistant', usage_report: { rate_limits } },
    { type: 'result' },
  ]
    .map((message) => `${JSON.stringify(message)}\n`)
    .join('');
const FABLE_2 = usage({
  limits: [
    limit('weekly_all', 9),
    limit('weekly_scoped', 50, 'Opus'),
    limit('session_scoped', 70, 'Fable'),
    limit('weekly_scoped', 2, 'Fable'),
  ],
});
const CACHE_BASE = '/cache/claude-fable-usage';
const LINE_FILE = `${CACHE_BASE}.default`;
const READING_FILE = `${CACHE_BASE}.json`;
const MINUTE = 60 * 1000;
// biome-ignore lint/suspicious/noControlCharactersInRegex: Match terminal escape sequences.
const strip = (s: string) => s.replace(/\x1b\[[0-9;]*m/g, '');

const result = (exitCode: number, stdout: string) => ({
  value: {
    exitCode,
    stdout,
    stderr: '',
    isStdoutTruncated: false,
    isStderrTruncated: false,
  },
});

const world = (
  on: On,
  usageStdout: string,
  {
    now = NOW,
    files = new Map<string, string>(),
    usageExit = 0,
    zone = '+0900',
    theme = '',
  } = {},
) => {
  const clock = mock.clock(on, { now });
  const claimed = new Set<string>();
  let usageRuns = 0;
  on('session.start', (_$, e) => ({ cwd: e.cwd }));
  on('process.run', (_$, e) => {
    if (e.argv[0] === 'date') return result(0, `${zone}\n`);
    if (e.argv[0] === 'sh' && e.argv.length > 3) {
      const slot = e.argv.at(-1) ?? '';
      if (claimed.has(slot)) return result(1, '');
      claimed.add(slot);
      return result(0, '');
    }
    if (e.argv[0] === 'sh' && e.argv[2]?.includes('CC_STATUSLINE_THEME'))
      return result(0, theme);
    if (e.argv[0] === 'sh') return result(0, '/cache');
    usageRuns += 1;
    return result(usageExit, usageExit === 0 ? usageStdout : '');
  });
  on('fs.write', (_$, e) => {
    files.set(e.path, e.text);
    return { value: undefined };
  });
  on('fs.read', (_$, e) => {
    const text = files.get(e.path);
    return text === undefined ? { deny: `ENOENT: ${e.path}` } : { value: text };
  });
  const raw = () => files.get(LINE_FILE) ?? '';
  const line = () => strip(raw());
  return {
    clock,
    files,
    line,
    raw,
    usageRuns: () => usageRuns,
    retheme: (t: string) => {
      theme = t;
    },
    relocate: (z: string) => {
      zone = z;
    },
  };
};

const interactive = {
  cwd: '/w',
  surface: 'terminal',
  isInteractive: true,
} as const;

test('writes the Fable line, with the reset on the minute, and re-renders it', async ($, on) => {
  const { clock, line } = world(on, FABLE_2);
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 2% 6d 17h 11/17 08:00');

  await clock.advance(60 * MINUTE);
  expect(line()).toBe('🦋 Fable 2% 6d 16h 11/17 08:00');
});

for (const [missing, output] of [
  ['Fable window', usage({ limits: [limit('weekly_all', 9)] })],
  ['plan usage', usage(null)],
  ['report', 'Current week (Fable): 2% used\n'],
] as const) {
  test(`clears the line when /usage has no ${missing}`, async ($, on) => {
    const { clock, files } = world(on, output);
    await $.session.start(interactive);
    await clock.settle();
    expect(files.get(READING_FILE)).toBe('null');
    expect(files.get(LINE_FILE)).toBe('');
  });
}

test('leaves out a reset the server does not know', async ($, on) => {
  const { clock, line } = world(
    on,
    usage({
      limits: [{ ...limit('weekly_scoped', 0, 'Fable'), resets_at: null }],
    }),
  );
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 0%');
});

test('a headless session runs nothing', async ($, on) => {
  const { clock, files, usageRuns } = world(on, FABLE_2);
  await $.session.start({ cwd: '/w', surface: null, isInteractive: false });
  await clock.settle();
  expect(usageRuns()).toBe(0);
  expect(files.size).toBe(0);
});

test('a session started later renders the reading without running /usage', async ($, on) => {
  const { clock, files, line, usageRuns } = world(on, FABLE_2);
  await $.session.start(interactive);
  await clock.settle();
  files.set(READING_FILE, JSON.stringify({ percent: 40, resetsAtMs: RESET }));
  await clock.advance(2 * MINUTE);
  await $.session.start(interactive);
  await clock.settle();
  expect(usageRuns()).toBe(1);
  expect(line()).toBe('🦋 Fable 40% 6d 16h 11/17 08:00');
});

test('runs /usage once per five minutes, not once per minute', async ($, on) => {
  const { clock, usageRuns } = world(on, FABLE_2);
  await $.session.start(interactive);
  await clock.settle();
  await clock.advance(14 * MINUTE);
  expect(usageRuns()).toBe(3);
});

for (const [failure, output, usageExit] of [
  ['a failed /usage', '', 1],
  ['a failing usage endpoint', usage({ limits: null }), 0],
] as const) {
  test(`${failure} keeps the last reading and waits for the next slot`, async ($, on) => {
    const files = new Map<string, string>([
      [READING_FILE, JSON.stringify({ percent: 40, resetsAtMs: RESET })],
    ]);
    const { clock, line, usageRuns } = world(on, output, { files, usageExit });
    await $.session.start(interactive);
    await clock.settle();
    expect(usageRuns()).toBe(1);
    expect(line()).toBe('🦋 Fable 40% 6d 17h 11/17 08:00');

    await clock.advance(MINUTE);
    expect(usageRuns()).toBe(1);
  });
}

test('sessions started together run /usage once', async ($, on) => {
  const { clock, line, usageRuns } = world(on, FABLE_2);
  await Promise.all([
    $.session.start(interactive),
    $.session.start(interactive),
  ]);
  await clock.settle();
  expect(usageRuns()).toBe(1);
  expect(line()).toBe('🦋 Fable 2% 6d 17h 11/17 08:00');

  await clock.advance(5 * MINUTE);
  expect(usageRuns()).toBe(2);
});

test('follows a time zone change during the session', async ($, on) => {
  const { clock, line, relocate } = world(on, FABLE_2, { zone: '+0800' });
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 2% 6d 17h 11/17 07:00');

  relocate('+0900');
  await clock.advance(MINUTE);
  expect(line()).toBe('🦋 Fable 2% 6d 16h 11/17 08:00');
});

test('colors the line with the CC_STATUSLINE_THEME palette', async ($, on) => {
  const { clock, files } = world(on, FABLE_2, {
    theme: 'catppuccin-macchiato',
  });
  await $.session.start(interactive);
  await clock.settle();
  expect(files.get(`${CACHE_BASE}.catppuccin-macchiato`)).toBe(
    '🦋 \x1b[38;2;110;115;141mFable\x1b[0m \x1b[38;2;166;218;149m2%\x1b[0m ' +
      '\x1b[38;2;166;218;149m6d 17h\x1b[0m \x1b[38;2;110;115;141m11/17 08:00\x1b[0m',
  );
});

test('falls back to plain ANSI colors without a known theme', async ($, on) => {
  const { clock, raw } = world(on, FABLE_2);
  await $.session.start(interactive);
  await clock.settle();
  expect(raw()).toBe(
    '🦋 \x1b[2mFable\x1b[0m \x1b[32m2%\x1b[0m ' +
      '\x1b[32m6d 17h\x1b[0m \x1b[2m11/17 08:00\x1b[0m',
  );
});

test('an unknown theme named like an Object property falls back to ANSI', async ($, on) => {
  const { clock, raw } = world(on, FABLE_2, { theme: 'constructor' });
  await $.session.start(interactive);
  await clock.settle();
  expect(raw()).toBe(
    '🦋 \x1b[2mFable\x1b[0m \x1b[32m2%\x1b[0m ' +
      '\x1b[32m6d 17h\x1b[0m \x1b[2m11/17 08:00\x1b[0m',
  );
});

test('sessions with different themes keep their own lines', async ($, on) => {
  const { clock, files, retheme } = world(on, FABLE_2, {
    theme: 'catppuccin-macchiato',
  });
  await $.session.start(interactive);
  await clock.settle();
  retheme('catppuccin-mocha');
  await $.session.start(interactive);
  await clock.settle();
  await clock.advance(MINUTE);
  const macchiato = files.get(`${CACHE_BASE}.catppuccin-macchiato`);
  const mocha = files.get(`${CACHE_BASE}.catppuccin-mocha`);
  expect(macchiato?.startsWith('🦋 \x1b[38;2;110;115;141m')).toBe(true);
  expect(mocha?.startsWith('🦋 \x1b[38;2;108;112;134m')).toBe(true);
});
