import { expect, test } from 'claude-code/testing';
import { edgeWhitespace } from './register';

const bg = 'claudeShimmer';
const newline = (at: number) => ({
  start: at,
  end: at,
  virtualText: '↵',
  color: 'inverseText',
  backgroundColor: bg,
});

test('marks leading and trailing runs only', () => {
  expect(edgeWhitespace(' 　ab c\t ')).toEqual([
    { start: 0, end: 2, backgroundColor: bg },
    { start: 6, end: 8, backgroundColor: bg },
  ]);
  expect(edgeWhitespace('ab c')).toEqual([]);
  expect(edgeWhitespace('')).toEqual([]);
  expect(edgeWhitespace('   ')).toEqual([
    { start: 0, end: 3, backgroundColor: bg },
  ]);
});

test('edge newlines get a visible marker, inner ones do not', () => {
  expect(edgeWhitespace('\na\nb \n')).toEqual([
    { start: 0, end: 1, backgroundColor: bg },
    newline(0),
    { start: 4, end: 6, backgroundColor: bg },
    newline(5),
  ]);
});
