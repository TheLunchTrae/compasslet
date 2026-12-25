import base64
import contextlib
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import metadata_sync as metadata
from test_metadata_sync import FakeApple


class MetadataCLITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        locale = self.root / 'app-store/en-US'
        locale.mkdir(parents=True)
        (locale / 'description.txt').write_text('New description')
        key = self.root / 'fixture.p8'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'EC', '-pkeyopt',
                        'ec_paramgen_curve:P-256', '-out', str(key)], check=True, capture_output=True)
        self.private = key.read_bytes()
        self.env = {
            'METADATA_MARKETING_VERSION': '1.2.3',
            'METADATA_RELEASE_CANDIDATE': 'true',
            'ASC_METADATA_API_KEY_ID': 'TEST123',
            'ASC_API_ISSUER_ID': '11111111-1111-4111-8111-111111111111',
            'ASC_METADATA_API_PRIVATE_KEY_BASE64': base64.b64encode(self.private).decode(),
        }
        self.apple = FakeApple()
        self.apple.app['attributes']['bundleId'] = 'dev.lunchbox-labs.carplay-compass'
        self.paths = []
        original = metadata.signed_token
        def token(key_id, issuer, key_path):
            self.paths.append(Path(key_path))
            return original(key_id, issuer, key_path)
        self.token = token

    def run_cli(self):
        output = io.StringIO()
        with patch.dict(os.environ, self.env, clear=True), \
                patch.object(metadata, 'ROOT', self.root), \
                patch.object(metadata, 'signed_token', side_effect=self.token), \
                patch.object(metadata, 'build_opener', return_value=self.apple), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            result = metadata.main()
        self.assertTrue(all(not p.exists() for p in self.paths))
        self.assertNotIn(self.private.decode(), output.getvalue())
        self.assertNotIn(self.env.get('ASC_METADATA_API_PRIVATE_KEY_BASE64', 'SECRET'), output.getvalue())
        return result, output.getvalue()

    def test_a_release_candidate_updates_testflight_and_the_app_store_listing(self):
        result, output = self.run_cli()
        self.assertEqual(result, 0)
        self.assertEqual(self.apple.beta['attributes']['description'], 'New description')
        self.assertEqual(self.apple.store['attributes']['description'], 'New description')
        self.assertIn('UPDATED', output)
        [authorization] = self.apple.authorizations
        self.assertRegex(authorization, r'^Bearer [\w-]+\.[\w-]+\.[\w-]+$')

    def test_a_test_build_leaves_the_app_store_listing_alone(self):
        self.env['METADATA_RELEASE_CANDIDATE'] = 'false'
        self.assertEqual(self.run_cli()[0], 0)
        self.assertEqual(self.apple.beta['attributes']['description'], 'New description')
        self.assertEqual(self.apple.store['attributes']['description'], 'Old store')

    def test_missing_shared_issuer_fails_before_network(self):
        self.env.pop('ASC_API_ISSUER_ID')
        result, output = self.run_cli()
        self.assertEqual(result, 1)
        self.assertIn('issuer ID is missing or invalid', output)
        self.assertEqual(self.apple.calls, [])

    def test_dedicated_key_is_required_without_upload_key_fallback(self):
        self.env['ASC_DEVELOPER_API_PRIVATE_KEY_BASE64'] = self.env.pop('ASC_METADATA_API_PRIVATE_KEY_BASE64')
        result, output = self.run_cli()
        self.assertEqual(result, 1)
        self.assertIn('ASC_METADATA_API_PRIVATE_KEY_BASE64', output)
        self.assertEqual(self.apple.calls, [])

    def test_a_run_without_a_true_or_false_build_kind_fails_before_any_api_call(self):
        for build_kind in ('', 'yes'):
            with self.subTest(build_kind=build_kind):
                self.env['METADATA_RELEASE_CANDIDATE'] = build_kind
                result, output = self.run_cli()
                self.assertEqual(result, 1)
                self.assertIn('METADATA_RELEASE_CANDIDATE must be true or false', output)
                self.assertEqual(self.apple.calls, [])

    def test_key_is_removed_on_http_failure_and_private_error_not_printed(self):
        from urllib.error import HTTPError
        self.apple.overrides['/v1/apps'] = HTTPError('https://api.appstoreconnect.apple.com/v1/apps',
                                                  403, 'PRIVATE_ERROR', {}, io.BytesIO(b'PRIVATE_BODY'))
        result, output = self.run_cli()
        self.assertEqual(result, 1)
        self.assertIn('403', output)
        self.assertNotIn('PRIVATE_', output)
        self.assertTrue(self.paths)

    def test_bad_private_key_is_sanitized_before_network(self):
        self.env['ASC_METADATA_API_PRIVATE_KEY_BASE64'] = 'INVALID-SECRET'
        result, output = self.run_cli()
        self.assertEqual(result, 1)
        self.assertEqual(self.apple.calls, [])
        self.assertIn('Check metadata inputs and configuration.', output)
