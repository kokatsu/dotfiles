// Claude Code memory files are kept in English whatever the conversation
// language. Quotes and code are left out, so a memory can still record what the
// user said (「推奨どおり進めて」). Text nodes are summed per source line, so
// markup does not split a line, and each line is reported on its own, since
// the hook keeps only the findings on lines an Edit added.
const { exemptRanges, isExempt } = require('./lib/exempt');

const MEMORY = /\/claude\/projects\/[^/]+\/memory\/[^/]+\.md$/;
const JAPANESE = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]/u;

module.exports = (context) => {
  let exempt = [];
  let lines = new Map();
  const active = () => MEMORY.test(context.getFilePath() ?? '');
  return {
    [context.Syntax.Document](node) {
      if (!active()) return;
      exempt = exemptRanges(context.getSource(node), node.range[0]);
      lines = new Map();
    },
    [context.Syntax.Str](node) {
      if (!active()) return;
      let offset = 0;
      context
        .getSource(node)
        .split('\n')
        .forEach((part, k) => {
          // UTF-16 units, to line up with the offsets exemptRanges returns.
          const kept = part
            .split('')
            .map((ch, i) =>
              isExempt(exempt, node.range[0] + offset + i) ? ' ' : ch,
            )
            .join('');
          const line = node.loc.start.line + k;
          if (!lines.has(line)) lines.set(line, []);
          lines.get(line).push({ node, offset, kept });
          offset += part.length + 1;
        });
    },
    [`${context.Syntax.Document}:exit`]() {
      if (!active()) return;
      for (const segments of lines.values()) {
        const text = segments.map((s) => s.kept).join(' ');
        const japanese = text.match(new RegExp(JAPANESE, 'gu'))?.length ?? 0;
        const english = text.match(/\b[A-Za-z]{2,}\b/g)?.length ?? 0;
        if (japanese <= english) continue;
        const first = segments.find((s) => JAPANESE.test(s.kept));
        context.report(
          first.node,
          new context.RuleError(
            'Write memory files in English, whatever the conversation language.',
            { index: first.offset + first.kept.search(JAPANESE) },
          ),
        );
      }
    },
  };
};
