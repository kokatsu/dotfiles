import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import {
  mkdtempSync,
  readFileSync,
  rmSync,
  utimesSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { env, execPath } from 'node:process';
import { createInterface } from 'node:readline';
import { type TestContext, test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';

const gitEnv = {
  PATH: env.PATH,
  GIT_CONFIG_NOSYSTEM: '1',
  GIT_CONFIG_GLOBAL: '/dev/null',
};

function provider(t: TestContext) {
  const child = spawn(
    execPath,
    ['modules/home/programs/codex/codex-statusline.ts', 'git', 'false'],
    {
      env: gitEnv,
      stdio: ['pipe', 'pipe', 'inherit'],
    },
  );
  t.after(() => child.stdin.end());
  const replies = createInterface({ input: child.stdout })[
    Symbol.asyncIterator
  ]();
  let id = 0;
  return async (items: string[], state: object) => {
    const request = {
      jsonrpc: '2.0',
      id: ++id,
      method: 'resources/read',
      params: {
        uri: 'ui://dotfiles-statusline/footer',
        _meta: {
          'com.openai/codex-statusline-state': {
            config: { statusline_items: items },
            ...state,
          },
        },
      },
    };
    child.stdin.write(`${JSON.stringify(request)}\n`);
    const { value } = await replies.next();
    assert.ok(value, 'statusline provider exited before replying');
    const reply = JSON.parse(value);
    assert.equal(reply.id, id);
    assert.equal(reply.error, undefined);
    return JSON.parse(reply.result.contents[0].text)?.children ?? [];
  };
}

test('permission badges follow the current thread and the selected items', async (t) => {
  const read = provider(t);
  const items = ['permissions', 'approval-mode'];
  const workspace = {
    type: 'managed',
    display_name: 'Workspace',
    file_system: { type: 'restricted' },
    network: 'restricted',
  };
  const disk = {
    ...workspace,
    display_name: 'Custom permissions',
    file_system: { type: 'unrestricted' },
  };
  const full = { type: 'disabled' };
  const manual = { policy: 'on-request', reviewer: 'user' };
  const never = { policy: 'never', reviewer: 'user' };
  const badges = async (permissions: object, approval: object) =>
    read(items, { thread: { permissions, approval } });

  assert.deepEqual(await badges(workspace, manual), []);
  for (const [permissions, label] of [
    [full, 'Full Access'],
    [disk, 'Full Disk'],
    [{ ...disk, network: 'enabled' }, 'Full Disk'],
  ] as const) {
    assert.deepEqual(await badges(permissions, manual), [
      { type: 'badge', props: { color: 'warning' }, children: [label] },
    ]);
    assert.deepEqual(await badges(permissions, never), [
      { type: 'badge', props: { color: 'danger' }, children: [label] },
      '·',
      { type: 'badge', props: { color: 'danger' }, children: ['Never Ask'] },
    ]);
  }
  assert.deepEqual(await read(items, { thread: {} }), []);
  assert.deepEqual(await badges({ type: 'external' }, manual), []);
  assert.deepEqual(
    await badges({ ...workspace, display_name: 'Read Only' }, manual),
    [{ type: 'badge', props: { color: 'info' }, children: ['Read Only'] }],
  );
  assert.deepEqual(
    await badges(workspace, { ...manual, reviewer: 'auto-review' }),
    [{ type: 'badge', props: { color: 'warning' }, children: ['Auto Review'] }],
  );
  assert.deepEqual(
    await read(['approval-mode'], {
      thread: { permissions: full, approval: manual },
    }),
    [],
  );
});

test('weekly usage works without a five-hour window or a UI version', async (t) => {
  const read = provider(t);
  const items = ['permissions', 'context-used', 'weekly-limit'];
  const weekly = { window_minutes: 10080, used_percent: 81, resets_at: 1 };
  const thread = { usage: { context: { used_percentage: 17 } } };
  const account = {
    rate_limits: [{ limit_id: 'codex', primary_limit: weekly }],
  };
  const row = await read(items, { thread, account });
  assert.deepEqual(row[0].children, ['Context 17% used']);
  assert.equal(row[1], '·');
  assert.equal(row[2].children[1], 'Weekly 19% left');
  assert.equal(row[2].props.color, 'danger');
  assert.deepEqual(
    await read(items, {
      app: { ui_extensions_version: 1 },
      thread,
      account: {
        rate_limits: [{ limit_id: 'codex', secondary_limit: weekly }],
      },
    }),
    row,
  );
});

function repository(t: TestContext) {
  const cwd = mkdtempSync(join(tmpdir(), 'codex-statusline-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args: string[]) =>
    execFileSync('git', args, { cwd, env: gitEnv });
  git('init', '-q', '-b', 'main');
  const file = join(cwd, 'file');
  const touched = join(cwd, 'touched');
  writeFileSync(file, 'original\n');
  writeFileSync(touched, 'same content\n');
  git('add', 'file', 'touched');
  git(
    '-c',
    'user.name=Test',
    '-c',
    'user.email=test@example.org',
    'commit',
    '--no-gpg-sign',
    '-qm',
    'base',
  );
  return { cwd, file, touched, git };
}

async function branchChanges(
  read: ReturnType<typeof provider>,
  { cwd, touched }: ReturnType<typeof repository>,
) {
  // An outdated timestamp makes Git want to refresh the index.
  utimesSync(touched, 0, 0);
  const index = join(cwd, '.git/index');
  const indexBefore = readFileSync(index);
  const changes = () =>
    read(['branch-changes'], { thread: { workspace: { cwd } } });
  const deadline = performance.now() + 10_000;
  let row = await changes();
  while (!row.length && performance.now() < deadline) {
    await delay(25);
    row = await changes();
  }
  assert.ok(row.length > 0, 'Timed out waiting for Git');
  assert.ok(readFileSync(index).equals(indexBefore), 'The index was rewritten');
  return row[0].children;
}

test('Git counts staged and unstaged lines without writing the index or leaking results across workspaces', async (t) => {
  const repo = repository(t);
  writeFileSync(repo.file, 'staged\n');
  repo.git('add', 'file');
  writeFileSync(repo.file, 'staged\nunstaged\n');
  const read = provider(t);
  const [added, , removed] = await branchChanges(read, repo);
  assert.deepEqual(added.children, ['+2']);
  assert.deepEqual(removed.children, ['-1']);
  const elsewhere = { thread: { workspace: { cwd: tmpdir() } } };
  assert.deepEqual(await read(['branch-changes'], elsewhere), []);
});

test('Git changes without counted lines are told apart without writing the index', async (t) => {
  const read = provider(t);

  assert.deepEqual(await branchChanges(read, repository(t)), [
    'No uncommitted changes',
  ]);

  const untracked = repository(t);
  writeFileSync(join(untracked.cwd, 'new'), 'content\n');
  assert.deepEqual(await branchChanges(read, untracked), [
    'Untracked files only',
  ]);

  const undone = repository(t);
  writeFileSync(undone.file, 'staged\n');
  undone.git('add', 'file');
  writeFileSync(undone.file, 'original\n');
  assert.deepEqual(await branchChanges(read, undone), ['No line changes']);
});
