import assert from 'node:assert/strict';
import test from 'node:test';
import { concurrencyOf, loadWorkflow } from './workflow.mjs';

const workflow = loadWorkflow('pages');

let runs = 0;
const concurrency = (event_name, ref) =>
  concurrencyOf(workflow)({ event_name, ref, sha: String(++runs), run_id: String(runs) });

test('a newer push to a pull request cancels its older build', () => {
  const older = concurrency('pull_request', 'refs/pull/3/merge');
  const newer = concurrency('pull_request', 'refs/pull/3/merge');
  assert.equal(newer.group, older.group);
  assert.equal(newer.cancels, true);
});

test('runs on main, which deploy, are never cancelled', () => {
  assert.equal(concurrency('push', 'refs/heads/main').cancels, false);
  assert.equal(concurrency('workflow_dispatch', 'refs/heads/main').cancels, false);
});

test('pull request builds never cancel a run on main', () => {
  assert.notEqual(concurrency('pull_request', 'refs/pull/3/merge').group, concurrency('push', 'refs/heads/main').group);
});
