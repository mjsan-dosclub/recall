import json
from pathlib import Path
import unittest
from ios_device_support import verify_device_support

class ReleasedCompatibilityTests(unittest.TestCase):
    def setUp(self):
        self.baseline = json.loads((Path(__file__).resolve().parent.parent / 'release/ios-device-support-baseline.json').read_text())

    def app(self, families):
        return {'CFBundleIdentifier': 'com.touchmarkdes.recall', 'UIDeviceFamily': families}

    def test_released_universal_support_is_retained(self):
        verify_device_support(self.app([1, 2]), self.baseline)

    def test_build_17_iphone_only_regression_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'iPad.*90101'):
            verify_device_support(self.app([1]), self.baseline)

    def test_dropping_iphone_or_all_families_is_rejected(self):
        for families in ([2], []):
            with self.subTest(families=families), self.assertRaises(ValueError):
                verify_device_support(self.app(families), self.baseline)

    def test_wrong_app_cannot_pass_using_recalls_baseline(self):
        with self.assertRaisesRegex(ValueError, 'bundle ID'):
            verify_device_support({'CFBundleIdentifier': 'another.app', 'UIDeviceFamily': [1, 2]}, self.baseline)

if __name__ == '__main__':
    unittest.main()
