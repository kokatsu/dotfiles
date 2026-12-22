import { execFileSync } from 'node:child_process';
import { copyFile, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { baseSource, checked, run } from './hash-update-lib.ts';

function rootInputHashes(source: string) {
  const lock = JSON.parse(source) as {
    root: string;
    nodes: Record<
      string,
      { inputs?: Record<string, string>; locked?: { narHash: string } }
    >;
  };
  const inputs = lock.nodes[lock.root].inputs;
  const hash = (name: string) =>
    inputs?.[name] ? lock.nodes[inputs[name]].locked?.narHash : undefined;
  return { zeno: hash('zeno-zsh'), nixpkgs: hash('nixpkgs') };
}

async function update(base: string): Promise<boolean> {
  const lock = rootInputHashes(await readFile('flake.lock', 'utf8'));
  if (!lock.zeno || !lock.nixpkgs) throw new Error('missing root input hash');
  const previousLock =
    base === '--all' ? undefined : await baseSource(base, 'flake.lock', run);
  const previous = previousLock ? rootInputHashes(previousLock) : undefined;
  const inputChanged = previous?.zeno !== lock.zeno;
  if (!inputChanged && previous?.nixpkgs === lock.nixpkgs) {
    const changed = await checked(run, 'git', [
      'diff',
      '--name-only',
      base,
      '--',
      'overlays/deno/zeno',
      'scripts/fetch-deno-deps.ts',
    ]);
    if (!changed) return false;
  }

  const values = JSON.parse(
    await checked(run, 'nix', [
      'eval',
      '--impure',
      '--json',
      '--expr',
      'let f = builtins.getFlake ("git+file://" + toString ./.); in { source = f.inputs.zeno-zsh.outPath; deno = (builtins.getAttr builtins.currentSystem f.inputs.nixpkgs.legacyPackages).deno.outPath; }',
    ]),
  );
  const temporary = await mkdtemp(join(tmpdir(), 'deno-deps-update-'));
  try {
    const source = join(temporary, 'source');
    const destination = join(temporary, 'deps');
    await checked(run, 'cp', ['-R', values.source, source]);
    await checked(run, 'chmod', ['-R', 'u+w', source]);
    const lockfile = 'overlays/deno/zeno/deno.lock';
    if (!inputChanged) await copyFile(lockfile, join(source, 'deno.lock'));
    execFileSync(
      join(values.deno, 'bin/deno'),
      [
        'run',
        '--no-config',
        '--no-lock',
        '--allow-all',
        resolve('scripts/fetch-deno-deps.ts'),
        resolve('overlays/deno/zeno/manifest.json'),
        destination,
      ],
      {
        cwd: source,
        env: {
          ...process.env,
          DENO_DIR: join(temporary, 'cache'),
          DENO_DEPS_FROZEN: inputChanged ? '0' : '1',
        },
        stdio: 'inherit',
      },
    );

    const hash = await checked(run, 'nix', ['hash', 'path', destination]);
    const file = 'overlays/zeno.nix';
    const overlay = await readFile(file, 'utf8');
    const matches = [...overlay.matchAll(/denoDepsHash = "sha256-[^"]+";/g)];
    if (matches.length !== 1)
      throw new Error(`${file}: expected one dependency hash`);
    await copyFile(join(destination, 'deno.lock'), lockfile);
    await writeFile(
      file,
      overlay.replace(matches[0][0], `denoDepsHash = "${hash}";`),
    );
    return true;
  } finally {
    await rm(temporary, { recursive: true, force: true });
  }
}

const [base] = process.argv.slice(2);
if (!base) throw new Error('usage: update-deno-deps.ts <base-ref|--all>');
console.log(`changed=${(await update(base)) ? 'zeno' : ''}`);
