import type { PromptDecoration, Register } from 'claude-code';

const FLAMINGO = 'claudeShimmer';

const run = (text: string, start: number, end: number): PromptDecoration[] => {
  if (end <= start) return [];
  const marks: PromptDecoration[] = [{ start, end, backgroundColor: FLAMINGO }];
  // A newline has no cell to color, so it gets a display-only marker.
  for (let i = start; i < end; i++) {
    if (text[i] === '\n') {
      marks.push({
        start: i,
        end: i,
        virtualText: '↵',
        color: 'inverseText',
        backgroundColor: FLAMINGO,
      });
    }
  }
  return marks;
};

export const edgeWhitespace = (text: string): PromptDecoration[] => {
  const lead = text.length - text.trimStart().length;
  if (lead === text.length) return run(text, 0, lead);
  return [
    ...run(text, 0, lead),
    ...run(text, text.trimEnd().length, text.length),
  ];
};

export const register: Register = (on) => {
  on('prompt.edit', async (_$, e, next) => {
    const r = await next(e);
    return {
      ...r,
      decorations: [...(r.decorations ?? []), ...edgeWhitespace(r.text)],
    };
  });

  on('prompt.change', async ($, e, next) => {
    const r = await next(e);
    await $.prompt.paint({ text: e.text, decorations: edgeWhitespace(e.text) });
    return r;
  });
};
