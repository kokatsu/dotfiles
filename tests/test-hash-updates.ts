import { deepStrictEqual as equal, ok } from 'node:assert/strict';
import {
  copyFile,
  mkdir,
  mkdtemp,
  readFile,
  realpath,
  rm,
  writeFile,
} from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import process from 'node:process';
import { after, test } from 'node:test';
import {
  binaryFile,
  checked,
  goModules,
  hexToSri,
  type Manifest,
  packages,
  parseManifest,
  type Run,
  replaceHashes,
  run,
  section,
  sri,
  version,
} from '../scripts/hash-update-lib.ts';
import {
  binaryHashes,
  update,
  vendorHash,
  verify,
} from '../scripts/update-hashes.ts';

const root = process.cwd();
const temporary = await mkdtemp(
  join(await realpath(tmpdir()), 'hash-update-test-'),
);
after(() => rm(temporary, { recursive: true, force: true }));
const oldHash = `sha256-${'A'.repeat(43)}=`;
const newHash = hexToSri('11'.repeat(32));

async function rejects(fn: () => unknown, message: string): Promise<void> {
  try {
    await fn();
  } catch (error) {
    if (String(error).includes(message)) return;
    throw error;
  }
  throw new Error(`expected failure containing ${message}`);
}

async function commitAll(directory: string, message: string): Promise<void> {
  await checked(run, 'git', ['add', '.'], directory);
  await checked(
    run,
    'git',
    [
      '-c',
      'user.name=test',
      '-c',
      'user.email=test@example.test',
      'commit',
      '-qm',
      message,
    ],
    directory,
  );
}

function setVersion(source: string, name: string, value: string): string {
  const body = section(source, name);
  return source.replace(
    body,
    body.replace(/version = "[^"]+"/, `version = "${value}"`),
  );
}

const sample = `{
  demo = mkBinaryRelease rec {
    version = "1.0";
    hashes = {
      "aarch64-linux" = "${oldHash}";
    };
    platformMap = { "aarch64-linux" = "linux-arm64"; };
  };
}
`;
const entry: Manifest[string] = {
  version: '1.0',
  hashSource: 'prefetch',
  targets: {
    'aarch64-linux': {
      url: 'https://example.test/1.0/linux-arm64/tool',
      hash: oldHash,
    },
  },
};

test('replacement preserves other packages, verifies count, and is idempotent', async () => {
  const source = sample + sample.replaceAll('demo', 'other');
  const result = replaceHashes(source, 'demo', { 'aarch64-linux': newHash });
  equal(result, source.replace(oldHash, newHash));
  equal(replaceHashes(result, 'demo', { 'aarch64-linux': newHash }), result);
  await rejects(
    () => replaceHashes(source, 'absent', { hash: newHash }),
    'expected one match, got 0',
  );
  await rejects(
    () => replaceHashes(sample + sample, 'demo', { hash: newHash }),
    'expected one match, got 2',
  );
  await rejects(
    () => replaceHashes(sample, 'demo', { 'x86_64-linux': newHash }),
    'expected one match, got 0',
  );
  await rejects(
    () =>
      replaceHashes(
        sample.replace(
          `      "aarch64-linux" = "${oldHash}";`,
          `      "aarch64-linux" = "${oldHash}";\n      "aarch64-linux" = "${oldHash}";`,
        ),
        'demo',
        { 'aarch64-linux': newHash },
      ),
    'expected one match, got 2',
  );
  await rejects(
    () =>
      version(
        sample.replace('version = "1.0";', 'version = "$(evil)";'),
        'demo',
      ),
    'invalid version',
  );
  await rejects(() => sri('sha256-invalid'), 'invalid SHA256');
});

test('manifest rejects missing packages, platforms, stale versions and hashes', async () => {
  equal(parseManifest(JSON.stringify({ demo: entry }), sample), {
    demo: entry,
  });
  await rejects(() => parseManifest('{}', sample), 'packages differ');
  await rejects(
    () =>
      parseManifest(
        JSON.stringify({ demo: { ...entry, targets: {} } }),
        sample,
      ),
    'platforms differ',
  );
  await rejects(
    () =>
      parseManifest(
        JSON.stringify({ demo: { ...entry, version: '2' } }),
        sample,
      ),
    'version mismatch',
  );
  await rejects(
    () =>
      parseManifest(
        JSON.stringify({
          demo: {
            ...entry,
            targets: {
              'aarch64-linux': {
                ...entry.targets['aarch64-linux'],
                hash: newHash,
              },
            },
          },
        }),
        sample,
      ),
    'hash mismatch',
  );
});

test('publisher checksums use manifest URLs and require one valid hash per target', async () => {
  const calls: string[][] = [];
  const mock: Run = (command, args) => {
    calls.push([command, ...args]);
    return Promise.resolve({
      code: 0,
      stderr: '',
      stdout: JSON.stringify({
        platforms: { 'linux-arm64': { checksum: '11'.repeat(32) } },
      }),
    });
  };
  equal(await binaryHashes({ ...entry, hashSource: 'manifest' }, mock), {
    'aarch64-linux': newHash,
  });
  equal(calls, [['curl', '-fsSL', 'https://example.test/1.0/manifest.json']]);
  const sumsEntry: Manifest[string] = {
    ...entry,
    hashSource: 'sha256sums',
    targets: {
      linux: {
        url: 'https://example.test/rust-v1/codex-package-linux.tar.gz',
        hash: oldHash,
      },
    },
  };
  const sums: Run = () =>
    Promise.resolve({
      code: 0,
      stderr: '',
      stdout: `${'11'.repeat(32)}  codex-package-linux.tar.gz\n${'22'.repeat(
        32,
      )}  unrelated.tar.gz`,
    });
  equal(await binaryHashes(sumsEntry, sums), { linux: newHash });
  await rejects(
    () =>
      binaryHashes(sumsEntry, async (...args) => ({
        ...(await sums(...args)),
        stdout: `${(await sums(...args)).stdout}\n`.repeat(2),
      })),
    'expected one checksum',
  );
  await rejects(
    () =>
      binaryHashes({ ...entry, hashSource: 'manifest' }, () =>
        Promise.resolve({ code: 0, stderr: '', stdout: '{"platforms":{}}' }),
      ),
    'invalid SHA256',
  );
  await rejects(
    () =>
      binaryHashes(entry, () =>
        Promise.resolve({ code: 1, stderr: 'offline', stdout: '' }),
      ),
    'offline',
  );
});

test('every real overlay target can be changed without touching its neighbours', async () => {
  const binary = await readFile(binaryFile, 'utf8');
  const names = [...binary.matchAll(/^ {2}([\w-]+) = mkBinaryRelease/gm)].map(
    (m) => m[1],
  );
  equal(
    names.length,
    [...binary.matchAll(/^(?![ \t]*#).*mkBinaryRelease.*\{/gm)].length,
  );
  if (!names.length) throw new Error('no binary packages');
  for (const name of names) {
    version(binary, name);
    const body = section(binary, name);
    const systems = [...body.matchAll(/^ {6}"([\w-]+)" = "sha256-/gm)].map(
      (m) => m[1],
    );
    equal(systems.length, 3);
    const result = replaceHashes(
      binary,
      name,
      Object.fromEntries(systems.map((s) => [s, newHash])),
    );
    equal(
      result,
      binary.replace(body, body.replace(/sha256-[A-Za-z0-9+/]{43}=/g, newHash)),
    );
    const path = `${temporary}/binary.nix`;
    await writeFile(path, result);
    await checked(run, 'nix-instantiate', ['--parse', path]);
  }
  for (const file of [
    'overlays/npm-packages.nix',
    'overlays/source-builds.nix',
  ]) {
    const source = await readFile(file, 'utf8');
    const discovered = [...source.matchAll(/^ {2}([\w-]+) = _final: prev:/gm)]
      .map((m) => m[1])
      .sort();
    equal(
      discovered,
      packages
        .filter((p) => p.file === file)
        .map((p) => p.name)
        .sort(),
    );
    for (const name of discovered) {
      version(source, name);
      const body = section(source, name);
      const fields = [
        ...body.matchAll(/^\s+(hash|npmDepsHash|vendorHash) = /gm),
      ].map((m) => m[1]);
      const result = replaceHashes(
        source,
        name,
        Object.fromEntries(fields.map((f) => [f, newHash])),
      );
      equal(
        result,
        source.replace(
          body,
          body.replace(/sha256-[A-Za-z0-9+/]{43}=/g, newHash),
        ),
      );
      const path = `${temporary}/source.nix`;
      await writeFile(path, result);
      await checked(run, 'nix-instantiate', ['--parse', path]);
    }
  }
});

test('update stages npm locks and binary hashes, preserves unrelated files, and repeats cleanly', async () => {
  const directory = `${temporary}/repo`;
  await mkdir(`${directory}/overlays`, { recursive: true });
  const files = new Set([
    ...packages.map((p) => p.file),
    ...goModules.map((name) => `overlays/${name}.nix`),
  ]);
  for (const file of files) await copyFile(file, `${directory}/${file}`);
  for (const pkg of packages.filter((p) => p.kind === 'npm')) {
    const lockDir = `overlays/npm-locks/${pkg.name}`;
    await mkdir(`${directory}/${lockDir}`, { recursive: true });
    await copyFile(
      `${lockDir}/package.json`,
      `${directory}/${lockDir}/package.json`,
    );
  }
  for (const name of goModules) {
    await mkdir(`${directory}/pkgs/${name}`, { recursive: true });
    await writeFile(`${directory}/pkgs/${name}/go.sum`, 'base\n');
  }
  try {
    process.chdir(directory);
    await checked(run, 'git', ['init', '-q']);
    await commitAll(directory, 'base');
    const base = await checked(run, 'git', ['rev-parse', 'HEAD']);
    const npmFile = 'overlays/npm-packages.nix';
    const npmSource = await readFile(npmFile, 'utf8');
    const originalSection = section(npmSource, 'pi-fff');
    await writeFile(npmFile, setVersion(npmSource, 'pi-fff', '9.9.9'));
    const binarySource = await readFile(binaryFile, 'utf8');
    await writeFile(binaryFile, setVersion(binarySource, 'pkl', '9.9.9'));
    const calls: { command: string; args: string[]; cwd?: string }[] = [];
    const mock: Run = async (command, args, cwd) => {
      calls.push({ command, args, cwd });
      if (command === 'git' && args[0] === 'clone') {
        const clone = args.at(-1);
        ok(clone, 'git clone destination');
        await mkdir(clone);
        await writeFile(
          `${clone}/package.json`,
          '{"name":"cssmodules-language-server"}',
        );
        return { code: 0, stdout: '', stderr: '' };
      }
      if (command === 'git' || command === 'nix-instantiate') {
        return run(command, args, cwd);
      }
      let stdout = newHash;
      if (command === 'nix' && args[0] === 'eval') {
        const source = await readFile(binaryFile, 'utf8');
        const result: Manifest = {};
        for (const match of source.matchAll(
          /^ {2}([\w-]+) = mkBinaryRelease/gm,
        )) {
          const body = section(source, match[1]);
          result[match[1]] = {
            version: version(source, match[1]),
            hashSource: 'prefetch',
            targets: Object.fromEntries(
              [...body.matchAll(/^ {6}"([\w-]+)" = "(sha256-[^"]+)"/gm)].map(
                (m) => [
                  m[1],
                  {
                    url: `https://example.test/${match[1]}/${m[1]}`,
                    hash: m[2],
                  },
                ],
              ),
            ),
          };
        }
        stdout = JSON.stringify(result);
      } else if (command === 'npm') {
        const json = JSON.parse(await readFile(`${cwd}/package.json`, 'utf8'));
        if (json.dependencies) {
          equal(Object.values(json.dependencies)[0], '9.9.9');
        }
        await writeFile(`${cwd}/package-lock.json`, '{"lockfileVersion":3}\n');
        stdout = '';
      } else if (command === 'nix' && args[0] === 'build') {
        return {
          code: 1,
          stdout: '',
          stderr: `hash mismatch\n got: ${newHash}`,
        };
      }
      return { code: 0, stdout, stderr: '' };
    };
    equal(await update(base, mock), 'pkl 9.9.9');
    const updated = await readFile(npmFile, 'utf8');
    equal(
      updated.replace(section(updated, 'pi-fff'), ''),
      npmSource.replace(originalSection, ''),
    );
    equal(updated.includes(`npmDepsHash = "${newHash}"`), true);
    equal(
      await readFile('overlays/npm-locks/pi-fff/package-lock.json', 'utf8'),
      '{"lockfileVersion":3}\n',
    );
    equal(
      calls.filter((c) => c.command === 'npm').map((c) => c.args),
      [
        [
          'install',
          '--package-lock-only',
          '--ignore-scripts',
          '--min-release-age=7',
          '--legacy-peer-deps',
        ],
      ],
    );
    equal(
      calls
        .find((c) => c.command === 'nix' && c.args[0] === 'run')
        ?.args.slice(0, 4),
      ['run', '--inputs-from', directory, 'nixpkgs#prefetch-npm-deps'],
    );
    const diff = await checked(run, 'git', ['diff']);
    await update(base, mock);
    equal(await checked(run, 'git', ['diff']), diff);
    await rejects(
      () =>
        update(base, (command, args, cwd) =>
          command === 'nix-prefetch-url'
            ? Promise.resolve({ code: 1, stdout: '', stderr: 'offline' })
            : mock(command, args, cwd),
        ),
      'offline',
    );
    equal(await checked(run, 'git', ['diff']), diff);
    let fetches = 0;
    await rejects(
      () =>
        verify((command, args, cwd) =>
          command === 'nix-prefetch-url' && fetches++ === 0
            ? Promise.resolve({ code: 1, stdout: '', stderr: 'offline' })
            : mock(command, args, cwd),
        ),
      'hash mismatch(es) found',
    );
    equal(
      fetches,
      (await readFile(binaryFile, 'utf8')).match(/^ {6}"[\w-]+" = "sha256-/gm)
        ?.length,
    );
    const vendorFile = 'overlays/agent-hooks.nix';
    const vendorSource = await readFile(vendorFile, 'utf8');
    equal(
      await vendorHash(vendorFile, 'agent-hooks', vendorSource, () =>
        Promise.resolve({
          code: 1,
          stdout: '',
          stderr: `hash mismatch\n got: ${newHash}`,
        }),
      ),
      newHash,
    );
    equal(await readFile(vendorFile, 'utf8'), vendorSource);
    for (const name of ['cssmodules-language-server', 'pi-fff']) {
      const pkg = packages.find((pkg) => pkg.name === name);
      ok(pkg, name);
      const source = await readFile(pkg.file, 'utf8');
      const body = section(source, name);
      await writeFile(
        pkg.file,
        source.replace(
          body,
          body.replace(/version = "[^"]+"/, 'version = "9.9.9"'),
        ),
      );
    }
    for (const name of goModules) {
      await writeFile(`pkgs/${name}/go.sum`, 'changed\n');
    }
    equal(await update(base, mock), 'pkl 9.9.9');
    const source = await readFile('overlays/source-builds.nix', 'utf8');
    equal(
      section(source, 'cssmodules-language-server').match(
        /sha256-[A-Za-z0-9+/]{43}=/g,
      ),
      [newHash, newHash],
    );
    for (const name of goModules) {
      equal(
        (await readFile(`overlays/${name}.nix`, 'utf8')).includes(
          `vendorHash = "${newHash}"`,
        ),
        true,
      );
    }
    equal(
      calls.some(
        (c) =>
          c.command === 'npm' &&
          c.cwd?.endsWith('/pi-fff') &&
          c.args.includes('--legacy-peer-deps'),
      ),
      true,
    );
    equal(
      calls
        .find((c) => c.command === 'git' && c.args[0] === 'clone')
        ?.args.slice(0, -1),
      [
        'clone',
        '--depth',
        '1',
        '--branch',
        'v9.9.9',
        'https://github.com/antonk52/cssmodules-language-server.git',
      ],
    );
    const updatedVendor = await readFile(vendorFile, 'utf8');
    await rejects(
      () =>
        vendorHash(vendorFile, 'agent-hooks', updatedVendor, () =>
          Promise.resolve({ code: 1, stdout: '', stderr: 'network failed' }),
        ),
      'expected one vendor hash mismatch',
    );
    equal(await readFile(vendorFile, 'utf8'), updatedVendor);
  } finally {
    process.chdir(root);
  }
});

test('detect prints changed packages as key=value lines and fails closed', async () => {
  const directory = `${temporary}/detect`;
  const npmFile = 'overlays/npm-packages.nix';
  const sourceFile = 'overlays/source-builds.nix';
  const goSum = 'pkgs/agent-hooks/go.sum';
  await mkdir(`${directory}/overlays`, { recursive: true });
  await mkdir(`${directory}/pkgs/agent-hooks`, { recursive: true });
  for (const file of [npmFile, sourceFile, binaryFile, goSum, 'flake.nix']) {
    await copyFile(file, `${directory}/${file}`);
  }
  await checked(run, 'git', ['init', '-q'], directory);
  await commitAll(directory, 'base');

  const detect = (base = 'HEAD') =>
    run(
      'node',
      [`${root}/scripts/update-hashes.ts`, 'detect', base],
      directory,
    );
  const expectOutput = async (lines: string[]) =>
    equal(await detect(), {
      code: 0,
      stdout: `${lines.join('\n')}\n`,
      stderr: '',
    });
  const expectFailure = async (message: string, base?: string) => {
    const result = await detect(base);
    equal([result.code, result.stdout], [1, '']);
    ok(result.stderr.includes(message), result.stderr);
  };
  const edit = async (
    file: string,
    change: (source: string) => string,
    check: () => Promise<void>,
  ) => {
    const source = await readFile(file, 'utf8');
    const changed = change(source);
    ok(changed !== source, `${file} was not changed`);
    await writeFile(`${directory}/${file}`, changed);
    await check();
    await writeFile(`${directory}/${file}`, source);
  };

  await expectOutput(['packages=']);
  await expectFailure('no-such-base', 'no-such-base');
  for (const [file, name, key] of [
    [npmFile, 'pi-fff', 'pi_fff'],
    [binaryFile, 'codex', 'codex'],
  ]) {
    await edit(
      file,
      (source) => setVersion(source, name, '9.9.9'),
      () =>
        expectOutput([
          `has_${key}=true`,
          `version_${key}=9.9.9`,
          `packages=${name} 9.9.9`,
        ]),
    );
    await edit(
      file,
      (source) => `${source}\n# touched: pi-fff codex claude-code\n`,
      () => expectOutput(['packages=']),
    );
  }
  await edit(
    'flake.nix',
    (source) => `${source}\n# touched\n`,
    () => expectOutput(['has_flake_nix=true', 'packages=']),
  );
  await edit(
    goSum,
    (source) => `${source}example.com/dep v1.0.0 h1:x=\n`,
    () => expectOutput(['has_agent_hooks=true', 'packages=agent-hooks']),
  );
  await edit(
    npmFile,
    (source) => setVersion(source, 'pi-fff', '9.9.9; rm -rf /'),
    () => expectFailure('pi-fff: invalid version'),
  );
  await edit(
    npmFile,
    (source) => {
      const body = section(source, 'pi-fff');
      return source.replace(body, body.replace(/^ +version = .*\n/m, ''));
    },
    () => expectFailure('pi-fff version: expected one match, got 0'),
  );
  await edit(
    npmFile,
    (source) => `${source}${section(source, 'pi-fff')}\n`,
    () => expectFailure('pi-fff section: expected one match, got 2'),
  );

  await rm(`${directory}/${sourceFile}`);
  await commitAll(directory, 'base without source packages');
  await copyFile(sourceFile, `${directory}/${sourceFile}`);
  const added = version(
    await readFile(sourceFile, 'utf8'),
    'cssmodules-language-server',
  );
  await expectOutput([
    'has_cssmodules_language_server=true',
    `version_cssmodules_language_server=${added}`,
    `packages=cssmodules-language-server ${added}`,
  ]);
});
