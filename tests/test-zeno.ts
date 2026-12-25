const [plugin] = Deno.args;
if (!plugin) throw new Error('usage: test-zeno.ts <plugin-directory>');
const temporary = await Deno.makeTempDir({ prefix: 'zeno-test-' });
await Deno.mkdir(`${temporary}/config/zeno`, { recursive: true });
await Deno.writeTextFile(
  `${temporary}/config/zeno/config.ts`,
  'import { defineConfig } from "jsr:@yuki-yano/zeno@^0.4.1";\nexport default defineConfig(() => ({ snippets: [{ name: "Nix", keyword: "np", snippet: "nix-preview" }], history: { fzfOptions: ["--prompt=\'two words\'"] } }));\n',
);
const socketPath = `${temporary}/zeno.sock`;
const env = {
  HOME: temporary,
  XDG_CONFIG_HOME: `${temporary}/config`,
  XDG_DATA_HOME: `${temporary}/data`,
  XDG_CACHE_HOME: `${temporary}/cache`,
  XDG_STATE_HOME: `${temporary}/state`,
  DENO_DIR: `${temporary}/deno-cache`,
  ZENO_HOME: `${temporary}/config/zeno`,
  ZENO_ROOT: plugin,
  ZENO_SOCK: socketPath,
  ZENO_DISABLE_AUTOMATIC_WORKSPACE_LOOKUP: '1',
};
let server: Deno.ChildProcess | undefined;
let exited = false;
let status: Promise<Deno.CommandStatus> | undefined;

try {
  const cli = await new Deno.Command(`${plugin}/bin/zeno`, {
    args: ['--zeno-mode', 'snippet-list'],
    env,
    stdout: 'piped',
    stderr: 'piped',
  }).output();
  if (
    !cli.success ||
    !new TextDecoder().decode(cli.stdout).includes('nix-preview')
  ) {
    throw new Error(
      `Zeno snippet failed: ${new TextDecoder().decode(cli.stderr)}`,
    );
  }
  server = new Deno.Command(`${plugin}/bin/zeno-server`, {
    env,
    stdout: 'inherit',
    stderr: 'inherit',
  }).spawn();
  status = server.status.then((result) => {
    exited = true;
    return result;
  });
  // The socket file appears at bind(), before listen(), so poll connect() instead of stat().
  let connection: Deno.UnixConn | undefined;
  for (let attempt = 0; attempt < 400 && !exited; attempt++) {
    connection = await Deno.connect({ transport: 'unix', path: socketPath })
      .catch(() => undefined);
    if (connection) break;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  if (!connection) throw new Error('Zeno socket did not start');
  await connection.write(
    new TextEncoder().encode(
      JSON.stringify({ args: ['--zeno-mode', 'snippet-list'] }),
    ),
  );
  await connection.closeWrite();
  let response = '';
  const buffer = new Uint8Array(4096);
  while (true) {
    const count = await connection.read(buffer);
    if (count === null) break;
    response += new TextDecoder().decode(buffer.subarray(0, count));
  }
  connection.close();
  if (!response.includes('nix-preview')) {
    throw new Error('Zeno socket snippet failed');
  }
  // fzf shows and returns single lines, so line breaks and tabs have to survive the trip.
  const command = 'for word in one two; do\n\techo "$word"\ndone';
  const history = await new Deno.Command('zsh', {
    args: [
      '-dfc',
      `fpath=($ZENO_ROOT/shells/zsh/{functions,widgets} $fpath)
      autoload -Uz zeno zeno-enable-sock zeno-call-client-and-fallback zeno-smart-history-selection
      zle() { : }
      fzf() {
        [[ $1 == '--prompt=two words' ]] || { print -ru2 "fzf got $1"; return 2 }
        zeno-history-client history query --format smart-lines | tail -n 1
      }
      zeno-call-client-and-fallback history log --cmd "$1" >&2
      zeno-smart-history-selection
      print -rn -- "$BUFFER"
      # The hook would stop the server of this test.
      zshexit_functions=()`,
      'zsh',
      command,
    ],
    env: {
      ...env,
      ZENO_CLIENT_TIMEOUT_SECONDS: '30',
      LC_ALL: Deno.build.os === 'darwin' ? 'en_US.UTF-8' : 'C.UTF-8',
    },
    stdout: 'piped',
    stderr: 'piped',
  }).output();
  const restored = new TextDecoder().decode(history.stdout);
  if (restored !== command) {
    throw new Error(
      `Zeno history returned ${JSON.stringify(restored)}: ${
        new TextDecoder().decode(history.stderr)
      }`,
    );
  }
  const database = await new Deno.Command(Deno.execPath(), {
    args: [
      'eval',
      '--config',
      `${plugin}/deno.json`,
      '--vendor',
      '--cached-only',
      '--frozen-lockfile',
      '--node-modules-dir=manual',
      `const {createSQLiteStore} = await import(${
        JSON.stringify(`file://${plugin}/src/history/sqlite-store.ts`)
      }); const store = await createSQLiteStore({databasePath:${
        JSON.stringify(`${temporary}/history.sqlite`)
      }}); await store.close();`,
    ],
    env,
    stdout: 'piped',
    stderr: 'piped',
  }).output();
  if (!database.success) {
    throw new Error(new TextDecoder().decode(database.stderr));
  }
  console.log(
    'Zeno offline runtime: TypeScript config, CLI, socket, history and SQLite passed',
  );
} finally {
  if (server && !exited) server.kill('SIGTERM');
  if (status) await status;
  await Deno.remove(temporary, { recursive: true });
}
