"""Publish one profile's private inputs before its Hermes processes start."""

import argparse
import base64
import contextlib
import errno
import fcntl
import hashlib
import io
import json
import logging
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tarfile
import tempfile


def private_dir(path):
    if path.is_symlink():
        raise ValueError("Unexpected state symlink")
    path.mkdir(mode=0o700, exist_ok=True)
    path.chmod(0o700)


def hermes_state_dir(path):
    if path.is_symlink():
        if not path.is_dir():
            raise ValueError("Unavailable state directory link")
        return
    private_dir(path)


def regular_bytes(path):
    if path.is_symlink():
        raise ValueError("Unexpected state symlink")
    return path.read_bytes()


def write_private(path, data):
    if path.exists() or path.is_symlink():
        if regular_bytes(path) == data:
            if path.stat().st_mode & 0o777 != 0o600:
                path.chmod(0o600)
            return
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as target:
            target.write(data)
            target.flush()
            os.fsync(target.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def parse_object(contents):
    value = json.loads(contents)
    if not isinstance(value, dict):
        raise ValueError("Expected a JSON object")
    return value


def seed_auth(home, auth):
    if auth is None:
        return
    from hermes_cli.auth import _auth_store_lock

    target = home / "auth.json"
    with _auth_store_lock():
        if target.is_symlink():
            raise ValueError("Unexpected auth symlink")
        if not target.exists():
            write_private(target, auth)


def seed_garmin(directory, seed):
    private_dir(directory)
    marker = directory / ".nixos-token-source-sha256"
    target = directory / "garmin_tokens.json"
    digest = hashlib.sha256(seed).hexdigest().encode("ascii")
    previous = regular_bytes(marker) if marker.exists() or marker.is_symlink() else None
    if target.is_symlink():
        raise ValueError("Unexpected Garmin token symlink")
    if not target.exists() or (previous is not None and previous != digest):
        write_private(target, seed)
    elif target.stat().st_mode & 0o777 != 0o600:
        target.chmod(0o600)
    write_private(marker, digest)


def skill_archive(home, data):
    """Install ordinary files only, then atomically switch the discovery root."""
    store = home / ".managed-skill-generations"
    private_dir(store)
    link = home / "managed-skills"
    digest = hashlib.sha256(data).hexdigest()
    generation = store / digest
    previous = None
    if link.is_symlink():
        previous = Path(os.readlink(link))
        if previous.parent.resolve() != store.resolve() or not re.fullmatch(r"[0-9a-f]{64}", previous.name) or previous.is_symlink():
            raise ValueError("Unexpected managed skills target")
    elif link.exists():
        raise ValueError("Managed skills path already in use")
    if generation.is_symlink():
        raise ValueError("Unexpected managed skills generation")
    if not generation.is_dir():
        with tempfile.TemporaryDirectory(dir=store) as staging:
            staged = Path(staging) / "tree"
            staged.mkdir(mode=0o700)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
                paths = set()
                for member in archive:
                    relative = PurePosixPath(member.name)
                    if relative.is_absolute() or ".." in relative.parts or relative in paths:
                        raise ValueError("Invalid archive path")
                    paths.add(relative)
                    target = staged.joinpath(*relative.parts)
                    if member.isdir():
                        target.mkdir(parents=True, exist_ok=True)
                    elif member.isfile() and relative.parts:
                        target.parent.mkdir(parents=True, exist_ok=True)
                        with archive.extractfile(member) as source, target.open("xb") as destination:
                            shutil.copyfileobj(source, destination)
                        target.chmod(0o700 if member.mode & 0o111 else 0o600)
                    else:
                        raise ValueError("Unsupported archive member")
            os.replace(staged, generation)
    if previous != generation:
        with tempfile.TemporaryDirectory(dir=store) as staging:
            pointer = Path(staging) / "pointer"
            pointer.symlink_to(generation)
            os.replace(pointer, link)
        if previous is not None and previous.is_dir():
            shutil.rmtree(previous)


def prepare(args):
    from dotenv.parser import parse_stream
    from hermes_yaml import safe_dump, safe_load

    home = Path(os.environ["HERMES_HOME"])
    state_directory = args.state_directory or home.parent
    args.phase = "opening profile state"
    if home != state_directory / ".hermes":
        private_dir(home.parent)
    private_dir(home)
    lock = home / ".profile-prepare.lock"
    with os.fdopen(os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), "r+b") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        args.phase = "reading and validating private inputs"
        config_data = args.config.read_bytes()
        config = safe_load(config_data)
        env_data = args.env.read_bytes()
        bindings = list(parse_stream(io.StringIO(env_data.decode("utf-8-sig"))))
        if not isinstance(config, dict) or any(binding.error for binding in bindings):
            raise ValueError("Expected a Hermes YAML mapping and native dotenv")
        auth_data = args.auth.read_bytes() if args.auth else None
        garmin_data = args.garmin.read_bytes() if args.garmin else None
        archive = None
        if args.skills_base64:
            encoded = b"".join(args.skills_base64.read_bytes().split())
            archive = base64.b64decode(encoded, validate=True)
        for seed in (auth_data, garmin_data):
            if seed is not None:
                parse_object(seed)

        if args.model and "model" not in config:
            model = safe_load(args.model.read_bytes())
            if (not isinstance(model, dict) or model.keys() != {"provider", "default"}
                    or not all(isinstance(value, str) and value.strip() for value in model.values())):
                raise ValueError("Expected shared model routing with provider and default")
            config["model"] = model
            config_data = safe_dump(config, sort_keys=False).encode()

        cron = None
        if args.reconcile_cron or args.cron:
            import reconcile_cron

            cron = reconcile_cron.read_declarations(args.cron)
        args.phase = "writing profile state"
        for directory in ("cron", "sessions", "logs", "memories"):
            hermes_state_dir(home / directory)
        private_dir(state_directory / "workspace")
        if archive is not None:
            skill_archive(home, archive)
        seed_auth(home, auth_data)
        if garmin_data is not None:
            seed_garmin(state_directory / ".garminconnect", garmin_data)
        write_private(home / ".managed", b"nixos\n")
        write_private(home / ".env", env_data)
        write_private(home / "config.yaml", config_data)
        if cron is not None:
            args.phase = "reconciling cron jobs"
            from hermes_cli.env_loader import load_hermes_dotenv
            from hermes_time import reset_cache

            load_hermes_dotenv(hermes_home=home, load_external_secrets=False)
            reset_cache()
            reconcile_cron.reconcile(cron)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--state-directory", type=Path)
    parser.add_argument("--reconcile-cron", action="store_true")
    for name in ("config", "env"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    for name in ("auth", "garmin", "skills-base64", "cron", "model"):
        parser.add_argument(f"--{name}", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    logging.disable(logging.CRITICAL)
    home = Path(os.environ["HERMES_HOME"])
    args.phase = "loading preparation dependencies"
    try:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            prepare(args)
    except Exception as exc:
        detail = errno.errorcode.get(exc.errno) if isinstance(exc, OSError) else None
        print(f"Hermes profile {home}: failed while {args.phase} ({detail or type(exc).__name__}).",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
