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
# The December branding release shipped after the motion checks. Require
# its original manifest and the exact chain on both protected files. Never
# infer approval from the contents of the current Swift working tree.
branding = root / "Docs/BUSINESS_ARCHITECTURE_BRANDING_MANIFEST_20261223.json"
raw = branding.read_bytes()
if hashlib.sha256(raw).hexdigest() != "85134cc8e49b99528c0df1e549ee6f74d819a1f93b5673cd13cb0808d2eda4b9":
    raise SystemExit("Historical branding manifest changed")
released = json.loads(raw)["files"]
for name in ("Sources/Core/BusinessRootMasthead.swift", "Sources/Core/Design.swift"):
    before = changes.get(name, {}).get("after_sha256", data["files"][name])
    if before != released[name]["before"]:
        raise SystemExit(f"Branding release preimage mismatch: {name}")
    changes[name] = {"after_sha256": released[name]["sha256"]}
# Reviewed account change: remove only the legacy standalone tour row,
# its presentation flag, reset and full-screen cover. Keep both exact pins.
name = "Sources/Views/BusinessAccountHome.swift"
if changes.get(name, {}).get("after_sha256", data["files"][name]) != "b4386dab8d1f6e2ad39fecdbce13ccfde89ed20612e037d91c34bac90819bb83":
    raise SystemExit("Unexpected operator account preimage")
changes[name] = {"after_sha256": "0af089b54957054fb30af2c7303f1e7f8ea86068b6a126c78e62f03ed861f698"}
bad = []
for name, expected in data["files"].items():
    p = root / name
    expected = changes.get(name, {}).get("after_sha256", expected)
    if not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest() != expected:
        bad.append(name)
if bad:
    raise SystemExit("Brand baseline changed (verify intentional changes):\n" + "\n".join(bad))
print(f"PASS: {len(data['files']) - len(changes)} original protected files unchanged; {len(changes)} explicit design delta(s) verified.")
