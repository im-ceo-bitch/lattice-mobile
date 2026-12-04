#!/usr/bin/env python3
"""Run the shared overlay motion tests without an iOS SDK; UI testing needs Xcode."""
from pathlib import Path
import shutil
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    shutil.copy2(root / 'Tests/NavigationOverlayKit/Package.swift', p / 'Package.swift')
    shutil.copytree(root / 'Sources/Core/NavigationOverlayKit', p / 'Sources/NavigationOverlayKit')
    t = p / 'Tests/NavigationOverlayKitTests'
    t.mkdir(parents=True)
    shutil.copy2(root / 'Tests/NavigationOverlayKit/MotionTests.swift', t)
    subprocess.run(['swift', 'test', '--package-path', str(p)], check=True)
