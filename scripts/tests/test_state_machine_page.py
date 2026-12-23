"""The State Machines wiki page cites code that exists, and tracks each failure state as an issue."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGE = ROOT / 'wiki/Developer-State-Machines.md'
SWIFT_DIRECTORIES = ('App', 'Shared', 'CompassActivity', 'Sources', 'AppTests', 'Tests')
ISSUE = r'\[#(?P<issue>\d+)\]\(https://github\.com/TheLunchTrae/compasslet/issues/(?P=issue)\)'
PULL_REQUEST = (r'\[#(?P<pull>\d+)\]'
                r'\(https://github\.com/TheLunchTrae/compasslet/pull/(?P=pull)\)')
# A symbol, a member path, or a call with its argument labels, such as `wait(until:)`.
SYMBOL = re.compile(r'[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*(?:\((?:\w+:)*\))?')
# Platform API the page names, which this repository's code doesn't declare.
PLATFORM_SYMBOLS = frozenset(('carWindow',))


# String literals, which are kept, and comments, which are dropped.
STRING_OR_COMMENT = re.compile(r'"""(?:[^\\]|\\.)*?"""|"(?:[^"\\\n]|\\.)*"|/\*.*?\*/|//[^\n]*',
                               re.DOTALL)


def swift_code():
    """The Swift code, leaving out comments. A `//` inside a string, as in a URL, isn't one."""
    return '\n'.join(
        STRING_OR_COMMENT.sub(lambda match: '' if match.group().startswith('/') else match.group(),
                              path.read_text())
        for directory in SWIFT_DIRECTORIES for path in (ROOT / directory).rglob('*.swift'))


def failure_lists(text):
    """The open and fixed failure state entries listed before the Overview."""
    introduction = text.split('\n## Overview', 1)[0]
    open_part, _, fixed_part = introduction.partition('\nThese are fixed:')
    entries = lambda part: re.findall(r'^- (.+(?:\n  .+)*)', part, flags=re.MULTILINE)
    return entries(open_part), entries(fixed_part)


class StateMachinePageTests(unittest.TestCase):
    text = PAGE.read_text()

    def test_code_references_are_pinned_to_one_commit(self):
        refs = set(re.findall(r'compasslet/(?:tree|blob)/([^/\s)#]+)', self.text))
        self.assertEqual(len(refs), 1,
                         'Re-pin every reference to one main commit, or keep the current pin')
        self.assertRegex(refs.pop(), r'^[0-9a-f]{7,40}$', 'Link code at a commit, not a branch')

    def test_cited_files_exist(self):
        paths = set(re.findall(r'\b((?:App|Shared|CompassActivity|Sources|Tests|AppTests|scripts)/'
                               r'[\w+./-]+\.(?:swift|py|m|yml))', self.text))
        names = set(re.findall(r'`(\w+(?:\+\w+)?\.swift)`', self.text))
        swift_files = {path.name for directory in SWIFT_DIRECTORIES
                       for path in (ROOT / directory).rglob('*.swift')}
        self.assertTrue(paths)
        for path in sorted(paths):
            with self.subTest(path=path):
                self.assertTrue((ROOT / path).is_file(), path + ' no longer exists')
        for name in sorted(names):
            with self.subTest(file=name):
                self.assertIn(name, swift_files)

    def test_cited_symbols_exist(self):
        code = swift_code()
        identifiers = set(re.findall(r'[A-Za-z_]\w*', code)) | PLATFORM_SYMBOLS
        # Diagram states are named on the page, not in code.
        diagrams = '\n'.join(re.findall(r'```mermaid\n(.*?)```', self.text, flags=re.DOTALL))
        states = set(re.findall(r'[A-Za-z_]\w*', diagrams))
        checked = 0
        for token in sorted(set(re.findall(r'`([^`\n]+)`', self.text))):
            if not SYMBOL.fullmatch(token) or token.endswith('.swift'):
                continue
            path, _, labels = token.partition('(')
            parts = path.split('.') + [label for label in labels.rstrip(')').split(':') if label]
            # A lone lowercase word, such as `waiting`, may be a state rather than a symbol; a
            # call or a camel-case name, such as `beginDrive`, is code.
            if len(parts) == 1 and not labels and parts[0] == parts[0].lower():
                continue
            checked += 1
            missing = [part for part in parts if part not in identifiers]
            if len(parts) == 1 and missing and parts[0][0].isupper():
                missing = [part for part in missing if part not in states]
            if ':' in labels and not missing:
                # A call's first argument label follows its name where it's declared.
                name, label = path.split('.')[-1], labels.split(':')[0]
                if not re.search(rf'\b{name}\(\s*{label}\b', code):
                    missing = [f'{name}({label}:']
            with self.subTest(symbol=token):
                self.assertFalse(missing, 'Name code that exists, by file and symbol')
        self.assertGreater(checked, 150)

    def test_failure_states_link_their_issue_and_fix(self):
        open_entries, fixed_entries = failure_lists(self.text)
        machines = self.text.split('\n## Overview', 1)[1]
        for entry in open_entries:
            issue = re.match(ISSUE, entry)
            with self.subTest(entry=entry[:60]):
                self.assertTrue(issue, 'Start each open failure state with its issue link')
                self.assertIn('/issues/' + issue.group('issue'), machines,
                              'List an open failure state under its machine too')
        self.assertTrue(fixed_entries)
        for entry in fixed_entries:
            with self.subTest(entry=entry[:60]):
                self.assertRegex(entry, '^' + ISSUE + r', fixed by\s+' + PULL_REQUEST,
                                 'Mark a fixed failure state with the pull request that fixed it')


if __name__ == '__main__':
    unittest.main()
