import datetime
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest

SCRIPT, BASH, JQ, SED = sys.argv[1:]
sys.argv = sys.argv[:1]

MOCK = r'''
import json, os, sys
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
state_path = Path(os.environ["TEST_STATE"])
state = json.loads(state_path.read_text())
if name == "date":
    print(state["epoch"])
elif name == "systemctl":
    if args[1] == "is-active":
        target = args[-1]
        sys.exit(0 if target == state["session"] else 3)
    print("UMBRIEL_SOCKET=" + state["socket"])
elif name == "umbriel":
    assert args[:2] in (["config", "get"], ["config", "set"])
    if args[1] == "get":
        assert args[2:] == ["input.mouse.left_handed", "--json"]
        value = state["value"] if state["override"] else state["base_value"]
        print(state.get("response", json.dumps({"value": value, "override": state["override"]})))
    else:
        state["value"] = args[-1] == "true"
        state["override"] = True
        state["sets"] += 1
elif name == "gsettings":
    if args[0] == "get":
        print(str(state["value"]).lower())
    else:
        state["value"] = args[-1] == "true"
        state["sets"] += 1
elif name == "notify-send":
    state["notifications"].append(args[0])
    state_path.write_text(json.dumps(state))
    sys.exit(1 if state["notify_failure"] else 0)
state_path.write_text(json.dumps(state))
'''


class WeeklySwitchTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.socket = socket.socket(socket.AF_UNIX)
        self.addCleanup(self.socket.close)
        self.socket.bind(str(self.root / "socket"))
        for package, name in [("coreutils", "date"), ("systemd", "systemctl"),
                              ("umbriel", "umbriel"), ("glib", "gsettings"),
                              ("libnotify", "notify-send")]:
            target = self.root / package / "bin" / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(f"#!{sys.executable}\n" + MOCK)
            target.chmod(0o755)
        for package, name, source in [("jq", "jq", JQ), ("gnused", "sed", SED)]:
            target = self.root / package / "bin" / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.symlink_to(source)
        self.script = self.root / "switch.sh"
        self.script.write_text(Path(SCRIPT).read_text().replace("/ambidextrous-test", str(self.root)))
        self.state_path = self.root / "state.json"
        self.state = {"epoch": 0, "session": "umbriel.service", "socket": str(self.root / "socket"),
                      "value": True, "base_value": True, "override": False, "sets": 0, "notifications": [],
                      "notify_failure": False}

    def run_switch(self, day, success=True):
        self.state["epoch"] = int(datetime.datetime.fromisoformat(day).replace(tzinfo=datetime.timezone.utc).timestamp())
        self.state_path.write_text(json.dumps(self.state))
        result = subprocess.run([BASH, str(self.script)], env=os.environ | {"TEST_STATE": str(self.state_path)},
                                capture_output=True, text=True)
        self.state = json.loads(self.state_path.read_text())
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
        return result

    def test_null_base_installs_override_for_both_week_parities(self):
        for day, expected, notification in [
            ("2026-12-21", True, "Mouse mode: Left-handed"),
            ("2026-12-28", False, "Mouse mode: Right-handed"),
        ]:
            with self.subTest(day=day):
                self.state.update(base_value=None, override=False, sets=0, notifications=[])
                self.run_switch(day)
                self.run_switch(day)
                self.assertEqual(self.state["value"], expected)
                self.assertTrue(self.state["override"])
                self.assertEqual(self.state["sets"], 1)
                self.assertEqual(self.state["notifications"], [notification])

    def test_invalid_responses_are_rejected(self):
        responses = [
            "not json", "", "{}", '{"override":false}', '{"value":false}',
            '{"value":null,"override":true}', '{"value":"false","override":false}',
            '{"value":false,"override":null}', '{"value":false,"override":0}',
            '[]', 'null', '{"value":false,"override":false} {}',
        ]
        for response in responses:
            with self.subTest(response=response):
                self.state.update(response=response, sets=0, notifications=[])
                self.run_switch("2026-12-21", success=False)
                self.assertEqual(self.state["sets"], 0)
                self.assertEqual(self.state["notifications"], [])

    def test_weekly_transitions_across_iso_year(self):
        days = ["2026-12-21", "2026-12-28", "2027-01-04", "2027-01-11"]
        for day in days:
            self.run_switch(day)
            expected = ((self.state["epoch"] // 86400 + 3) // 7 % 2) == 1
            self.assertEqual(self.state["value"], expected)
            self.assertTrue(self.state["override"])
        self.assertEqual(self.state["sets"], 4)
        self.assertEqual(len(self.state["notifications"]), 3)
        self.assertEqual(self.state["notifications"], ["Mouse mode: Right-handed", "Mouse mode: Left-handed", "Mouse mode: Right-handed"])

    def test_base_value_installs_silent_override_then_is_idempotent(self):
        self.run_switch("2026-12-21")
        self.run_switch("2026-12-21")
        self.assertEqual(self.state["sets"], 1)
        self.assertEqual(self.state["notifications"], [])
        # A reloaded base config cannot displace the installed override.
        self.state["base_value"] = False
        self.run_switch("2026-12-21")
        self.assertTrue(self.state["value"])
        self.assertEqual(self.state["sets"], 1)
        self.assertEqual(self.state["notifications"], [])

    def test_gnome_and_umbriel_backend_selection(self):
        self.state["session"] = "gnome-session.target"
        self.state["value"] = False
        self.run_switch("2026-12-21")
        self.assertTrue(self.state["value"])
        self.assertFalse(self.state["override"])
        self.state["session"] = "umbriel.service"
        self.state["value"] = False
        self.state["base_value"] = False
        self.run_switch("2026-12-21")
        self.assertTrue(self.state["override"])
        self.assertTrue(self.state["value"])

    def test_notification_failure_is_best_effort(self):
        for session in ["umbriel.service", "gnome-session.target"]:
            with self.subTest(session=session):
                self.state.update(session=session, value=False, base_value=False, override=False, notify_failure=True)
                self.run_switch("2026-12-21")
                self.assertTrue(self.state["value"])
                self.assertEqual(self.state["notifications"][-1], "Mouse mode: Left-handed")


if __name__ == "__main__":
    unittest.main()
