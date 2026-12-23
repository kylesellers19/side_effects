import json
import plistlib
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

import renew_app

NOW = datetime(2026, 1, 10, 12, tzinfo=timezone.utc)
BUNDLE = "com.kylesellers.sideeffects"


def profile(expires, bundle=BUNDLE):
    body = plistlib.dumps({
        "ExpirationDate": expires.replace(tzinfo=None),
        "Entitlements": {"application-identifier": f"TEAM.{bundle}"},
    })
    return b"\x30\x82signed" + body + b"\x00signature"


class RenewTests(unittest.TestCase):
    """Xcode's tools are replaced by a stand-in that reuses a stored profile, as Xcode does."""

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.profiles = root / "Profiles"
        self.profiles.mkdir()
        self.phones = ["PHONE"]
        self.commands = []
        self.notices = []
        clock = mock.Mock(wraps=datetime)
        clock.now.return_value = NOW
        for name, value in {
            "FOLDER": root / "State", "PROFILES": self.profiles, "AGENT": root / "agent.plist",
            "run": self.run_tool, "notify": self.notices.append, "datetime": clock,
        }.items():
            patch = mock.patch.object(renew_app, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def run_tool(self, command, timeout=0):
        self.commands.append(command)
        if "list" in command:
            devices = [{"hardwareProperties": {"udid": u, "deviceType": "iPhone"}} for u in self.phones]
            Path(command[-1]).write_text(json.dumps({"result": {"devices": devices}}))
        elif command[0] == "xcodebuild":
            stored = self.profiles / "app.mobileprovision"
            if not stored.exists():
                stored.write_bytes(profile(NOW + timedelta(days=7)))
            app = renew_app.FOLDER / "Build/Build/Products/Release-iphoneos/SideEffects.app"
            app.mkdir(parents=True, exist_ok=True)
            (app / "embedded.mobileprovision").write_bytes(stored.read_bytes())
            (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": BUNDLE}))
        return ""

    def state(self, left):
        renew_app.save_state({"team": "TEAM", "device": "PHONE", "expires": (NOW + left).isoformat()})

    def count(self, word):
        return sum(word in command for command in self.commands)

    def test_does_nothing_until_due(self):
        self.state(timedelta(days=5))
        renew_app.run_if_due()
        self.assertEqual(self.commands, [])

    def test_replaces_an_ageing_profile_and_no_other(self):
        self.state(timedelta(days=3))
        (self.profiles / "app.mobileprovision").write_bytes(profile(NOW + timedelta(days=3)))
        other = self.profiles / "other.mobileprovision"
        other.write_bytes(profile(NOW + timedelta(days=3), "com.example.other"))
        (self.profiles / "junk.mobileprovision").write_bytes(b"junk")
        renew_app.run_if_due()
        self.assertEqual(self.count("xcodebuild"), 2)
        self.assertEqual(self.count("install"), 1)
        self.assertTrue(other.exists())
        self.assertEqual(renew_app.time_left(renew_app.load_state(), NOW), timedelta(days=7))

    def test_absent_phone_is_retried_and_reported_once_when_urgent(self):
        self.phones = []
        self.state(timedelta(days=3))
        with self.assertRaises(renew_app.Problem):
            renew_app.run_if_due()
        self.assertEqual(self.notices, [])
        self.state(timedelta(days=1))
        for _ in range(2):
            with self.assertRaises(renew_app.Problem):
                renew_app.run_if_due()
        self.assertEqual(len(self.notices), 1)
        self.phones = ["PHONE"]
        renew_app.run_if_due()
        self.assertEqual(self.count("install"), 1)

    def test_asks_which_phone(self):
        self.phones = ["ONE", "TWO"]
        with self.assertRaisesRegex(renew_app.Problem, "More than one"):
            renew_app.find_iphone()
        self.assertEqual(renew_app.find_iphone("TWO"), "TWO")


if __name__ == "__main__":
    unittest.main()
