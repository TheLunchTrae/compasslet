import { readFileSync } from 'node:fs';
import { data, Evaluator, Lexer, Parser } from '@actions/expressions';
import { parse } from 'yaml';

export const loadWorkflow = name =>
  parse(readFileSync(new URL(`../../../.github/workflows/${name}.yml`, import.meta.url), 'utf8'));

export function evaluate(expression, contexts) {
  const tree = new Parser(new Lexer(expression).lex().tokens, Object.keys(contexts), []).parse();
  const context = JSON.parse(JSON.stringify(contexts), data.reviver);
  return new Evaluator(tree, context).evaluate().value;
}

// Fills in each ${{ }} of a workflow value, as Actions does for a concurrency setting.
const render = (value, github) =>
  String(value).replace(/\$\{\{([\s\S]*?)\}\}/g, (_, expression) => String(evaluate(expression, { github })));

export const concurrencyOf = workflow => github => ({
  group: render(workflow.concurrency.group, github),
  cancels: render(workflow.concurrency['cancel-in-progress'], github) === 'true',
});
