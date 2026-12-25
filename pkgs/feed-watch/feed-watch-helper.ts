#!/usr/bin/env node
// feed-watch-helper.ts — 取得したフィードを status JSON に反映する
//
// node は起動だけで重いので、フィードごとには起動せず、全件を 1 回で処理する。
//
//   stdin:  NUL 区切りで status JSON、OPML の JSON 配列、
//           続けて 1 フィードあたり name/type/url/category/content
//   stdout: 更新後の status JSON
//
// content は、type が github なら 1 行 1 件の SHA、feed なら yq が出力した JSON。
// 改行を含むので区切りは NUL になる。シェル変数は NUL を保持できないため、
// 呼び出し側は一時ファイルへ書き足してから渡す。

import process from 'node:process';
import { text } from 'node:stream/consumers';
import { feedIds } from './feed-entries.ts';
import type { OpmlFeed } from './feed-opml.ts';

interface Feed {
  last_seen_id?: string;
  unread_count?: number;
  type?: string;
  url?: string;
  category?: string;
}

interface Status {
  feeds: Record<string, Feed>;
  [key: string]: unknown;
}

interface Update {
  name: string;
  type: string;
  url: string;
  category: string;
  content: string;
}

const UPDATE_FIELDS = 5;

// jq の `// ""` と `-r` に対応する。null と false は空文字になる。
function str(value: unknown): string {
  return value === null || value === undefined || value === false
    ? ''
    : String(value);
}

// エントリの ID を新しい順に返す。
function readIds(update: Update): string[] {
  return update.type === 'github'
    ? update.content.split('\n').filter(Boolean)
    : feedIds(update.content);
}

function updateFeed(status: Status, update: Update, ids: string[]): void {
  const existing = status.feeds[update.name];

  if (ids.length === 0) {
    // ID が 1 つも取れなかったフィードは、既存エントリの category だけ追随させる
    if (existing) existing.category = update.category;
    return;
  }

  const latestId = ids[0];
  const prevId = str(existing?.last_seen_id);

  if (prevId === '') {
    // 初回: 未読 0 で最新 ID を記録
    status.feeds[update.name] = {
      last_seen_id: latestId,
      unread_count: 0,
      type: update.type,
      url: update.url,
      category: update.category,
    };
    return;
  }

  if (prevId === latestId) {
    existing.url = update.url;
    existing.category = update.category;
    return;
  }

  // 前回の先頭 ID までを新規として数える。その ID が一覧から落ちていれば全件が
  // 新規になる
  let newCount = 0;
  for (const id of ids) {
    if (id === prevId) break;
    newCount += 1;
  }

  status.feeds[update.name] = {
    last_seen_id: latestId,
    unread_count: (Number(existing?.unread_count) || 0) + newCount,
    type: update.type,
    url: update.url,
    category: update.category,
  };
}

// prune の基準は「OPML に書かれている名前」。取得に失敗したフィードも OPML には
// 残っているので、一時的なネットワーク障害でエントリを失わない
function applyCheckResults(input: string): string {
  const fields = input.split('\0');
  if (
    fields.length < 3 ||
    fields[fields.length - 1] !== '' ||
    (fields.length - 3) % UPDATE_FIELDS !== 0
  ) {
    throw new Error(`malformed input: ${fields.length} NUL-separated fields`);
  }

  const status = JSON.parse(fields[0]) as Status;
  const entries = JSON.parse(fields[1]) as OpmlFeed[];
  const names = new Set(entries.map((entry) => entry.name));

  let applied = 0;
  for (let i = 2; i + UPDATE_FIELDS <= fields.length - 1; i += UPDATE_FIELDS) {
    const [name, type, url, category, content] = fields.slice(
      i,
      i + UPDATE_FIELDS,
    );
    const update = { name, type, url, category, content };
    let ids: string[];
    try {
      ids = readIds(update);
    } catch {
      console.error(`Failed to fetch feed: ${name}`);
      continue;
    }
    updateFeed(status, update, ids);
    applied += 1;
  }
  if (applied === 0) {
    throw new Error('All feed fetches failed; keeping the previous status');
  }

  // OPML から消えたフィードのエントリを落とす。残しておくと、未読を抱えたまま
  // 設定から外れたフィードがステータスバーに出続ける
  for (const name of Object.keys(status.feeds)) {
    if (!names.has(name)) delete status.feeds[name];
  }

  status.last_updated = Math.floor(Date.now() / 1000);
  return JSON.stringify(status, null, 2);
}

try {
  console.log(applyCheckResults(await text(process.stdin)));
} catch (error) {
  // 壊れた入力でスタックトレースを吐かない。呼び出し元には非ゼロ終了で足りる。
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
