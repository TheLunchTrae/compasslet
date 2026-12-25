"""scripts/check runs the same commands as the Check workflow, so a local pass predicts CI."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# Steps that only make sense on a CI runner.
CI_ONLY = (
    'git config --global --add safe.directory "$GITHUB_WORKSPACE"',
    'python3 scripts/ci-scope',
)


def workflow_commands():
    workflow = (ROOT / '.github/workflows/check.yml').read_text()
    commands = re.findall(r'^ *(?:- )?run: (?!\|$)(.+)$', workflow, re.MULTILINE)
    for _, block in re.findall(r'^( *)(?:- )?run: \|\n((?:\1  .*\n|\n)+)', workflow, re.MULTILINE):
        commands += [line.strip() for line in block.splitlines() if line.strip()]
    return commands


def normalized(command):
    return re.sub(r' -v$', '', command)


class CheckScriptTests(unittest.TestCase):
    def test_runs_every_command_of_the_check_workflow(self):
        script = (ROOT / 'scripts/check').read_text()
        commands = [command for command in workflow_commands() if command not in CI_ONLY]
        self.assertTrue(commands)
        for command in commands:
            with self.subTest(command=command):
                self.assertIn('step ' + normalized(command) + '\n', script)


if __name__ == '__main__':
    unittest.main()
