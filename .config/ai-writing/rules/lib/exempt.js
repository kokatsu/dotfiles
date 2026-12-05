// Quotes and code that rules leave alone, as [start, end) offsets into the
// document. Found on the whole source rather than per Str, since markup or code
// inside a quote (「**不可欠**」) splits it across nodes. Code is blanked before
// quotes are sought, so a 」 inside code does not end a quote. Corner brackets
// and curly quotes may wrap onto the next line but not across a blank one.
const CODE = /`[^`\n]*`|<(code|pre)\b[^>]*>[\s\S]*?<\/\1>/giu;
const QUOTE =
  /「(?:[^」\n]|\n(?![ \t]*\r?\n))*」|『(?:[^』\n]|\n(?![ \t]*\r?\n))*』|“(?:[^”\n]|\n(?![ \t]*\r?\n))*”|"[^"\n]*"/gu;

const spans = (text, pattern, offset) =>
  [...text.matchAll(pattern)].map((m) => [
    offset + m.index,
    offset + m.index + m[0].length,
  ]);

const exemptRanges = (source, offset) => [
  ...spans(source, CODE, offset),
  ...spans(
    source.replace(CODE, (span) => ' '.repeat(span.length)),
    QUOTE,
    offset,
  ),
];

const isExempt = (ranges, at) =>
  ranges.some(([start, end]) => start <= at && at < end);

module.exports = { exemptRanges, isExempt };
