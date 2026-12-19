if (typeof import.meta.main !== 'boolean') {
  throw new Error(
    `Node.js ${process.version} lacks import.meta.main. Put Node.js 24.2 or newer on PATH.`,
  );
}
