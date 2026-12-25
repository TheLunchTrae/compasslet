"""Execute the workflow's inline shell steps without a simulator or GitHub token."""
import json
import os
import re
import runpy
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[2]
SETS = runpy.run_path(str(ROOT / 'scripts/screenshots'))['SETS']


def shell_step(name):
    workflow = (ROOT / '.github/workflows/screenshots.yml').read_text()
    step = workflow.split('      - name: ' + name + '\n', 1)[1]
    # The step ends at the next step or at the comment above it.
    step = re.split(r'\n      [-#]', step, maxsplit=1)[0]
    return textwrap.dedent(step.split('        run: |\n', 1)[1])


def run_step(name, cwd=None, **environment):
    return subprocess.run(['bash', '-e', '-c', shell_step(name)], cwd=cwd,
                          env=dict(os.environ, **environment), capture_output=True, text=True)


class ScreenshotWorkflowTests(unittest.TestCase):
    def choose_ref(self, event, ref='', head=''):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'output'
            output.touch()
            result = run_step('Choose what to check out', EVENT_NAME=event, REF_INPUT=ref,
                              PR_HEAD_SHA=head, GITHUB_OUTPUT=str(output))
            return result, output.read_text()

    def test_each_pr_capture_uses_its_immutable_event_head(self):
        for head in ('a1' * 20, 'b2' * 20):
            with self.subTest(head=head):
                result, output = self.choose_ref('pull_request', ref='main', head=head)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(output, 'ref=' + head + '\n')

    def test_missing_or_malformed_pr_head_fails_without_output(self):
        for head in ('', 'feature', 'a' * 39, 'a' * 40 + '\nref=main'):
            with self.subTest(head=head):
                result, output = self.choose_ref('pull_request', head=head)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(output, '')

    def test_manual_refs_preserve_existing_options(self):
        for ref, expected in [('', ''), ('206', 'refs/pull/206/head'),
                              ('feature/screens', 'feature/screens'), ('v1.0', 'v1.0'),
                              ('ab' * 20, 'ab' * 20)]:
            with self.subTest(ref=ref):
                result, output = self.choose_ref('workflow_dispatch', ref=ref)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(output, 'ref=' + expected + '\n')

    def test_manual_ref_cannot_inject_workflow_outputs(self):
        for ref in ('main\nref=other', 'main\rref=other'):
            with self.subTest(ref=ref):
                result, output = self.choose_ref('workflow_dispatch', ref=ref)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(output, '')

    def test_source_report_uses_actual_checked_out_commit(self):
        revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
        with tempfile.TemporaryDirectory() as directory:
            summary, output = Path(directory) / 'summary', Path(directory) / 'output'
            result = run_step('Report the captured source', cwd=ROOT,
                              GITHUB_STEP_SUMMARY=str(summary), GITHUB_OUTPUT=str(output))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(revision, result.stdout)
            self.assertIn(revision, summary.read_text())
            # The capture jobs check out this output, so they capture the commit just built.
            self.assertEqual(output.read_text(), 'revision=' + revision + '\n')

    def recorded_arguments(self, step, **environment):
        with tempfile.TemporaryDirectory() as directory:
            bin_directory = Path(directory) / 'bin'
            bin_directory.mkdir()
            record = Path(directory) / 'arguments'
            output = Path(directory) / 'output'
            output.touch()
            fake = bin_directory / 'python3'
            fake.write_text('#!/bin/bash\nprintf "%s\\n" "$@" > "$RECORD"\necho \'[]\'\n')
            fake.chmod(0o755)
            result = run_step(step, PATH=str(bin_directory) + os.pathsep + os.environ['PATH'],
                              RECORD=str(record), RUNNER_TEMP=directory,
                              GITHUB_OUTPUT=str(output), **environment)
            self.assertEqual(result.returncode, 0, result.stderr)
            return record.read_text().splitlines()[1:]

    def capture_arguments(self, capture_set, device='largest'):
        return self.recorded_arguments(
            'Capture the screens', CAPTURE_SET=capture_set, DEVICE=device, APPEARANCES='dark',
            LABEL='iphone-17', SCREEN_FILTER='tour; exit 3', MAX_PARTS='3')

    def device_arguments(self, capture_set):
        return self.recorded_arguments(
            'List the simulators to capture', CAPTURE_SET=capture_set, DEVICES='largest',
            SCREEN_FILTER='tour; exit 3')

    def test_each_set_leaves_appearances_to_the_script_and_captures_one_device(self):
        for capture_set in SETS:
            with self.subTest(capture_set=capture_set):
                arguments = self.capture_arguments(capture_set, device='iPhone 17')
                self.assertEqual(arguments[:3], ['capture', '--set', capture_set])
                self.assertEqual(arguments[arguments.index('--devices') + 1], 'iPhone 17')
                self.assertNotIn('--appearances', arguments)
                self.assertIn('--prebuilt', arguments)
                self.assertEqual(arguments[arguments.index('--filter') + 1], 'tour; exit 3')
                self.assertEqual(arguments[arguments.index('--max-parts') + 1], '3')
                self.assertRegex(arguments[arguments.index('--output') + 1], '/capture/iphone-17$')

    def test_each_set_lists_its_own_devices(self):
        for capture_set in SETS:
            with self.subTest(capture_set=capture_set):
                arguments = self.device_arguments(capture_set)
                self.assertEqual(arguments[:3], ['devices', '--set', capture_set])
                self.assertNotIn('--devices', arguments)
                self.assertEqual(arguments[arguments.index('--filter') + 1], 'tour; exit 3')

    def test_every_screen_lists_the_requested_devices(self):
        for capture_set in ('', 'every screen'):
            with self.subTest(capture_set=capture_set):
                arguments = self.device_arguments(capture_set)
                self.assertNotIn('--set', arguments)
                self.assertEqual(arguments[arguments.index('--devices') + 1], 'largest')

    def test_the_workflow_offers_every_set_the_script_has(self):
        workflow = (ROOT / '.github/workflows/screenshots.yml').read_text()
        match = re.search(r'^      set:\n(?:        .*\n)*?        options: \[(.*)\]$', workflow,
                          re.MULTILINE)
        self.assertIsNotNone(match, 'the set input has no options list')
        options = [option.strip() for option in match.group(1).split(',')]
        self.assertEqual(options[0], 'every screen')
        self.assertEqual(sorted(options[1:]), sorted(SETS))

    def test_pull_requests_and_the_default_choice_capture_every_screen(self):
        for capture_set in ('', 'every screen'):
            with self.subTest(capture_set=capture_set):
                arguments = self.capture_arguments(capture_set)
                self.assertNotIn('--set', arguments)
                self.assertIn('--prebuilt', arguments)
                self.assertEqual(arguments[arguments.index('--devices') + 1], 'largest')
                self.assertEqual(arguments[arguments.index('--appearances') + 1], 'dark')
                self.assertEqual(arguments[arguments.index('--max-parts') + 1], '3')
                self.assertRegex(arguments[arguments.index('--output') + 1], '/capture/iphone-17$')

    def collect(self, devices, parts):
        """Runs the collect step over the merged download: a folder per label and its files."""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'parts').mkdir()
            for label, files in parts.items():
                part = root / 'parts' / label
                part.mkdir(parents=True)
                for name, content in files.items():
                    (part / name).write_text(content)
            result = run_step("Combine the simulators' captures", RUNNER_TEMP=directory,
                              DEVICES=json.dumps(devices))
            collected = root / 'screenshots'
            if result.returncode != 0:
                return result, None, None
            images = sorted(path.name for path in collected.iterdir())
            return result, json.loads((collected / 'screenshots.json').read_text()), images

    def test_collect_joins_each_simulators_images_and_manifest_in_listed_order(self):
        devices = [{'devices': 'smallest', 'label': 'smallest'},
                   {'devices': 'largest', 'label': 'largest'}]
        result, manifest, images = self.collect(devices, {
            'largest': {'largest-light-compass.png': 'L',
                        'screenshots.json': json.dumps([{'file': 'largest-light-compass.png'}])},
            'smallest': {'smallest-light-compass.png': 'S',
                         'screenshots.json': json.dumps([{'file': 'smallest-light-compass.png'}])},
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([entry['file'] for entry in manifest],
                         ['smallest-light-compass.png', 'largest-light-compass.png'])
        self.assertEqual(images, ['largest-light-compass.png', 'screenshots.json',
                                  'smallest-light-compass.png'])

    def test_collect_keeps_what_it_has_and_names_a_simulator_that_captured_nothing(self):
        devices = [{'devices': 'iPhone 17', 'label': 'iphone-17'},
                   {'devices': 'iPhone Duo', 'label': 'iphone-duo'}]
        result, manifest, images = self.collect(devices, {
            'iphone-17': {'iphone-17-light-compass.png': 'x',
                          'screenshots.json': json.dumps([{'file': 'iphone-17-light-compass.png'}])},
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(manifest), 1)
        self.assertIn('iphone-17-light-compass.png', images)
        self.assertIn('Nothing was captured on iPhone Duo', result.stdout)

    def test_collect_uploads_nothing_when_no_simulator_captured_anything(self):
        devices = [{'devices': 'largest', 'label': 'largest'},
                   {'devices': 'smallest', 'label': 'smallest'}]
        for parts in ({}, {'largest': {'screenshots.json': '[]'},
                           'smallest': {'screenshots.json': '[]'}}):
            with self.subTest(parts=parts):
                result, manifest, _ = self.collect(devices, parts)
                self.assertNotEqual(result.returncode, 0)
                self.assertIsNone(manifest)

    def test_a_simulator_whose_capture_saved_nothing_counts_as_missing(self):
        devices = [{'devices': 'largest', 'label': 'largest'},
                   {'devices': 'smallest', 'label': 'smallest'}]
        result, manifest, _ = self.collect(devices, {
            'largest': {'largest-light-compass.png': 'L',
                        'screenshots.json': json.dumps([{'file': 'largest-light-compass.png'}])},
            'smallest': {'screenshots.json': '[]'}})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(manifest), 1)
        self.assertIn('Nothing was captured on smallest', result.stdout)

    def test_each_capture_starts_with_an_empty_list_in_its_own_folder(self):
        with tempfile.TemporaryDirectory() as directory:
            result = run_step('Start an empty capture', RUNNER_TEMP=directory, LABEL='iphone-17')
            self.assertEqual(result.returncode, 0, result.stderr)
            listed = Path(directory) / 'capture/iphone-17/screenshots.json'
            self.assertEqual(json.loads(listed.read_text()), [])


if __name__ == '__main__':
    unittest.main()
