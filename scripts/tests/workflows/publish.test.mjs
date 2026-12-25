import assert from 'node:assert/strict';
import test from 'node:test';
import { evaluate, loadWorkflow } from './workflow.mjs';

const workflow = loadWorkflow('publish');
const job = workflow.jobs['release-draft'];

const drafts = ({ releaseCandidate = true }) =>
  evaluate(job.if, { inputs: { release_candidate: releaseCandidate } });

for (const [name, options, expected] of [
  ['an uploaded release candidate from main', {}, true],
  ['a test build', { releaseCandidate: false }, false],
]) {
  test(`${name} drafts a release: ${expected}`, () => {
    assert.equal(Boolean(drafts(options)), expected);
  });
}

for (const [ref, expected] of [
  ['refs/heads/main', true],
  ['refs/heads/feature', false],
  ['refs/tags/v1.1.0', false],
]) {
  test(`a run from ${ref} uploads a build: ${expected}`, () => {
    assert.equal(evaluate(workflow.jobs.publish.if, { github: { ref } }), expected);
  });
}

test('the listing and draft jobs run only after the upload, so only from main', () => {
  for (const name of ['metadata', 'release-draft']) {
    assert.equal(workflow.jobs[name].needs, 'publish', name);
  }
});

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
