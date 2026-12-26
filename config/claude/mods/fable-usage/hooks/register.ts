import type { Register } from 'claude-code';

const FETCH_MS = 5 * 60 * 1000;
const RENDER_MS = 60 * 1000;

// disableAllHooks keeps the child from firing the user's SessionStart/Stop
// hooks (herdr session reports, notifications) and from loading mods, this one included.
// Only stream-json carries the report as data, and -p takes it only with --verbose.
const USAGE_ARGV = [
  'claude',
  '-p',
  '--no-session-persistence',
  '--settings',
  '{"disableAllHooks":true}',
  '--output-format',
  'stream-json',
  '--verbose',
  '/usage',
];
// mkdir is atomic, so of the sessions sharing the cache, the one that creates
// the directory for the current slot is the only one to run /usage in it.
const CLAIM_SCRIPT =
  'mkdir -p "$1" && mkdir "$1/$2" && ' +
  'find "$1" -mindepth 1 -maxdepth 1 ! -name "$2" -exec rmdir {} +';
const CACHE_DIR_ARGV = [
  'sh',
  '-c',
  // biome-ignore lint/suspicious/noTemplateCurlyInString: The child shell expands XDG_CACHE_HOME.
  'printf %s "${XDG_CACHE_HOME:-$HOME/.cache}"',
];
const OFFSET_ARGV = ['date', '+%z'];
const THEME_ARGV = ['sh', '-c', 'printf %s "$CC_STATUSLINE_THEME"'];

// cc-statusline's palettes and thresholds, picked by the same CC_STATUSLINE_THEME,
// so this line matches the 7d line the statusLine command prints above it.
type Palette = { dim: string; green: string; yellow: string; red: string };
const rgb = (r: number, g: number, b: number) => `\x1b[38;2;${r};${g};${b}m`;
const PALETTES: Record<string, Palette> = {
  'catppuccin-latte': {
    dim: rgb(156, 160, 176),
    green: rgb(64, 160, 43),
    yellow: rgb(223, 142, 29),
    red: rgb(210, 15, 57),
  },
  'catppuccin-frappe': {
    dim: rgb(115, 121, 148),
    green: rgb(166, 209, 137),
    yellow: rgb(229, 200, 144),
    red: rgb(231, 130, 132),
  },
  'catppuccin-macchiato': {
    dim: rgb(110, 115, 141),
    green: rgb(166, 218, 149),
    yellow: rgb(238, 212, 159),
    red: rgb(237, 135, 150),
  },
  'catppuccin-mocha': {
    dim: rgb(108, 112, 134),
    green: rgb(166, 227, 161),
    yellow: rgb(249, 226, 175),
    red: rgb(243, 139, 168),
  },
};
const ANSI: Palette = {
  dim: '\x1b[2m',
  green: '\x1b[32m',
  yellow: '\x1b[33m',
  red: '\x1b[31m',
};
const RESET = '\x1b[0m';

type Reading = { percent: number; resetsAtMs?: number };
// The fields read here of SDKUsageReport:
// https://code.claude.com/docs/en/agent-sdk/typescript#sdkusagereport
type Limit = {
  kind: string;
  percent: number;
  resets_at: string | null;
  scope?: { model?: { display_name: string } | null } | null;
};

const parseLimits = (stdout: string): Limit[] | null | undefined => {
  const message = stdout.split('\n').find((l) => l.includes('"usage_report"'));
  return message && JSON.parse(message).usage_report.rate_limits?.limits;
};

const parseOffsetMs = (z: string) => {
  const m = /^([+-])(\d{2})(\d{2})$/.exec(z.trim());
  if (!m) return 0;
  return (
    (m[1] === '-' ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3])) * 60 * 1000
  );
};

// A reset can come a fraction of a second short of the minute.
const parseResetMs = (iso: string | null) =>
  iso === null ? undefined : Math.round(Date.parse(iso) / 60000) * 60000;

const formatDuration = (ms: number) => {
  if (ms <= 0) return 'now';
  const totalMin = Math.floor(ms / 60000);
  const hours = Math.floor(totalMin / 60);
  if (hours >= 24) return `${Math.floor(hours / 24)}d ${hours % 24}h`;
  if (hours > 0) return `${hours}h ${totalMin % 60}m`;
  return `${totalMin}m`;
};

const pad = (n: number) => String(n).padStart(2, '0');

const formatLine = (
  r: Reading,
  nowMs: number,
  offsetMs: number,
  { dim, green, yellow, red }: Palette,
) => {
  const usage = r.percent < 50 ? green : r.percent < 80 ? yellow : red;
  let line = `🦋 ${dim}Fable${RESET} ${usage}${r.percent}%${RESET}`;
  if (r.resetsAtMs !== undefined) {
    const remaining = r.resetsAtMs - nowMs;
    const time =
      remaining < 30 * 60000 ? red : remaining < 60 * 60000 ? yellow : green;
    const d = new Date(r.resetsAtMs + offsetMs);
    const stamp = `${pad(d.getUTCMonth() + 1)}/${pad(d.getUTCDate())} ${pad(
      d.getUTCHours(),
    )}:${pad(d.getUTCMinutes())}`;
    line += ` ${time}${formatDuration(
      remaining,
    )}${RESET} ${dim}${stamp}${RESET}`;
  }
  return line;
};

export const register: Register = (on) => {
  on('session.start', async ($, e, next) => {
    const started = await next(e);
    if (!e.isInteractive) return started;

    const cacheDir = (await $.process.run(CACHE_DIR_ARGV)).stdout;
    const cacheBase = `${cacheDir}/claude-fable-usage`;
    const readingFile = `${cacheBase}.json`;
    const slotsDir = `${cacheBase}.slots`;
    const theme = (await $.process.run(THEME_ARGV)).stdout;
    const known = Object.hasOwn(PALETTES, theme);
    const palette = (known && PALETTES[theme]) || ANSI;
    // Sessions share the reading but not the theme, so each theme renders to
    // its own file: statusline.sh picks the same name.
    const lineFile = `${cacheBase}.${known ? theme : 'default'}`;

    const claim = async () => {
      const slot = String(Math.floor((await $.clock.now()) / FETCH_MS));
      const argv = ['sh', '-c', CLAIM_SCRIPT, 'sh', slotsDir, slot];
      return (await $.process.run(argv)).exitCode === 0;
    };
    const fetch = async () => {
      const { exitCode, stdout, stderr } = await $.process.run(USAGE_ARGV, {
        timeoutMs: 30_000,
      });
      if (exitCode !== 0) {
        $.ui.log(`fable-usage: /usage exited ${exitCode}: ${stderr}`, {
          to: 'debug',
        });
        return;
      }
      const limits = parseLimits(stdout);
      // The usage endpoint is failing, although /usage exits 0. After an hour of
      // that rate_limits itself is null, which clears the line.
      if (limits === null) return;
      const fable = limits?.find(
        ({ kind, scope }) =>
          kind === 'weekly_scoped' && scope?.model?.display_name === 'Fable',
      );
      const reading: Reading | null = fable
        ? { percent: fable.percent, resetsAtMs: parseResetMs(fable.resets_at) }
        : null;
      await $.fs.write(readingFile, JSON.stringify(reading));
    };
    const render = async () => {
      // The machine's zone can change while the session lives.
      const offsetMs = parseOffsetMs((await $.process.run(OFFSET_ARGV)).stdout);
      const reading = JSON.parse(
        await $.fs.read(readingFile),
      ) as Reading | null;
      const text = reading
        ? formatLine(reading, await $.clock.now(), offsetMs, palette)
        : '';
      await $.fs.write(lineFile, text);
    };
    const tick = async () => {
      if (await claim()) await fetch();
      await render();
    };
    const logged = () =>
      tick().catch((err) =>
        $.ui.log(`fable-usage: ${String(err)}`, { to: 'debug' }),
      );

    void logged();
    $.clock.every(RENDER_MS, logged);
    return started;
  });
};
