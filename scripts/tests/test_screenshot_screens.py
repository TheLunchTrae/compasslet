"""Every app screen has an entry in ScreenshotTests, so captures show it."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TYPE_OR_TITLE = re.compile(r'^(?:[\w@]+ )*(?:struct|class|extension) (\w+)|\.navigationTitle\(',
                           re.MULTILINE)


class ScreenshotScreenTests(unittest.TestCase):
    def test_every_view_with_a_navigation_title_is_in_the_screenshot_tests(self):
        rendered = (ROOT / 'AppTests/ScreenshotTests.swift').read_text()
        for path in (ROOT / 'App').rglob('*.swift'):
            view = None
            for match in TYPE_OR_TITLE.finditer(path.read_text()):
                view = match.group(1) or view
                if match.group(1) is None:
                    with self.subTest(file=path.name, view=view):
                        self.assertRegex(rendered, rf'\b{view}\s*[({{]',
                                         'Add an entry for this screen to ScreenshotTests.screens')


if __name__ == '__main__':
    unittest.main()
