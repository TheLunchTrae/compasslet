import assert from 'node:assert/strict';
import test from 'node:test';
import { evaluate, loadWorkflow } from './workflow.mjs';

const workflow = loadWorkflow('wiki');

function publishes(eventName, ref) {
  if (!Object.hasOwn(workflow.on, eventName)) return false;
  const branches = workflow.on[eventName]?.branches;
  if (branches && !branches.includes(ref.replace('refs/heads/', ''))) return false;
  return evaluate(workflow.jobs.sync.if, { github: { event_name: eventName, ref } });
}

for (const [eventName, ref, expected] of [
  ['push', 'refs/heads/main', true],
  ['workflow_dispatch', 'refs/heads/main', true],
  ['push', 'refs/heads/feature', false],
  ['workflow_dispatch', 'refs/heads/feature', false],
  ['workflow_dispatch', 'refs/tags/v1.0', false],
  ['pull_request', 'refs/pull/1/merge', false],
]) {
  test(`${eventName} on ${ref} publishes the wiki: ${expected}`, () => {
    assert.equal(publishes(eventName, ref), expected);
  });
}

test('every run publishes the newest main, not the commit that started it', () => {
  const checkout = workflow.jobs.sync.steps.find(step => step.uses?.startsWith('actions/checkout@'));
  assert.equal(checkout.with.ref, 'main');
});
