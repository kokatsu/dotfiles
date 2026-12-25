import { appendFileSync, chmodSync, mkdirSync } from 'node:fs';
import {
  createServer,
  type IncomingMessage,
  type ServerResponse,
} from 'node:http';
import type { Socket } from 'node:net';
import { join } from 'node:path';
import { buffer } from 'node:stream/consumers';

const common = [
  'event.timestamp',
  'session.id',
  'prompt.id',
  'deployment.environment',
  'query_source',
  'model',
  'effort',
  'duration_ms',
];
const keep = new Map<string, string[]>([
  [
    'api_request',
    [
      ...common,
      'request_status',
      'cost_usd',
      'input_tokens',
      'output_tokens',
      'cache_read_tokens',
      'cache_creation_tokens',
      'cache_creation_5m_tokens',
      'cache_creation_1h_tokens',
      'ttft_ms',
      'speed',
      'agent.name',
      'skill.name',
      'plugin.name',
      'mcp_server.name',
    ],
  ],
  ['api_error', [...common, 'status_code', 'error', 'attempt']],
  [
    'api_retries_exhausted',
    [
      ...common,
      'status_code',
      'error',
      'total_attempts',
      'total_retry_duration_ms',
    ],
  ],
]);

function object(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== 'object' || Array.isArray(value))
    throw new Error('expected object');
  return value as Record<string, unknown>;
}

function list(value: unknown = []): unknown[] {
  if (!Array.isArray(value)) throw new Error('expected array');
  return value;
}

// Node 24 supports rawJSON; the project's ES2024 TypeScript library omits it.
const { rawJSON } = JSON as JSON & { rawJSON(source: string): object };

function int64(value: unknown) {
  const match =
    typeof value === 'string' &&
    /^([+-]?)(\d+)(?:\.(\d+))?(?:[eE]([+-]?\d+))?$/.exec(value.trim());
  if (!match) throw new Error('invalid intValue');
  const [, sign, whole, fraction = '', exponent = '0'] = match;
  const digits = (whole + fraction).replace(/^0+/, '');
  if (!digits) return rawJSON('0');

  // Move the decimal point before padding. Only zeros may fall past it.
  const width = digits.length - fraction.length + Number(exponent);
  if (width < 1 || width > 19 || /[1-9]/.test(digits.slice(width))) {
    throw new Error('invalid intValue');
  }
  const magnitude = digits.slice(0, width).padEnd(width, '0');
  const limit = sign === '-' ? '9223372036854775808' : '9223372036854775807';
  if (width === 19 && magnitude > limit)
    throw new Error('intValue out of range');
  return rawJSON(sign === '-' ? `-${magnitude}` : magnitude);
}

function attributes(record: unknown) {
  const result = new Map<string, unknown>();
  for (const attr of list(object(record).attributes)) {
    const { key, value } = object(attr);
    if (typeof key !== 'string') throw new Error('expected attribute key');
    const [kind, data] = Object.entries(object(value))[0] ?? [];
    result.set(key, kind === 'intValue' ? int64(data) : (data ?? null));
  }
  return result;
}

export function collectLogs(body: string) {
  // Even a safe integer can be the rounded result of a fractional JSON token.
  const payload: unknown = JSON.parse(
    body,
    (key, value: unknown, context?: { source?: string }) =>
      key === 'intValue' && typeof value === 'number' ? context?.source : value,
  );
  const lines = new Map<string, string[]>();
  let rejected = 0;
  for (const resource of list(object(payload).resourceLogs)) {
    const { resource: info = {}, scopeLogs } = object(resource);
    const inherited = attributes(info);
    for (const scope of list(scopeLogs)) {
      for (const record of list(object(scope).logRecords)) {
        try {
          const attrs = new Map([...inherited, ...attributes(record)]);
          const name = attrs.get('event.name');
          if (typeof name !== 'string') continue;
          const keys = keep.get(name);
          if (!keys) continue;
          const row = Object.fromEntries(
            keys.filter((k) => attrs.has(k)).map((k) => [k, attrs.get(k)]),
          );
          const group = lines.get(name) ?? [];
          group.push(JSON.stringify(row));
          lines.set(name, group);
        } catch {
          rejected++;
        }
      }
    }
  }
  return { lines, rejected };
}

function reply(res: ServerResponse, status: number, body: object) {
  res.shouldKeepAlive = false;
  res.setHeader('Content-Type', 'application/json');
  res.statusCode = status;
  res.end(JSON.stringify(body));
}

export function createReceiver(directory: string) {
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  // launchd can create the directory first for StandardErrorPath.
  chmodSync(directory, 0o700);
  const requests = new WeakMap<Socket, IncomingMessage>();
  const server = createServer(async (req, res) => {
    requests.set(req.socket, req);
    if (req.method !== 'POST')
      return reply(res, 501, { message: 'Unsupported method' });
    // Any web page can submit a form or plain text here. For JSON the browser
    // sends a preflight request first, which the check above refuses.
    const mediaType = req.headers['content-type']
      ?.split(';', 1)[0]
      .trim()
      .toLowerCase();
    if (mediaType !== 'application/json')
      return reply(res, 415, { message: 'Unsupported media type' });
    const length = Number(req.headers['content-length']);
    if (!length)
      return reply(res, 400, { message: 'Invalid OTLP log request' });
    if (length > 16 * 1024 * 1024)
      return reply(res, 413, { message: 'Request body too large' });

    let batch: ReturnType<typeof collectLogs>;
    try {
      batch = collectLogs(
        new TextDecoder('utf-8', { fatal: true }).decode(await buffer(req)),
      );
    } catch {
      return reply(res, 400, { message: 'Invalid OTLP log request' });
    }
    try {
      for (const [name, lines] of batch.lines) {
        // Flush before acknowledging so a WSL VM shutdown cannot lose buffered records.
        appendFileSync(
          join(directory, `${name}.jsonl`),
          `${lines.join('\n')}\n`,
          { mode: 0o600, flush: true },
        );
      }
    } catch (error) {
      console.error('Could not append OTLP logs', error);
      return reply(res, 503, { message: 'Could not append OTLP logs' });
    }
    if (batch.rejected) {
      console.error(`Rejected ${batch.rejected} invalid log records`);
      return reply(res, 200, {
        partialSuccess: {
          rejectedLogRecords: String(batch.rejected),
          errorMessage: 'Invalid log records',
        },
      });
    }
    reply(res, 200, {});
  });
  server.setTimeout(10_000, (socket) => {
    // Before Node emits 'request', only the socket has seen the partial headers.
    if (socket.bytesRead > 0 && !requests.get(socket)?.complete) {
      console.error('Request timed out');
    }
    socket.destroy();
  });
  return server;
}

if (import.meta.main) {
  const [directory, port] = process.argv.slice(2);
  createReceiver(directory).listen(Number(port), '127.0.0.1');
}
