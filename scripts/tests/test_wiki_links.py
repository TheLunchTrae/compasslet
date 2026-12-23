"""Check that links to wiki pages, inside the wiki folder and from the rest of the repository, name pages
that exist, in the form the published wiki resolves, and that every page can be reached."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WIKI = ROOT / 'wiki'
NAVIGATION = ('Home', '_Sidebar')
# Pages the published wiki shows around every page, which aren't linked to.
FRAME = ('_Footer', '_Header')


def anchors(page):
    """The heading anchors GitHub gives a page: lowercase, punctuation dropped, spaces to hyphens."""
    text = re.sub(r'```.*?```', '', (WIKI / (page + '.md')).read_text(), flags=re.DOTALL)
    return {re.sub(r'[^\w\- ]', '', heading.strip().lower()).replace(' ', '-')
            for heading in re.findall(r'^#+ (.+)$', text, flags=re.MULTILINE)}


def page_links(path):
    for target in re.findall(r'\]\(([^)\s]+)\)', path.read_text()):
        if not re.match(r'[a-z]+:', target):
            yield target


class RepositoryWikiTests(unittest.TestCase):
    def assert_page_exists(self, page):
        self.assertTrue((WIKI / (page + '.md')).is_file(), page + '.md is not in wiki/')

    def assert_anchor_exists(self, page, anchor):
        self.assertIn(anchor, anchors(page), f'{page} has no heading for #{anchor}')

    def test_every_link_between_wiki_pages_names_a_page_in_the_folder(self):
        pages = sorted(WIKI.glob('*.md'))
        self.assertIn(WIKI / 'Home.md', pages)
        for page in pages:
            for target in page_links(page):
                with self.subTest(page=page.name, target=target):
                    name, _, anchor = target.partition('#')
                    if not name:
                        self.assert_anchor_exists(page.stem, anchor)
                        continue
                    # The published wiki resolves a page name, not its file name.
                    self.assertFalse(name.endswith('.md'), 'Link to the page name, without .md')
                    if Path(name).suffix:
                        self.assertTrue((WIKI / name).is_file())
                        continue
                    self.assert_page_exists(name)
                    if anchor:
                        self.assert_anchor_exists(name, anchor)

    def test_home_and_the_sidebar_link_every_page(self):
        for navigation in NAVIGATION:
            linked = {target.partition('#')[0] for target in page_links(WIKI / (navigation + '.md'))}
            for page in sorted(WIKI.glob('*.md')):
                if page.stem in NAVIGATION + FRAME:
                    continue
                with self.subTest(navigation=navigation, page=page.stem):
                    self.assertIn(page.stem, linked, f'Add {page.stem} to {navigation}.md')

    def test_links_into_the_published_wiki_name_a_page_in_the_folder(self):
        files = [ROOT / 'README.md', ROOT / 'AGENTS.md', *sorted((ROOT / 'website').rglob('*.md'))]
        pattern = r'github\.com/TheLunchTrae/compasslet/wiki/([A-Za-z0-9_-]+)(?:#([\w-]+))?'
        found = 0
        for path in files:
            for page, anchor in re.findall(pattern, path.read_text(), flags=re.IGNORECASE):
                found += 1
                with self.subTest(file=str(path.relative_to(ROOT)), page=page):
                    self.assert_page_exists(page)
                    if anchor:
                        self.assert_anchor_exists(page, anchor)
        self.assertGreater(found, 0)

    def test_repository_links_to_wiki_files_resolve(self):
        # AGENTS.md links the wiki folder's files directly, as wiki/<Page>.md#<anchor>.
        for target in re.findall(r'\]\((wiki/[^)\s]+)\)', (ROOT / 'AGENTS.md').read_text()):
            with self.subTest(target=target):
                path, _, anchor = target.partition('#')
                self.assertTrue((ROOT / path).is_file(), path + ' does not exist')
                if anchor:
                    self.assert_anchor_exists(Path(path).stem, anchor)


if __name__ == '__main__':
    unittest.main()
