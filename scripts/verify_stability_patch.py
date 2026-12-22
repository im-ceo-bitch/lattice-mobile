#!/usr/bin/env python3
"""Read-only ZIP preflight: verify payload and compare file preimages against checkout.
Run this script from a staging copy before sending the ZIP to the existing unpacker.
It deliberately does not extract, commit, trigger Actions, change config, or deploy.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

MANIFEST_V1 = "Docs/Stability/stage-01-patch-manifest.json"
MANIFEST_V2 = "Docs/Stability/stage-02-patch-manifest.json"

def sha(data):
    return hashlib.sha256(data).hexdigest()

def check_archive(archive, root):
    root = root.resolve()
    with ZipFile(archive) as z:
        names = z.namelist()
        if len(names) != len(set(names)) or z.testzip() is not None:
            raise ValueError("Duplicate or corrupt ZIP entries")
        for name in names:
            rel = PurePosixPath(name)
            if (rel.is_absolute() or "\\" in name or any(p in ("", ".", "..") for p in name.split("/"))
                    or name.startswith((".github/", ".git/", "Signing/", "Resources/"))):
                raise ValueError(f"Unexpected or protected path: {name}")
            target = (root / name).resolve()
            if root not in target.parents:
                raise ValueError(f"Path escapes checkout: {name}")
        manifest_name = MANIFEST_V2 if MANIFEST_V2 in names else MANIFEST_V1
        manifest = json.loads(z.read(manifest_name))
        expected_format = "iumrah-business-stability-patch-v2" if manifest_name == MANIFEST_V2 else "iumrah-business-stability-patch-v1"
        if manifest["format"] != expected_format:
            raise ValueError("Unexpected manifest format")
        payload = manifest["files"]
        if set(names) != set(payload) | {manifest_name}:
            raise ValueError("Archive file list differs from manifest")
        for name, row in payload.items():
            if sha(z.read(name)) != row["sha256"]:
                raise ValueError(f"Payload hash mismatch: {name}")
            p = root / name
            before = sha(p.read_bytes()) if p.is_file() else None
            if before not in row["accepted_preimages"] and before != row["sha256"]:
                raise ValueError(f"Checkout has an unknown version of {name}; review before applying")
        for name, expected in manifest["unchanged_anchors"].items():
            p = root / name
            if not p.is_file() or sha(p.read_bytes()) != expected:
                raise ValueError(f"Checkout differs at required unchanged file {name}")
    print(f"PASS: {len(payload)} payload files; archive intact; known checkout preimages. No files changed.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--root", type=Path, required=True)
    args = parser.parse_args()
    try:
        check_archive(args.archive, args.root)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"PRE-FLIGHT FAILED: {error}\n")
