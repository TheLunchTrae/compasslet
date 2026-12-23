"""The app spells out its GitHub address once, in SourceRepository, and builds other links from it."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE_DIRECTORIES = ('App', 'CompassActivity', 'Shared', 'Sources')
HOME = 'Sources/CompassCore/SourceRepository.swift'

# The repository's address; comments that link an issue are fine.
ADDRESS = re.compile(r'github\.com/TheLunchTrae/compasslet\b', re.IGNORECASE)
# String literals, which are kept, and comments, which are dropped.
STRING_OR_COMMENT = re.compile(r'"""(?:[^\\]|\\.)*?"""|"(?:[^"\\\n]|\\.)*"|/\*.*?\*/|//[^\n]*',
                               re.DOTALL)


def code(source):
    """Swift source without its comments, keeping lines in place. A `//` inside a string, as in
    a URL, isn't a comment."""
    return STRING_OR_COMMENT.sub(
        lambda match: '\n' * match.group().count('\n') if match.group().startswith('/')
        else match.group(), source)


class SourceRepositoryTests(unittest.TestCase):
    def test_only_source_repository_spells_out_the_address(self):
        for directory in SOURCE_DIRECTORIES:
            for path in sorted((ROOT / directory).rglob('*.swift')):
                name = path.relative_to(ROOT).as_posix()
                if name == HOME:
                    continue
                source = code(path.read_text())
                lines = [source.count('\n', 0, match.start()) + 1
                         for match in ADDRESS.finditer(source)]
                with self.subTest(file=name):
                    self.assertEqual(lines, [],
                                     f'Build GitHub links from SourceRepository in {HOME} instead')

    def test_source_repository_spells_out_the_address(self):
        self.assertRegex(code((ROOT / HOME).read_text()), ADDRESS)

    def test_reads_strings_and_comments(self):
        source = '\n'.join((
            '// https://github.com/TheLunchTrae/compasslet/issues/1',
            '/* github.com/TheLunchTrae/compasslet */ let a = 1',
            'let b = "https://github.com/TheLunchTrae/compasslet" // a link',
            'let c = """', '  https://github.com/TheLunchTrae/compasslet', '  """'))
        self.assertEqual(len(ADDRESS.findall(code(source))), 2)


if __name__ == '__main__':
    unittest.main()
