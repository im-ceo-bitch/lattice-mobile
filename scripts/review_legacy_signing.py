#!/usr/bin/env python3
"""Dry-run legacy signing inventory; emit a single explicit git rm command for review.
Never deletes, writes, decrypts, rotates, or publishes any signing material.
"""
import hashlib
import json
import shlex
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / "Docs/TechnicalFoundation/legacy-signing-cleanup.json").read_text())["files"]
workflow = (root / ".github/workflows/ios-root-testflight.yml").read_text()
for name in ("ROOT_DISTRIBUTION_KEY_B64", "ROOT_IOS_PROFILE_B64"):
    if name not in workflow:
        raise SystemExit("Current release no longer matches the approved signing configuration. Review manually.")
present = []
for name, digest in manifest.items():
    path = root / name
    if path.is_symlink() or any(p.is_symlink() for p in path.parents if p != root):
        raise SystemExit("Unexpected signing symlink. Stop and review.")
    if not path.exists():
        continue
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Signing artifact changed since audit: {name}. Stop and review.")
    if name in workflow:
        raise SystemExit(f"Active workflow references {name}. Stop and review signing.")
    present.append(name)
print(f"Known legacy signing files still present: {len(present)}")
for name in present:
    print(" -", name)
if present:
    print("After verifying the current GitHub Secrets and a signed TestFlight build, review and run from the repo root:")
    print("git rm -- " + " ".join(shlex.quote(name) for name in present))
    print("This is a suggestion only. No files were deleted.")
else:
    print("No listed legacy signing artifacts remain. Git history was not checked.")
