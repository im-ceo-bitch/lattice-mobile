"""Expose this project's distribution identity to Apple tools for a single operation."""
import contextlib
import fcntl
from pathlib import Path
import shlex
import signal
import subprocess
import sys

CONFIG = Path.home() / "Library/Application Support/LatticeMobile"
KEYCHAIN = Path.home() / "Library/Keychains/LatticeMobile-TestFlight.keychain-db"


def search_list():
    return shlex.split(subprocess.check_output(["security", "list-keychains", "-d", "user"], text=True))


def set_search_list(keys):
    subprocess.run(["security", "list-keychains", "-d", "user", "-s", *keys], check=True)


@contextlib.contextmanager
def release_keychain():
    if not KEYCHAIN.exists():
        yield
        return
    with (CONFIG / "signing.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        password = (CONFIG / "keychain-password").read_text().strip()
        # Suppress command arguments on failure. The password must never enter a log.
        if subprocess.run(["security", "unlock-keychain", "-p", password, str(KEYCHAIN)],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            raise SystemExit("Unable to unlock the local TestFlight keychain")
        key = str(KEYCHAIN)
        previous = [k for k in search_list() if k != key]
        try:
            set_search_list([key, *previous])
            yield
        finally:
            # Preserve changes to any other keychains made while Xcode was running.
            current = search_list()
            if key in current:
                set_search_list([k for k in current if k != key])


if __name__ == "__main__":
    def stop(signum, frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    with release_keychain():
        raise SystemExit(subprocess.run(sys.argv[1:]).returncode)
