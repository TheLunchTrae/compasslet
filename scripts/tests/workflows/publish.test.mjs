import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { data, Evaluator, Lexer, Parser } from '@actions/expressions';
import { parse } from 'yaml';

const workflow = parse(readFileSync(new URL('../../../.github/workflows/publish.yml', import.meta.url), 'utf8'));
const job = workflow.jobs['release-draft'];

function drafts({ releaseCandidate = true }) {
  const tree = new Parser(new Lexer(job.if).lex().tokens, ['github', 'inputs', 'needs'], []).parse();
  const context = JSON.parse(JSON.stringify({
    github: { event_name: 'workflow_dispatch', ref: 'refs/heads/main' },
    inputs: { release_candidate: releaseCandidate },
    needs: { publish: { result: 'success' } },
  }), data.reviver);
  return new Evaluator(tree, context).evaluate().value;
}

for (const [name, options, expected] of [
  ['an uploaded release candidate from main', {}, true],
  ['a test build', { releaseCandidate: false }, false],
]) {
  test(`${name} drafts a release: ${expected}`, () => {
    assert.equal(Boolean(drafts(options)), expected);
  });
}

test('only the draft release job can write to the repository', () => {
  assert.deepEqual(workflow.permissions, { contents: 'read' });
  for (const [name, other] of Object.entries(workflow.jobs)) {
    if (name !== 'release-draft') assert.equal(other.permissions, undefined, name);
  }
});

test('a re-run of the draft job still names the build that was uploaded', () => {
  const draft = job.steps.find(step => step.run === 'python3 scripts/release_draft.py');
  assert.equal(draft.env.RELEASE_BUILD_NUMBER, '${{ needs.publish.outputs.build_number }}');
});
