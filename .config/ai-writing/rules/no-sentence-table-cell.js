// Only Markdown tables: the html plugin does not produce TableCell nodes.
const strText = (node) =>
  node.type === 'Str'
    ? node.value
    : (node.children ?? []).map(strText).join('');

module.exports = (context) => ({
  [context.Syntax.TableCell](node) {
    if (!/[。、]/u.test(strText(node))) return;
    context.report(
      node,
      new context.RuleError(
        'セルに文を入れず、行ごとに見出しを立てて内容を箇条書きにしてください。一部のセルだけの補足は表の下の文に書いてください。',
      ),
    );
  },
});
