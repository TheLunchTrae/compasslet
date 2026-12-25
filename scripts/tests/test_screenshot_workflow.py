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


class ScreenshotWorkflowTests(unittest.TestCase):
    def choose_ref(self, event, ref='', head=''):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'output'
            output.touch()
            result = subprocess.run(
                ['bash', '-e', '-c', shell_step('Choose what to check out')],
                env=dict(os.environ, EVENT_NAME=event, REF_INPUT=ref,
                         PR_HEAD_SHA=head, GITHUB_OUTPUT=str(output)),
                capture_output=True, text=True)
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
            result = subprocess.run(
                ['bash', '-e', '-c', shell_step('Report the captured source')], cwd=ROOT,
                env=dict(os.environ, GITHUB_STEP_SUMMARY=str(summary), GITHUB_OUTPUT=str(output)),
                capture_output=True, text=True)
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
            result = subprocess.run(
                ['bash', '-e', '-c', shell_step(step)],
                env=dict(os.environ, PATH=str(bin_directory) + os.pathsep + os.environ['PATH'],
                         RECORD=str(record), RUNNER_TEMP=directory, GITHUB_OUTPUT=str(output),
                         **environment),
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return record.read_text().splitlines()[1:]

    def capture_arguments(self, capture_set, device='largest'):
        return self.recorded_arguments(
            'Capture the screens', CAPTURE_SET=capture_set, DEVICE=device, APPEARANCES='dark',
            SCREEN_FILTER='tour; exit 3', MAX_PARTS='3')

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

    def step_output(self, step, **environment):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'output'
            output.touch()
            result = subprocess.run(['bash', '-e', '-c', shell_step(step)],
                                    env=dict(os.environ, GITHUB_OUTPUT=str(output), **environment),
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return output.read_text()

    def test_the_capture_matrix_names_only_each_request_and_each_job_finds_its_label(self):
        devices = json.dumps([{'devices': 'largest', 'label': 'largest'},
                              {'devices': 'iPhone Duo', 'label': 'iphone-duo'}])
        output = self.step_output('Make the capture matrix', DEVICES=devices)
        self.assertEqual(output, 'matrix=' + json.dumps([{'devices': 'largest'},
                                                         {'devices': 'iPhone Duo'}]) + '\n')
        for device, label in (('largest', 'largest'), ('iPhone Duo', 'iphone-duo')):
            with self.subTest(device=device):
                output = self.step_output("Look up the simulator's file label",
                                          DEVICES=devices, DEVICE=device)
                self.assertEqual(output, 'label=' + label + '\n')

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
            output = root / 'output'
            output.touch()
            result = subprocess.run(
                ['bash', '-e', '-c', shell_step('Combine the simulators\' captures')],
                env=dict(os.environ, RUNNER_TEMP=directory, DEVICES=json.dumps(devices),
                         GITHUB_OUTPUT=str(output)),
                capture_output=True, text=True)
            collected = root / 'screenshots'
            if result.returncode != 0:
                return result, None, None, output.read_text()
            images = sorted(path.name for path in collected.iterdir())
            return (result, json.loads((collected / 'screenshots.json').read_text()), images,
                    output.read_text())

    def test_collect_joins_each_simulators_images_and_manifest_in_listed_order(self):
        devices = [{'devices': 'smallest', 'label': 'smallest'},
                   {'devices': 'largest', 'label': 'largest'}]
        result, manifest, images, output = self.collect(devices, {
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
        self.assertEqual(output, 'missing=\n')

    def test_collect_keeps_what_it_has_and_names_a_simulator_that_captured_nothing(self):
        devices = [{'devices': 'iPhone 17', 'label': 'iphone-17'},
                   {'devices': 'iPhone Duo', 'label': 'iphone-duo'}]
        result, manifest, images, output = self.collect(devices, {
            'iphone-17': {'iphone-17-light-compass.png': 'x',
                          'screenshots.json': json.dumps([{'file': 'iphone-17-light-compass.png'}])},
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(manifest), 1)
        self.assertIn('iphone-17-light-compass.png', images)
        self.assertIn('Nothing was captured on iPhone Duo', result.stdout)
        # A later step fails the run once these images are uploaded.
        self.assertEqual(output, 'missing=iPhone Duo\n')

    def test_collect_uploads_nothing_when_no_simulator_captured_anything(self):
        devices = [{'devices': 'largest', 'label': 'largest'},
                   {'devices': 'smallest', 'label': 'smallest'}]
        for parts in ({}, {'largest': {'screenshots.json': '[]'},
                           'smallest': {'screenshots.json': '[]'}}):
            with self.subTest(parts=parts):
                result, manifest, _, _ = self.collect(devices, parts)
                self.assertNotEqual(result.returncode, 0)
                self.assertIsNone(manifest)

    def test_a_simulator_whose_capture_saved_nothing_counts_as_missing(self):
        devices = [{'devices': 'largest', 'label': 'largest'},
                   {'devices': 'smallest', 'label': 'smallest'}]
        result, manifest, _, output = self.collect(devices, {
            'largest': {'largest-light-compass.png': 'L',
                        'screenshots.json': json.dumps([{'file': 'largest-light-compass.png'}])},
            'smallest': {'screenshots.json': '[]'}})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(manifest), 1)
        self.assertEqual(output, 'missing=smallest\n')

    def test_each_capture_starts_with_an_empty_list_in_its_own_folder(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                ['bash', '-e', '-c', shell_step('Start an empty capture')],
                env=dict(os.environ, RUNNER_TEMP=directory, LABEL='iphone-17'),
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            listed = Path(directory) / 'capture/iphone-17/screenshots.json'
            self.assertEqual(json.loads(listed.read_text()), [])

    def test_each_capture_saves_into_its_simulators_own_folder(self):
        for capture_set in ('', 'listing'):
            with self.subTest(capture_set=capture_set):
                arguments = self.recorded_arguments(
                    'Capture the screens', CAPTURE_SET=capture_set, DEVICE='iPhone 17',
                    LABEL='iphone-17', APPEARANCES='dark', SCREEN_FILTER='', MAX_PARTS='9')
                output = arguments[arguments.index('--output') + 1]
                self.assertTrue(output.endswith('/capture/iphone-17'), output)

if __name__ == '__main__':
    unittest.main()
