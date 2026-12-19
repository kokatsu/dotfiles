#!/usr/bin/env node
// list-flake-input-urls.ts — flake.nix のブロック形式 input を `<name> <url>` で列挙する
//
// stdin で flake 本文を受け取り、stdout へ 1 行 1 input を書く。
//
// 対象は `<name> = {` の直後に `url = "...";` が続く形だけで、
// `nixpkgs.url = "...";` のような短形式は sync-flake-inputs.sh の従来仕様どおり
// 対象外 (Renovate がタグを書き換えるのはブロック形式の input だけ)。

import { text } from 'node:stream/consumers';

const BLOCK_INPUT = /^\s+([\w-]+)\s*=\s*\{\s*\n\s+url\s*=\s*"([^"]+)"/gm;

const source = await text(process.stdin);
for (const [, name, url] of source.matchAll(BLOCK_INPUT)) {
  console.log(`${name} ${url}`);
}
