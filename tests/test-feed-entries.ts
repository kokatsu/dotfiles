import { deepStrictEqual as equal, throws } from 'node:assert/strict';
import { test } from 'node:test';
import { feedIds } from '../pkgs/feed-watch/feed-entries.ts';
import { run } from './test-feed-lib.ts';

const fixtures: [string, string, string[]][] = [
  [
    'Atom',
    '<feed><id>self</id><entry><id>a2</id></entry><entry><id>a1</id></entry></feed>',
    ['a2', 'a1'],
  ],
  [
    'default namespace',
    '<feed xmlns="http://www.w3.org/2005/Atom"><id>self</id><entry><id>a1</id></entry></feed>',
    ['a1'],
  ],
  [
    'namespace prefix',
    '<atom:feed xmlns:atom="http://www.w3.org/2005/Atom"><atom:id>self</atom:id><atom:entry><atom:id>a1</atom:id></atom:entry></atom:feed>',
    ['a1'],
  ],
  [
    'RSS CDATA',
    '<rss><channel><item><guid isPermaLink="false"><![CDATA[a&b]]></guid></item></channel></rss>',
    ['a&b'],
  ],
  [
    'entities and multiline text',
    '<rss><channel><item><guid>\n a&amp;b \n</guid></item></channel></rss>',
    ['a&b'],
  ],
  ['empty Atom', '<feed><id>self</id></feed>', []],
  ['empty RSS', '<rss><channel/></rss>', []],
  [
    'missing ID',
    '<rss><channel><item><link>https://example.com/post</link></item></channel></rss>',
    [],
  ],
];

for (const [name, xml, expected] of fixtures) {
  test(name, () => {
    const parsed = run(
      'yq',
      ['-p=xml', '-o=json', '--xml-raw-token=false', '.'],
      xml,
    );
    equal(parsed.code, 0);
    equal(feedIds(parsed.stdout), expected);
  });
}

test('truncated XML is rejected by the parser', () => {
  for (const xml of ['<feed>', '<feed><entry><id>a1</id>']) {
    const parsed = run(
      'yq',
      ['-p=xml', '-o=json', '--xml-raw-token=false', '.'],
      xml,
    );
    if (parsed.code === 0) throw new Error(`accepted truncated XML: ${xml}`);
  }
});

test('lenient XML is accepted by the parser', () => {
  for (const [xml, expected] of [
    [
      '<rss><channel><item><guid>a1</guid><description>x&nbsp;y</description></item></channel></rss>',
      ['a1'],
    ],
    ['<feed><id>self</id><entry><id>a1</id></feed>', ['a1']],
  ] as const) {
    const parsed = run(
      'yq',
      ['-p=xml', '-o=json', '--xml-raw-token=false', '.'],
      xml,
    );
    equal(parsed.code, 0);
    equal(feedIds(parsed.stdout), expected);
  }
});

test('empty or unrelated documents are rejected', () => {
  for (const json of [
    '',
    'null',
    '{}',
    '{"html":{}}',
    '{"feed":{},"rss":{}}',
  ]) {
    throws(() => feedIds(json));
  }
});
