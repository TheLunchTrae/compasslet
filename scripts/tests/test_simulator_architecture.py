import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]

class SimulatorArchitectureTests(unittest.TestCase):
    def test_ios_entrypoint_passes_test_options_before_the_action(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            devices = {'devices': {
                'com.apple.CoreSimulator.SimRuntime.iOS-27-0': [{'udid': 'phone', 'name': 'iPhone', 'isAvailable': True}]}}
            (root / 'xcrun').write_text('#!/usr/bin/env python3\nimport sys, json\nif sys.argv[1:3] == ["simctl", "list"]: print(' + repr(json.dumps(devices)) + ')\n')
            (root / 'xcodebuild').write_text('#!/usr/bin/env python3\nimport json, sys\nfrom pathlib import Path\nPath("arguments.json").write_text(json.dumps(sys.argv[1:]))\nsys.exit(7)\n')
            for executable in ('xcrun', 'xcodebuild'):
                (root / executable).chmod(0o755)
            result = subprocess.run(['bash', str(SCRIPTS / 'test-ios'), '-test-iterations', '20', '-run-tests-until-failure'],
                                    cwd=root, env={**os.environ, 'PATH': directory + ':' + os.environ['PATH']},
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 7, result.stderr)
            arguments = json.loads((root / 'arguments.json').read_text())
            self.assertIn('platform=iOS Simulator,id=phone', arguments)
            self.assertIn('EXCLUDED_ARCHS=x86_64', arguments)
            action = arguments.index('test')
            self.assertEqual(arguments[action - 3:action + 1],
                             ['-test-iterations', '20', '-run-tests-until-failure', 'test'])
