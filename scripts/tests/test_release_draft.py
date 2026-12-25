import contextlib
import io
import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_draft  # noqa: E402

SHA = 'a' * 40


class FakeGitHub:
    def __init__(self, releases=(), tags=(), latest='v1.0.0'):
        self.releases = [dict(release) for release in releases]
        self.tags = set(tags)
        self.latest = latest
        self.calls = []

    def request(self, method, path, body=None):
        self.calls.append((method, path, body))
        if method == 'GET' and path.startswith('/releases?'):
            page = int(path.rsplit('=', 1)[1])
            return self.releases[(page - 1) * 100:page * 100]
        if method == 'GET' and path.startswith('/git/ref/tags/'):
            return {'ref': 'refs/tags/x'} if path.rsplit('/', 1)[1] in self.tags else None
        if path == '/releases/latest':
            return None if self.latest is None else {'tag_name': self.latest}
        if path == '/releases/generate-notes':
            return {'name': body['tag_name'], 'body': "## What's Changed\n* A change\n"}
        if method == 'POST' and path == '/releases':
            release = dict(body, id=99)
            self.releases.insert(0, release)
            return release
        if method == 'PATCH':
            release = next(r for r in self.releases if str(r['id']) == path.rsplit('/', 1)[1])
            release.update(body)
            return release
        raise AssertionError((method, path))

    def writes(self):
        return [(method, path, body) for method, path, body in self.calls if method in ('POST', 'PATCH')
                and path != '/releases/generate-notes']


def quietly(function, *args):
    with contextlib.redirect_stdout(io.StringIO()) as output:
        result = function(*args)
    return result, output.getvalue()


class DraftReleaseTests(unittest.TestCase):
    def test_creates_a_draft_at_the_uploaded_commit_with_generated_notes(self):
        github = FakeGitHub()
        quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA)
        self.assertIn(('POST', '/releases/generate-notes',
                       {'tag_name': 'v1.1.0', 'target_commitish': SHA, 'previous_tag_name': 'v1.0.0'}),
                      github.calls)
        [(method, path, body)] = github.writes()
        self.assertEqual((method, path), ('POST', '/releases'))
        self.assertEqual(body['tag_name'], 'v1.1.0')
        self.assertEqual(body['name'], 'v1.1.0')
        self.assertEqual(body['target_commitish'], SHA)
        self.assertIs(body['draft'], True)
        self.assertTrue(body['body'].startswith("## What's Changed\n* A change"))
        self.assertTrue(body['body'].endswith('**Build:** 51.1 (aaaaaaa)\n'))

    def test_updates_the_existing_draft_with_the_newer_build_and_regenerated_notes(self):
        github = FakeGitHub(releases=[{'id': 7, 'tag_name': 'v1.1.0', 'draft': True, 'body': 'Hand edits'},
                                      {'id': 1, 'tag_name': 'v1.0.0', 'draft': False}])
        newer = 'b' * 40
        quietly(release_draft.draft_release, github, '1.1.0', '52.1', newer)
        [(method, path, body)] = github.writes()
        self.assertEqual((method, path), ('PATCH', '/releases/7'))
        self.assertEqual(body['target_commitish'], newer)
        self.assertIs(body['draft'], True)
        self.assertNotIn('Hand edits', body['body'])
        self.assertIn('**Build:** 52.1 (bbbbbbb)', body['body'])

    NEWER = 'Notes with **Build:** 99.1 (ccccccc) quoted\n\n**Build:** 52.1 (bbbbbbb)\n'

    def test_rerunning_only_an_older_runs_draft_job_never_moves_the_draft_back(self):
        github = FakeGitHub(releases=[{'id': 7, 'tag_name': 'v1.1.0', 'draft': True, 'body': self.NEWER}])
        result, output = quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA, False)
        self.assertIsNone(result)
        self.assertEqual(github.writes(), [])
        self.assertIn('already has newer build 52.1,', output)

    def test_a_new_upload_from_an_older_run_still_moves_the_draft(self):
        github = FakeGitHub(releases=[{'id': 7, 'tag_name': 'v1.1.0', 'draft': True, 'body': self.NEWER}])
        quietly(release_draft.draft_release, github, '1.1.0', '51.2', SHA, True)
        self.assertEqual([path for _, path, _ in github.writes()], ['/releases/7'])

    def test_only_the_last_build_line_counts(self):
        github = FakeGitHub(releases=[{'id': 7, 'tag_name': 'v1.1.0', 'draft': True,
                                       'body': 'Mentions **Build:** 99.1 (ccccccc)\n\n**Build:** 50.1 (bbbbbbb)\n'}])
        quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA, False)
        self.assertEqual([path for _, path, _ in github.writes()], ['/releases/7'])

    def test_duplicate_drafts_update_the_newest_and_warn(self):
        github = FakeGitHub(releases=[{'id': 8, 'tag_name': 'v1.1.0', 'draft': True},
                                      {'id': 7, 'tag_name': 'v1.1.0', 'draft': True}])
        _, output = quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA)
        self.assertEqual([path for _, path, _ in github.writes()], ['/releases/8'])
        self.assertIn('::warning::2 drafts are tagged v1.1.0', output)

    def test_finds_a_draft_past_the_first_page(self):
        older = [{'id': n, 'tag_name': 'v0.' + str(n), 'draft': False} for n in range(100, 200)]
        github = FakeGitHub(releases=older + [{'id': 7, 'tag_name': 'v1.1.0', 'draft': True}])
        quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA)
        self.assertEqual([path for _, path, _ in github.writes()], ['/releases/7'])

    def test_leaves_a_published_version_alone(self):
        github = FakeGitHub(releases=[{'id': 1, 'tag_name': 'v1.0.0', 'draft': False}])
        result, output = quietly(release_draft.draft_release, github, '1.0.0', '51.1', SHA)
        self.assertIsNone(result)
        self.assertEqual(github.writes(), [])
        self.assertIn('::warning::v1.0.0 is already published', output)

    def test_does_not_draft_over_an_existing_tag(self):
        github = FakeGitHub(tags={'v1.1.0'})
        result, output = quietly(release_draft.draft_release, github, '1.1.0', '51.1', SHA)
        self.assertIsNone(result)
        self.assertEqual(github.writes(), [])
        self.assertIn('::warning::Tag v1.1.0 already exists', output)

    def test_first_release_generates_notes_without_a_previous_tag(self):
        github = FakeGitHub(latest=None)
        quietly(release_draft.draft_release, github, '1.0.0', '1.1', SHA)
        notes = next(body for _, path, body in github.calls if path == '/releases/generate-notes')
        self.assertNotIn('previous_tag_name', notes)


class MainTests(unittest.TestCase):
    ENV = {'RELEASE_MARKETING_VERSION': '1.1.0', 'RELEASE_BUILD_NUMBER': '51.1', 'RELEASE_SOURCE_SHA': SHA,
           'GITHUB_REPOSITORY': 'owner/repo', 'GITHUB_TOKEN': 'PRIVATE-TOKEN'}

    def run_main(self, **changes):
        env = dict(self.ENV, **changes)
        with patch.dict(os.environ, env, clear=True), \
                patch.object(release_draft, 'draft_release') as draft, \
                contextlib.redirect_stderr(io.StringIO()) as errors:
            result = release_draft.main()
        return result, draft, errors.getvalue()

    def test_valid_inputs_draft_the_release(self):
        result, draft, _ = self.run_main()
        self.assertEqual(result, 0)
        draft.assert_called_once()
        self.assertEqual(draft.call_args.args[1:], ('1.1.0', '51.1', SHA, False))

    def test_a_build_uploaded_by_this_attempt_counts_as_new(self):
        _, draft, _ = self.run_main(GITHUB_RUN_NUMBER='51', GITHUB_RUN_ATTEMPT='1')
        self.assertIs(draft.call_args.args[4], True)
        _, draft, _ = self.run_main(GITHUB_RUN_NUMBER='51', GITHUB_RUN_ATTEMPT='2')
        self.assertIs(draft.call_args.args[4], False)

    def test_invalid_inputs_fail_before_any_request(self):
        for name, value in [('RELEASE_MARKETING_VERSION', ''), ('RELEASE_MARKETING_VERSION', '1.1.0; rm'),
                            ('RELEASE_BUILD_NUMBER', '51'), ('RELEASE_SOURCE_SHA', 'main'),
                            ('GITHUB_TOKEN', '')]:
            with self.subTest(name=name, value=value):
                result, draft, errors = self.run_main(**{name: value})
                self.assertEqual(result, 1)
                draft.assert_not_called()
                self.assertIn(name, errors)

    def test_http_failures_never_print_the_response_or_token(self):
        from urllib.error import HTTPError
        failure = HTTPError('https://api.github.com/x', 403, 'PRIVATE_REASON', {}, io.BytesIO(b'PRIVATE_BODY'))
        with patch.dict(os.environ, self.ENV, clear=True), \
                patch.object(release_draft, 'urlopen', side_effect=failure), \
                contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(release_draft.main(), 1)
        self.assertIn('HTTP 403', errors.getvalue())
        self.assertNotIn('PRIVATE', errors.getvalue())
        self.assertNotIn(SHA, errors.getvalue())

    def errors_when_the_release_write_returns(self, status, releases):
        from urllib.error import HTTPError

        def respond(request, timeout):
            path = request.full_url.split('/repos/owner/repo')[1]
            if path.startswith('/releases?'):
                return io.BytesIO(json.dumps(releases).encode())
            if path == '/releases/generate-notes':
                return io.BytesIO(b'{"body": "Notes"}')
            code = 404 if request.method == 'GET' else status
            raise HTTPError(request.full_url, code, 'PRIVATE_REASON', {}, io.BytesIO(b'PRIVATE_BODY'))

        with patch.dict(os.environ, self.ENV, clear=True), \
                patch.object(release_draft, 'urlopen', side_effect=respond), \
                contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(release_draft.main(), 1)
        self.assertNotIn('PRIVATE', errors.getvalue())
        return errors.getvalue()

    WRITES = [('POST', []), ('PATCH', [{'id': 7, 'tag_name': 'v1.1.0', 'draft': True}])]

    def test_a_forbidden_release_write_gives_what_to_put_on_the_draft_by_hand(self):
        for method, releases in self.WRITES:
            with self.subTest(method=method):
                errors = self.errors_when_the_release_write_returns(403, releases)
                self.assertIn('HTTP 403 for ' + method, errors)
                self.assertIn(SHA, errors)
                self.assertIn('**Build:** 51.1 (aaaaaaa)', errors.splitlines())

    def test_a_release_write_that_returns_404_reports_that_status(self):
        for method, releases in self.WRITES:
            with self.subTest(method=method):
                errors = self.errors_when_the_release_write_returns(404, releases)
                self.assertIn('HTTP 404 for ' + method, errors)
                self.assertNotIn(SHA, errors)


if __name__ == '__main__':
    unittest.main()
