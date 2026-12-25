import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdir, mkdtemp, readdir, readFile, rm, stat } from 'node:fs/promises';
import { connect } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { type TestContext, test } from 'node:test';
import {
  collectLogs,
  createReceiver,
} from '../modules/home/services/claude-otel/claude-otel.ts';

function payload(logRecords: unknown[]) {
  return JSON.stringify({
    resourceLogs: [
      {
        resource: {
          attributes: [{ key: 'model', value: { stringValue: 'fixture' } }],
        },
        scopeLogs: [{ logRecords }],
      },
    ],
  });
}

test('event fields override resource fields and OTLP integers keep all digits', () => {
  const max = '9223372036854775807';
  const body = payload([
    {
      attributes: [
        { key: 'event.name', value: { stringValue: 'api_error' } },
        { key: 'attempt', value: { intValue: max } },
        { key: 'model', value: { stringValue: 'override' } },
      ],
    },
    {
      attributes: [
        { key: 'event.name', value: { stringValue: 'constructor' } },
      ],
    },
  ]);
  for (const encoding of [body, body.replace(JSON.stringify(max), max)]) {
    const { lines, rejected } = collectLogs(encoding);
    assert.equal(rejected, 0);
    assert.deepEqual([...lines.keys()], ['api_error']);
    const [line] = lines.get('api_error') ?? [];
    assert.equal(JSON.parse(line).model, 'override');
    assert.match(line, /"attempt":\s*9223372036854775807\b/);
  }
});

test('int64 accepts exact decimal and exponent encodings within signed bounds', () => {
  const template = payload([
    {
      attributes: [
        { key: 'event.name', value: { stringValue: 'api_error' } },
        { key: 'attempt', value: { intValue: 'VALUE' } },
      ],
    },
  ]);
  const cases: [string, string | null][] = [
    ['1e18', '1000000000000000000'],
    ['1.20E+2', '120'],
    ['10e-1', '1'],
    ['9.223372036854775807e18', '9223372036854775807'],
    ['-9.223372036854775808e18', '-9223372036854775808'],
    ['-0e1000', '0'],
    ['9223372036854775808', null],
    ['-9223372036854775809', null],
    ['9223372036854775807.1', null],
    ['1.00000000000000001', null],
    ['1e-400', null],
    ['1e1000', null],
  ];
  for (const [input, expected] of cases) {
    for (const token of [input, JSON.stringify(input)]) {
      const { lines, rejected } = collectLogs(
        template.replace('"VALUE"', token),
      );
      assert.equal(rejected, expected === null ? 1 : 0, token);
      if (expected === null) {
        assert.equal(lines.size, 0, token);
      } else {
        const [line] = lines.get('api_error') ?? [];
        assert.match(
          line,
          new RegExp(`"attempt":\\s*${expected}\\s*[,}]`),
          token,
        );
      }
    }
  }
});

async function startReceiver(t: TestContext) {
  const directory = await mkdtemp(join(tmpdir(), 'claude-otel-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const server = createReceiver(directory);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => {
    const closed = once(server, 'close');
    server.close();
    server.closeAllConnections();
    return closed;
  });
  const address = server.address();
  assert.ok(address && typeof address === 'object');
  const post = (body: string, type = 'application/json') =>
    fetch(`http://127.0.0.1:${address.port}/v1/logs`, {
      method: 'POST',
      headers: { 'Content-Type': type },
      body,
    });
  return { directory, server, port: address.port, post };
}

test('the OTLP receiver appends allowed fields and rejects only malformed records', async (t) => {
  const { directory, post } = await startReceiver(t);
  const good = {
    attributes: [
      { key: 'event.name', value: { stringValue: 'api_request' } },
      { key: 'input_tokens', value: { intValue: '7' } },
      { key: 'tool_input', value: { stringValue: 'private fixture' } },
    ],
  };
  const bad = {
    attributes: [{ key: 'input_tokens', value: { intValue: 'invalid' } }],
  };
  const mixed = await post(payload([good, bad, good]));
  assert.equal(mixed.status, 200);
  assert.equal(mixed.headers.get('connection'), 'close');
  assert.deepEqual(await mixed.json(), {
    partialSuccess: {
      rejectedLogRecords: '1',
      errorMessage: 'Invalid log records',
    },
  });
  const file = join(directory, 'api_request.jsonl');
  const rows = (await readFile(file, 'utf8')).trimEnd().split('\n');
  assert.deepEqual(
    rows.map((line) => JSON.parse(line)),
    [
      { model: 'fixture', input_tokens: 7 },
      { model: 'fixture', input_tokens: 7 },
    ],
  );
  assert.equal((await stat(file)).mode & 0o777, 0o600);

  assert.deepEqual(await readdir(directory), ['api_request.jsonl']);
  assert.deepEqual(await (await post('{}')).json(), {});
  assert.equal((await post('{')).status, 400);
  assert.equal(
    (
      await post(
        JSON.stringify({
          resourceLogs: [...JSON.parse(payload([good])).resourceLogs, null],
        }),
      )
    ).status,
    400,
  );
  assert.deepEqual(await (await post(payload([good]))).json(), {});
  assert.equal((await readFile(file, 'utf8')).trimEnd().split('\n').length, 3);
});

test('only JSON requests are accepted', async (t) => {
  const { directory, port, post } = await startReceiver(t);
  const body = payload([
    {
      attributes: [{ key: 'event.name', value: { stringValue: 'api_error' } }],
    },
  ]);
  for (const type of [
    'text/plain;charset=UTF-8',
    'application/x-www-form-urlencoded',
    'multipart/form-data; boundary=x',
    'application/jsonp',
  ]) {
    assert.equal((await post(body, type)).status, 415, type);
  }
  const url = `http://127.0.0.1:${port}/v1/logs`;
  const untyped = await fetch(url, { method: 'POST', body: new Blob([body]) });
  assert.equal(untyped.status, 415);
  const preflight = await fetch(url, { method: 'OPTIONS' });
  assert.equal(preflight.status, 501);
  assert.equal(preflight.headers.get('access-control-allow-origin'), null);
  assert.deepEqual(await readdir(directory), []);

  const json = await post(body, 'Application/JSON; charset=utf-8');
  assert.equal(json.status, 200);
});

test('a failed append allows the exporter to resend the batch', async (t) => {
  const { directory, post } = await startReceiver(t);
  const file = join(directory, 'api_error.jsonl');
  const body = payload([
    {
      attributes: [{ key: 'event.name', value: { stringValue: 'api_error' } }],
    },
  ]);
  await mkdir(file);
  assert.equal((await post(body)).status, 503);
  await rm(file, { recursive: true });
  assert.equal((await post(body)).status, 200);
  assert.deepEqual(JSON.parse(await readFile(file, 'utf8')), {
    model: 'fixture',
  });
});

test('only an unfinished request logs a timeout', async (t) => {
  const { server, port } = await startReceiver(t);
  const messages: unknown[][] = [];
  t.mock.method(console, 'error', (...args: unknown[]) => messages.push(args));
  server.setTimeout(150);
  const signal = AbortSignal.timeout(5_000);
  const idle = connect(port, '127.0.0.1');
  await once(idle, 'close', { signal });
  assert.deepEqual(messages, []);
  const headers =
    'POST /v1/logs HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\n';
  for (const partial of [headers, `${headers}Content-Length: 2\r\n\r\n{`]) {
    messages.length = 0;
    const stalled = connect(port, '127.0.0.1');
    stalled.write(partial);
    await once(stalled, 'close', { signal });
    assert.deepEqual(messages, [['Request timed out']]);
  }
});
