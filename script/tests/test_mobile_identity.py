from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2]

class MobileIdentityTests(unittest.TestCase):
    def test_app_registers_only_the_new_commandore_route_scheme(self):
        info = plistlib.loads((ROOT / "ios/App/Info.plist").read_bytes())
        schemes = [scheme for item in info["CFBundleURLTypes"] for scheme in item["CFBundleURLSchemes"]]
        self.assertEqual(schemes, ["commandore"])
