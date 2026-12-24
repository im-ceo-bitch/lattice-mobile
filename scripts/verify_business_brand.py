#!/usr/bin/env python3
"""Verify original design snapshot and explicit cumulative design deltas."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
data = json.loads((root / "Docs/TechnicalFoundation/design-baseline.sha256.json").read_text())
delta = root / "Docs/IdentityOrganization/design-delta-02.json"
changes = json.loads(delta.read_text())["allowed_changes"] if delta.is_file() else {}
for name, change in changes.items():
    if data["files"].get(name) != change["before_sha256"]:
        raise SystemExit(f"Design delta does not match original snapshot: {name}")
# Preserve the original baseline and the prior approved identity delta.
# Stage 01 adds only exact preimage-checked, explicitly reviewed code changes.
stability = root / "Docs/Stability/stage-01-design-delta.json"
if stability.is_file():
    doc = json.loads(stability.read_text())
    if doc["base"] != "Docs/IdentityOrganization/design-delta-02.json":
        raise SystemExit("Unexpected stability design delta base")
    for name, change in doc["allowed_changes"].items():
        if name not in data["files"]:
            raise SystemExit(f"Unknown protected file: {name}")
        before = changes.get(name, {}).get("after_sha256", data["files"][name])
        if before != change["before_sha256"]:
            raise SystemExit(f"Stability design delta preimage mismatch: {name}")
        changes[name] = change
# The approved motion-only update chains after Stability without accepting
# unrelated pre-existing baseline drift.
motion = root / "Docs/BusinessMotion/design-delta-01.json"
if motion.is_file():
    doc = json.loads(motion.read_text())
    if doc["base"] != "Docs/Stability/stage-01-design-delta.json":
        raise SystemExit("Unexpected business motion design delta base")
    for name, change in doc["allowed_changes"].items():
        if name not in data["files"]:
            raise SystemExit(f"Unknown protected file: {name}")
        before = changes.get(name, {}).get("after_sha256", data["files"][name])
        if before != change["before_sha256"]:
            raise SystemExit(f"Business motion design delta preimage mismatch: {name}")
        changes[name] = change
bad = []
for name, expected in data["files"].items():
    p = root / name
    expected = changes.get(name, {}).get("after_sha256", expected)
    if not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest() != expected:
        bad.append(name)
if bad:
    raise SystemExit("Brand baseline changed (verify intentional changes):\n" + "\n".join(bad))
print(f"PASS: {len(data['files']) - len(changes)} original protected files unchanged; {len(changes)} explicit design delta(s) verified.")
