"""Run with the pinned Hermes hermesVenv's Python."""

import base64
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest


MODULE = Path(__file__).resolve().parent


class ProfilesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.scripts = self.root / "scripts"
        self.scripts.mkdir()
        for source, name in (
            ("prepare-profile.py", "prepare.py"),
            ("reconcile-cron-jobs.py", "reconcile_cron.py"),
        ):
            shutil.copyfile(MODULE / source, self.scripts / name)

    def profile(self, api_key="synthetic-key"):
        root = Path(tempfile.mkdtemp(prefix="fixture-", dir=self.root))
        (root / "config").write_text("model:\n  provider: opencode-go\n  default: test-model\n")
        (root / "env").write_text(f"OPENCODE_GO_API_KEY={api_key}\n")
        return root

    def command(self, root, *args):
        return [sys.executable, "-B", str(self.scripts / "prepare.py"),
                "--config", str(root / "config"), "--env", str(root / "env"), *map(str, args)]

    def environment(self, root):
        return {**os.environ, "HOME": str(root), "HERMES_HOME": str(root / ".hermes")}

    def run_profile(self, root, *args, ok=True):
        result = subprocess.run(self.command(root, *args), env=self.environment(root),
                                capture_output=True, text=True, timeout=30)
        if ok:
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        else:
            self.assertEqual(result.returncode, 1)
            self.assertNotIn("synthetic", result.stderr)
            self.assertNotIn("Traceback", result.stderr)

    def test_concurrent_profiles_and_secret_rotation(self):
        roots = [self.profile("synthetic-first"), self.profile("synthetic-second")]
        processes = [subprocess.Popen(self.command(root), env=self.environment(root),
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                     for root in [*roots, *roots]]
        for process in processes:
            output, error = process.communicate(timeout=30)
            self.assertEqual((process.returncode, output, error), (0, "", ""))
        one, two = [root / ".hermes/.env" for root in roots]
        self.assertIn("synthetic-first", one.read_text())
        self.assertIn("synthetic-second", two.read_text())
        self.assertEqual(one.stat().st_mode & 0o777, 0o600)
        self.assertEqual(one.parent.stat().st_mode & 0o777, 0o700)
        unchanged = two.stat().st_ino
        (roots[0] / "env").write_text("OPENCODE_GO_API_KEY='synthetic-rotated'\n")
        self.run_profile(roots[0])
        self.run_profile(roots[1])
        self.assertIn("synthetic-rotated", one.read_text())
        self.assertEqual(two.stat().st_ino, unchanged)
        (roots[0] / "env").write_text("OPENCODE_GO_API_KEY='synthetic-malformed\n")
        self.run_profile(roots[0], ok=False)
        self.assertIn("synthetic-rotated", one.read_text())

    def test_named_profile_is_discoverable_from_default(self):
        default = self.profile()
        named = self.profile()
        self.run_profile(default)
        profile_home = default / ".hermes" / "profiles" / "fixture"
        result = subprocess.run(
            self.command(named, "--state-directory", named),
            env={**self.environment(named), "HERMES_HOME": str(profile_home)},
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        result = subprocess.run(
            [sys.executable, "-B", "-c", "from hermes_cli.profiles import list_profile_names; "
             "assert list_profile_names() == ['default', 'fixture']"],
            env=self.environment(default), capture_output=True, text=True, timeout=30,
        )
        self.assertEqual((result.returncode, result.stderr), (0, ""))

    def test_managed_home_initialization(self):
        root = self.profile()
        self.run_profile(root)
        home = root / ".hermes"
        for name in ("cron", "sessions", "logs", "memories"):
            directory = home / name
            self.assertTrue(directory.is_dir())
            self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
        result = subprocess.run(
            [sys.executable, "-B", "-c",
             "from hermes_cli.config_home import initialize_home; "
             "from pathlib import Path; import os; "
             "initialize_home(Path(os.environ['HERMES_HOME']), (), set())"],
            env={**self.environment(root), "HERMES_MANAGED": "NixOS"},
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        marker = home / "sessions" / "existing"
        marker.write_text("preserved")
        self.run_profile(root)
        self.assertEqual(marker.read_text(), "preserved")

    def test_shared_model_and_profile_override(self):
        from hermes_yaml import safe_load

        root = self.profile()
        model = root / "model"
        model.write_text("provider: openrouter\ndefault: shared-model\n")
        rendered = root / ".hermes/config.yaml"
        self.run_profile(root, "--model", model)
        self.assertEqual(safe_load(rendered.read_text())["model"]["default"], "test-model")
        (root / "config").write_text("{}\n")
        self.run_profile(root, "--model", model)
        self.assertEqual(safe_load(rendered.read_text())["model"],
                         {"provider": "openrouter", "default": "shared-model"})
        model.write_text("provider: openrouter\ndefault: shared-model\napi_key: synthetic\n")
        self.run_profile(root, "--model", model, ok=False)

    def test_managed_skills_and_rotating_credentials(self):
        root = self.profile()
        archive = root / "skills.tar"
        payload = root / "skills"
        garmin = root / "garmin-seed"
        auth = root / "auth-seed"
        garmin.write_text('{"seed": 1}')
        auth.write_text('{"version": 1, "providers": {}}')

        def write_archive(name):
            with tarfile.open(archive, "w") as tar:
                data = b"---\nname: review\ndescription: A private skill\n---\n"
                info = tarfile.TarInfo(name)
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
            payload.write_bytes(base64.b64encode(archive.read_bytes()))

        write_archive("review/SKILL.md")
        options = ("--auth", auth, "--garmin", garmin, "--skills-base64", payload)
        self.run_profile(root, *options)
        home = root / ".hermes"
        first_generation = (home / "managed-skills").resolve()
        write_archive("updated/SKILL.md")
        self.run_profile(root, *options)
        self.assertTrue((home / "managed-skills/updated/SKILL.md").is_file())
        self.assertFalse(first_generation.exists())
        oauth = home / "auth.json"
        token = root / ".garminconnect/garmin_tokens.json"
        oauth.write_text('{"refreshed": 1}')
        token.write_text('{"refreshed": 2}')
        self.run_profile(root, *options)
        self.assertEqual(json.loads(oauth.read_text()), {"refreshed": 1})
        self.assertEqual(json.loads(token.read_text()), {"refreshed": 2})
        garmin.write_text('{"seed": 3}')
        self.run_profile(root, *options)
        self.assertEqual(json.loads(token.read_text()), {"seed": 3})
        write_archive("../synthetic-escape")
        self.run_profile(root, *options, ok=False)
        self.assertTrue((home / "managed-skills/updated/SKILL.md").is_file())
        self.assertFalse((home / "synthetic-escape").exists())

    def test_native_skills_are_isolated_and_preserve_unmanaged(self):
        roots = [self.profile(), self.profile()]
        for index, root in enumerate(roots):
            unmanaged = root / ".hermes/skills/interactive/SKILL.md"
            unmanaged.parent.mkdir(parents=True)
            unmanaged.write_text("Keep me")
            payload = root / "skills"
            archive = io.BytesIO()
            with tarfile.open(fileobj=archive, mode="w") as tar:
                data = f"profile {index}".encode()
                info = tarfile.TarInfo("review/run.sh")
                info.mode = 0o755
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
            payload.write_bytes(base64.b64encode(archive.getvalue()))
            self.run_profile(root, "--skills-base64", payload)
            script = root / ".hermes/managed-skills/review/run.sh"
            self.assertEqual(script.read_bytes(), data)
            self.assertEqual(script.stat().st_mode & 0o777, 0o700)
            self.assertEqual(unmanaged.read_text(), "Keep me")
            self.assertFalse((root / ".hermes/auth.json").exists())
        self.assertEqual((roots[0] / ".hermes/managed-skills/review/run.sh").read_text(), "profile 0")

    def test_legacy_cron_matrix_room_validation(self):
        root = self.profile()
        source = root / "cron-definitions"
        job = {"id": "managed", "name": "Test", "schedule": "every 2h",
               "prompt": "Run the synthetic fixture"}
        for destination in ("matrix:!room:example.org", "matrix:!room:example.org:8448",
                            "matrix:!domainlessRoom"):
            with self.subTest(destination=destination):
                source.write_text(json.dumps([{**job, "deliver": destination}]))
                self.run_profile(root, "--cron", source)
                store = root / ".hermes/cron/jobs.json"
                self.assertEqual(json.loads(store.read_text())["jobs"][0]["deliver"], destination)
        for destination in ("matrix:", "matrix:!", "matrix:!:example.org", "matrix:!room:",
                            "matrix:#alias:example.org", "matrix:room", "matrix:!room,other",
                            "matrix:!room with-space"):
            with self.subTest(destination=destination):
                source.write_text(json.dumps([{**job, "deliver": destination}]))
                self.run_profile(root, "--cron", source, ok=False)

    def test_cron_migrates_managed_ids_and_keeps_runtime_state(self):
        root = self.profile()
        self.run_profile(root)
        home = root / ".hermes"
        cron = home / "cron"
        cron.mkdir(exist_ok=True)
        store = cron / "jobs.json"
        next_run = "2025-04-25T10:00:00+00:00"
        active = {"id": "preserve-id", "nixos_managed_cron_id": "managed", "name": "previous",
                  "enabled": False, "state": "paused", "next_run_at": next_run,
                  "schedule": {"kind": "interval", "minutes": 120, "display": "every 120m"},
                  "repeat": {"times": None, "completed": 3}}
        unmanaged = {"id": "interactive", "name": "Keep me"}
        job = {"id": "managed", "name": "Updated", "schedule": "every 2h",
               "deliver": "matrix:!room:example.org", "prompt": "Run the synthetic fixture"}
        store.write_text(json.dumps({"jobs": [active, unmanaged]}))
        source = root / "cron-definitions"
        source.write_text(json.dumps([job]))
        self.run_profile(root, "--cron", source)
        managed, interactive = json.loads(store.read_text())["jobs"]
        self.assertEqual(managed["id"], "preserve-id")
        self.assertEqual(managed["repeat"]["completed"], 3)
        self.assertEqual(managed["next_run_at"], next_run)
        self.assertEqual(managed["state"], "paused")
        self.assertEqual(interactive, unmanaged)
        source.write_text(json.dumps({"jobs": [job, dict(job, id="second", deliver="local")]}))
        self.run_profile(root, "--cron", source)
        self.assertEqual([job["id"] for job in json.loads(store.read_text())["jobs"]],
                         ["preserve-id", "interactive", "second"])
        unchanged = store.stat().st_ino
        self.run_profile(root, "--cron", source)
        self.assertEqual(store.stat().st_ino, unchanged)
        self.run_profile(root)
        self.assertEqual(store.stat().st_ino, unchanged)
        self.run_profile(root, "--reconcile-cron")
        self.assertEqual(json.loads(store.read_text())["jobs"], [unmanaged])



if __name__ == "__main__":
    unittest.main()
