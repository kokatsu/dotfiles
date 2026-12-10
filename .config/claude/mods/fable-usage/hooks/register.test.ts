import type { On } from 'claude-code';
import { expect, mock, test } from 'claude-code/testing';

const NOW = Date.UTC(2026, 10, 10, 6, 0); // 2026-11-10 15:00 +0900
const WEEKLY_RESET = '2026-11-16T23:00:00.000Z'; // 11/17 08:00 +0900
const FABLE_7_59 =
  'Current week (Fable): 2% used · resets Nov 17, 7:59am (Asia/Tokyo)\n';
// The same instant as FABLE_7_59, printed by a machine at +0800.
const FABLE_6_59 =
  'Current week (Fable): 2% used · resets Nov 17, 6:59am (Asia/Taipei)\n';
const CACHE_BASE = '/cache/claude-fable-usage';
const LINE_FILE = `${CACHE_BASE}.default`;
const READING_FILE = `${CACHE_BASE}.json`;
const MINUTE = 60 * 1000;
// biome-ignore lint/suspicious/noControlCharactersInRegex: Match terminal escape sequences.
const strip = (s: string) => s.replace(/\x1b\[[0-9;]*m/g, '');

type File = { text: string; mtimeMs: number };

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
    files = new Map<string, File>(),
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
  on('session.usage', () => ({
    value: {
      startedAt: 0,
      context: { window: 1_000_000 },
      rateLimits: [
        {
          kind: 'seven_day',
          percentUsed: 2,
          resetsAt: WEEKLY_RESET,
        },
      ],
    },
  }));
  on('fs.write', (_$, e) => {
    files.set(e.path, { text: e.text, mtimeMs: clock.now() });
    return { value: undefined };
  });
  on('fs.read', (_$, e) => {
    const file = files.get(e.path);
    return file ? { value: file.text } : { deny: `ENOENT: ${e.path}` };
  });
  on('fs.stat', (_$, e) => {
    const file = files.get(e.path);
    return file
      ? {
          value: {
            kind: 'file',
            size: file.text.length,
            mtimeMs: file.mtimeMs,
            isLink: false,
          },
        }
      : { deny: `ENOENT: ${e.path}` };
  });
  const raw = () => files.get(LINE_FILE)?.text ?? '';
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
    relocate: (z: string, stdout: string) => {
      zone = z;
      usageStdout = stdout;
    },
  };
};

const interactive = {
  cwd: '/w',
  surface: 'terminal',
  isInteractive: true,
} as const;

test('writes the Fable line, snapped to the weekly reset, and re-renders it', async ($, on) => {
  const { clock, line } = world(on, FABLE_7_59);
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 2% 6d 17h 11/17 08:00');

  await clock.advance(60 * MINUTE);
  expect(line()).toBe('🦋 Fable 2% 6d 16h 11/17 08:00');
});

test('clears the line when /usage has no Fable window', async ($, on) => {
  const { clock, files } = world(on, 'Current week (all models): 2% used\n');
  await $.session.start(interactive);
  await clock.settle();
  expect(files.get(LINE_FILE)?.text).toBe('');
});

test('a headless session runs nothing', async ($, on) => {
  const { clock, files, usageRuns } = world(on, FABLE_7_59);
  await $.session.start({ cwd: '/w', surface: null, isInteractive: false });
  await clock.settle();
  expect(usageRuns()).toBe(0);
  expect(files.size).toBe(0);
});

test('reads a reset joined to its time with "at"', async ($, on) => {
  const { clock, line } = world(
    on,
    'Current week (Fable): 12% used · resets Nov 17 at 8am (Asia/Tokyo)\n',
  );
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 12% 6d 17h 11/17 08:00');
});

test('reads a reset that falls in the next year', async ($, on) => {
  const { clock, line } = world(
    on,
    'Current week (Fable): 2% used · resets Jan 1, 2027, 8am (Asia/Tokyo)\n',
    { now: Date.UTC(2026, 11, 28, 6, 0) }, // 2026-12-28 15:00 +0900
  );
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 2% 3d 17h 01/01 08:00');
});

test('a session started later renders the reading without running /usage', async ($, on) => {
  const { clock, files, line, usageRuns } = world(on, FABLE_7_59);
  await $.session.start(interactive);
  await clock.settle();
  files.set(READING_FILE, {
    text: JSON.stringify({
      percent: 40,
      resetsAtMs: Date.parse(WEEKLY_RESET),
    }),
    mtimeMs: clock.now(),
  });
  await clock.advance(2 * MINUTE);
  await $.session.start(interactive);
  await clock.settle();
  expect(usageRuns()).toBe(1);
  expect(line()).toBe('🦋 Fable 40% 6d 16h 11/17 08:00');
});

test('runs /usage once per five minutes, not once per minute', async ($, on) => {
  const { clock, usageRuns } = world(on, FABLE_7_59);
  await $.session.start(interactive);
  await clock.settle();
  await clock.advance(14 * MINUTE);
  expect(usageRuns()).toBe(3);
});

test('a failed /usage keeps the last reading and waits for the next slot', async ($, on) => {
  const files = new Map<string, File>([
    [
      READING_FILE,
      {
        text: JSON.stringify({
          percent: 40,
          resetsAtMs: Date.parse(WEEKLY_RESET),
        }),
        mtimeMs: NOW - 10 * MINUTE,
      },
    ],
  ]);
  const { clock, line, usageRuns } = world(on, '', { files, usageExit: 1 });
  await $.session.start(interactive);
  await clock.settle();
  expect(usageRuns()).toBe(1);
  expect(line()).toBe('🦋 Fable 40% 6d 17h 11/17 08:00');

  await clock.advance(MINUTE);
  expect(usageRuns()).toBe(1);
});

test('sessions started together run /usage once', async ($, on) => {
  const { clock, line, usageRuns } = world(on, FABLE_7_59);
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
  const { clock, line, usageRuns, relocate } = world(on, FABLE_6_59, {
    zone: '+0800',
  });
  await $.session.start(interactive);
  await clock.settle();
  expect(line()).toBe('🦋 Fable 2% 6d 17h 11/17 07:00');

  relocate('+0900', FABLE_7_59);
  await clock.advance(MINUTE);
  expect(usageRuns()).toBe(1);
  expect(line()).toBe('🦋 Fable 2% 6d 16h 11/17 08:00');

  await clock.advance(4 * MINUTE);
  expect(usageRuns()).toBe(2);
  expect(line()).toBe('🦋 Fable 2% 6d 16h 11/17 08:00');
});

test('colors the line with the CC_STATUSLINE_THEME palette', async ($, on) => {
  const { clock, files } = world(on, FABLE_7_59, {
    theme: 'catppuccin-macchiato',
  });
  await $.session.start(interactive);
  await clock.settle();
  expect(files.get(`${CACHE_BASE}.catppuccin-macchiato`)?.text).toBe(
    '🦋 \x1b[38;2;110;115;141mFable\x1b[0m \x1b[38;2;166;218;149m2%\x1b[0m ' +
      '\x1b[38;2;166;218;149m6d 17h\x1b[0m \x1b[38;2;110;115;141m11/17 08:00\x1b[0m',
  );
});

test('falls back to plain ANSI colors without a known theme', async ($, on) => {
  const { clock, raw } = world(on, FABLE_7_59);
  await $.session.start(interactive);
  await clock.settle();
  expect(raw()).toBe(
    '🦋 \x1b[2mFable\x1b[0m \x1b[32m2%\x1b[0m ' +
      '\x1b[32m6d 17h\x1b[0m \x1b[2m11/17 08:00\x1b[0m',
  );
});

test('an unknown theme named like an Object property falls back to ANSI', async ($, on) => {
  const { clock, raw } = world(on, FABLE_7_59, { theme: 'constructor' });
  await $.session.start(interactive);
  await clock.settle();
  expect(raw()).toBe(
    '🦋 \x1b[2mFable\x1b[0m \x1b[32m2%\x1b[0m ' +
      '\x1b[32m6d 17h\x1b[0m \x1b[2m11/17 08:00\x1b[0m',
  );
});

test('sessions with different themes keep their own lines', async ($, on) => {
  const { clock, files, retheme } = world(on, FABLE_7_59, {
    theme: 'catppuccin-macchiato',
  });
  await $.session.start(interactive);
  await clock.settle();
  retheme('catppuccin-mocha');
  await $.session.start(interactive);
  await clock.settle();
  await clock.advance(MINUTE);
  const macchiato = files.get(`${CACHE_BASE}.catppuccin-macchiato`)?.text;
  const mocha = files.get(`${CACHE_BASE}.catppuccin-mocha`)?.text;
  expect(macchiato?.startsWith('🦋 \x1b[38;2;110;115;141m')).toBe(true);
  expect(mocha?.startsWith('🦋 \x1b[38;2;108;112;134m')).toBe(true);
});
