"""Control labels, navigation titles and section headings use title case; questions don't."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE_DIRECTORIES = ('App', 'Shared', 'CompassActivity')

# What comes before a string literal that is a visible heading, control label or title. A
# confirmation dialog's title is a question, so it stays in sentence case and isn't listed.
LABEL_PREFIXES = (
    # A button's label given as a trailing view, tried before a label given as its first argument.
    r'\bButton\((?:[^()\n]|\([^()\n]*\))*\)\s*\{\s*Text\(\s*',
    r'\b(?:Button|DisclosureGroup|Label|LabeledContent|Link|Menu|NavigationLink|Picker|Section'
    r'|Stepper|Toggle|alert|navigationTitle)\(\s*',
    r'\baccessibilityAction\(named:\s*',
    # A section's header and a control's label given as views.
    r'\b(?:header|label):\s*\{\s*(?:Text|Label)\(\s*',
    # Shortcut actions, their parameters, tips and CarPlay templates.
    r'\btitle: LocalizedStringResource \{\s*',
    r'\bvar title: Text \{\s*Text\(\s*',
    r'\b(?:short)?[tT]itle:\s*',
)
LABEL_PREFIX = re.compile(r'(?:' + '|'.join(LABEL_PREFIXES) + r')')
STRING = r'"((?:[^"\\]|\\.)*)"'
# What follows a prefix: a string or a choice between two strings.
LITERAL = re.compile(STRING)
CHOICE = re.compile(r'[\w.!]+\s*\?\s*' + STRING + r'\s*:\s*' + STRING)

# A type's `title` property or function listing a title for each case, as a menu, picker, screen
# or tour step shows it.
TITLE_PROPERTY = re.compile(
    r'^(?:[\w ]*?)(?:extension|enum|struct) ([\w.]+)[^{\n]*\{(?:(?!^\S).)*?'
    r'\n(\s*)(?:\w+ )*(?:var title: String|func title\([^)]*\) -> String) \{\s*switch [\w.]+ \{'
    r'(.*?)\n\2\}',
    re.MULTILINE | re.DOTALL)
CASE_TITLE = re.compile(r'case [^:\n]+:\s*"((?:[^"\\]|\\.)*)"')
# Types whose title is a status message, which stays in sentence case.
STATUS_TITLES = frozenset(('HeadingController.Status',))

# Articles, coordinating conjunctions and short prepositions stay lowercase unless first or last.
MINOR_WORDS = frozenset('a an the and but or nor for so yet as at by of per to via vs'.split())
# Short words that are prepositions in “Speed in Knots” but part of the verb in “Turn On”.
PARTICLES = frozenset('in on off up out down over'.split())
# Product names keep their own casing.
PRODUCT_NAMES = frozenset((
    'iPhone', 'iPad', 'iOS', 'iCloud', 'macOS', 'watchOS', 'CarPlay', 'VoiceOver', 'AirPods'))


def title_case_problems(label):
    """What breaks title case in a label. A question is a sentence, so it has none."""
    if label.rstrip('”"’').endswith('?'):
        return []
    words = [word.strip('“”"‘’()…,.:!') for word in label.split()]
    words = [word for word in words if word]
    problems = []
    for index, word in enumerate(words):
        # Product names, also possessive, numbers and units such as “km/h” keep their own form.
        if (re.sub(r"[’']s$", '', word) in PRODUCT_NAMES or not word[0].isalpha()
                or re.search(r'[\d/]', word)):
            continue
        parts = word.split('-')
        for position, part in enumerate(parts):
            if not part or not part[0].isalpha():
                continue
            edge = (index == 0 and position == 0) or (
                index == len(words) - 1 and position == len(parts) - 1)
            lower = part.lower()
            if lower in PARTICLES and not edge:
                continue
            if lower in MINOR_WORDS and not edge:
                if part != lower:
                    problems.append(f'“{part}” should be lowercase')
            elif part[0].islower():
                problems.append(f'“{part}” should start with a capital')
    return problems


def prefixed_strings(source):
    """The labels that follow a prefix, as a string or a choice of strings."""
    for prefix in LABEL_PREFIX.finditer(source):
        start = prefix.end()
        if match := LITERAL.match(source, start):
            yield match.start(1), match.group(1)
        elif match := CHOICE.match(source, start):
            yield match.start(1), match.group(1)
            yield match.start(2), match.group(2)


def labels():
    for directory in SOURCE_DIRECTORIES:
        for path in sorted((ROOT / directory).rglob('*.swift')):
            source = path.read_text()
            found = list(prefixed_strings(source))
            for match in TITLE_PROPERTY.finditer(source):
                if match.group(1) in STATUS_TITLES:
                    continue
                offset = match.start(3)
                found += [(offset + case.start(1), case.group(1))
                          for case in CASE_TITLE.finditer(match.group(3))]
            for start, text in sorted(set(found)):
                # A label built at run time, such as a count, isn't checked here.
                if '\\(' in text:
                    continue
                line = source.count('\n', 0, start) + 1
                yield f'{path.relative_to(ROOT)}:{line}', text


class TitleCaseRuleTests(unittest.TestCase):
    def test_examples_from_the_guidance(self):
        for label in ('Custom Text Size', 'Minor Ticks per Quarter', 'Keep the Dial',
                      'Show iPhone Readout', 'About Auto-Stop', 'Every 5 Seconds', 'Motion & Fitness',
                      'Turn It On', 'Turn On Location Services', 'Set Up CarPlay',
                      'Turn-by-Turn Directions', 'Allow iCloud Sync', 'Speed in km/h',
                      'Use iPhone’s Compass', 'Stop the drive?'):
            with self.subTest(label=label):
                self.assertEqual(title_case_problems(label), [])

    def test_flags_sentence_case_and_capitalized_minor_words(self):
        self.assertEqual(title_case_problems('Custom text size'),
                         ['“text” should start with a capital', '“size” should start with a capital'])
        self.assertEqual(title_case_problems('Minor Ticks Per Quarter'), ['“Per” should be lowercase'])
        self.assertEqual(title_case_problems('Auto-stop'), ['“stop” should start with a capital'])
        self.assertEqual(title_case_problems('Turn-By-Turn'), ['“By” should be lowercase'])

    def test_finds_headers_view_labels_and_title_properties(self):
        source = '\n'.join((
            'Section { } header: {', '  Text("Text size")', '}',
            'Button { } label: { Text("skip") }',
            'Button(action: finish) { Text("go back") }',
            'Button(isLast ? "done" : "next") { }',
            'Link("open settings", destination: url)',
            'var title: Text { Text("tip title") }',
            'enum Option {', '  var title: String {', '    switch self {',
            '    case .a: "Minor ticks"', '    }', '  }', '}',
            'struct Tour {', '  private func title(_ step: Step) -> String {', '    switch step {',
            '    case .a: "Welcome to the app"', '    }', '  }', '}'))
        found = [text for _, text in prefixed_strings(source)]
        found += [case.group(1) for match in TITLE_PROPERTY.finditer(source)
                  for case in CASE_TITLE.finditer(match.group(3))]
        self.assertEqual(sorted(found), [
            'Minor ticks', 'Text size', 'Welcome to the app', 'done', 'go back', 'next',
            'open settings', 'skip', 'tip title'])


class UICapitalizationTests(unittest.TestCase):
    def test_visible_labels_use_title_case(self):
        found = 0
        for location, text in labels():
            found += 1
            with self.subTest(location=location, label=text):
                self.assertEqual(title_case_problems(text), [],
                                 'Use title case for headings and control labels')
        self.assertGreater(found, 80)


if __name__ == '__main__':
    unittest.main()
