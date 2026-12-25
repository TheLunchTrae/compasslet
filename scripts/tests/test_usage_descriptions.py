"""An app that reads a protected resource without its usage description crashes at that call."""
import plistlib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class UsageDescriptionTests(unittest.TestCase):
    def test_each_protected_resource_the_app_reads_has_its_usage_description(self):
        info = plistlib.loads((ROOT / 'App/Info.plist').read_bytes())
        for key in ('NSMotionUsageDescription', 'NSLocationWhenInUseUsageDescription'):
            with self.subTest(key=key):
                self.assertTrue(info.get(key, '').strip(), f'{key} is missing from App/Info.plist')


class SettingsBundleTests(unittest.TestCase):
    """The Settings app shows Compasslet's page from App/Settings.bundle, but only a bundle that
    the app target copies and whose specifiers iOS can read."""

    def test_the_app_target_copies_the_settings_bundle(self):
        project = (ROOT / 'Compass.xcodeproj/project.pbxproj').read_text()
        phases = project.split('/* Begin PBXResourcesBuildPhase section */')[1].split(
            '/* End PBXResourcesBuildPhase section */')[0]
        app_phase = next(phase for phase in phases.split('isa = PBXResourcesBuildPhase')
                         if 'Assets.xcassets in Resources' in phase)
        self.assertIn('Settings.bundle in Resources', app_phase)

    def test_every_specifier_has_a_type(self):
        root = plistlib.loads((ROOT / 'App/Settings.bundle/Root.plist').read_bytes())
        specifiers = root['PreferenceSpecifiers']
        self.assertTrue(specifiers)
        for specifier in specifiers:
            with self.subTest(specifier=specifier):
                self.assertTrue(specifier.get('Type'))


if __name__ == '__main__':
    unittest.main()
