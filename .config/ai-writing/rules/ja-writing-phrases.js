// Patterns the japanese-writing skill bans outright, plus と言えるだろう.
const RULES = [
  [
    /重要なのは|探求|まとめると|(?:他|ほか)なら(?:な|ず)/gu,
    '予告や総括の句を使わず、主張をそのまま書いてください。',
  ],
  [
    /正面から(?:扱|回収|見|向き合)/gu,
    '「正面から」を使わず、何をどう扱うかを具体的に書いてください。',
  ],
  // A kanji right after a ～的 word makes it part of a name (包括的核実験禁止条約).
  [
    /(?:不可欠|核心的|多角的|包括的|総合的)(?!\p{Script=Han})|鍵とな/gu,
    '中身のない形容を使わず、何がなぜ必要か、何を含むかを具体的に書いてください。',
  ],
  [
    /掘り下げ|深掘り|言語化/gu,
    '調べたことや書いたことを、具体的な動詞で書いてください。',
  ],
  [
    /(?:と|とも)(?:言|い)えるだろう/gu,
    '根拠を示して言い切るか、何が不確かかを具体的に書いてください。',
  ],
  [
    /あなた/gu,
    '読者を「あなた」と呼ばず、「開発者」「利用者」のような役割名で書いてください。',
  ],
  // Katakana on either side is left alone: that is mostly a name (ジョン・山田).
  [
    /(?<=[\p{Script=Han}\p{Script=Hiragana}])・(?=[\p{Script=Han}\p{Script=Hiragana}])/gu,
    '和文の並列に中黒を使わず、読点か「と」で並べてください。',
  ],
];

// Found on the whole source rather than per Str, since markup inside a quote
// (「**不可欠**」) splits it across nodes. Code is blanked before quotes are
// sought, so a 」 inside code does not end a quote. A quote may wrap onto the
// next line but not across a blank one.
const CODE = /`[^`\n]*`|<(code|pre)\b[^>]*>[\s\S]*?<\/\1>/giu;
const QUOTE =
  /「(?:[^」\n]|\n(?![ \t]*\r?\n))*」|『(?:[^』\n]|\n(?![ \t]*\r?\n))*』|“(?:[^”\n]|\n(?![ \t]*\r?\n))*”|"[^"\n]*"/gu;

const spans = (text, pattern, offset) =>
  [...text.matchAll(pattern)].map((m) => [
    offset + m.index,
    offset + m.index + m[0].length,
  ]);

module.exports = (context) => {
  let exempt = [];
  return {
    [context.Syntax.Document](node) {
      const source = context.getSource(node);
      const code = spans(source, CODE, 0);
      const blanked = source.replace(CODE, (span) => ' '.repeat(span.length));
      exempt = [...code, ...spans(blanked, QUOTE, 0)].map(([start, end]) => [
        node.range[0] + start,
        node.range[0] + end,
      ]);
    },
    [context.Syntax.Str](node) {
      const text = context.getSource(node);
      for (const [pattern, message] of RULES) {
        for (const match of text.matchAll(pattern)) {
          const at = node.range[0] + match.index;
          if (exempt.some(([start, end]) => start <= at && at < end)) continue;
          context.report(
            node,
            new context.RuleError(message, { index: match.index }),
          );
        }
      }
    },
  };
};
