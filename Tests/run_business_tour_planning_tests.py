"""Run actual planning value-model tests with Swift Foundation (requires swift)."""
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift unavailable; execute this test on macOS with Xcode.")
model = (root / "Sources/Models/BusinessTourPlanning.swift").read_text().split("private struct BusinessPlanningFile")[0]
model = model.replace("import Combine\n", "").replace("import CryptoKit\n", "")
with tempfile.TemporaryDirectory() as directory:
    target = Path(directory) / "main.swift"
    dependencies = ["BusinessCapacityPlan", "DepartureParty", "PassportNameReader"]
    parts = [(root / f"Sources/Models/{name}.swift").read_text() for name in dependencies]
    demo = (root / "Sources/Views/OperatorPresentation.swift").read_text()
    parts.append(demo[demo.index("struct OperatorWalkthroughState"):demo.index("struct OperatorWalkthrough: View")])
    target.write_text("\n".join(parts + [model, (root / "Tests/BusinessTourPlanningTests.swift").read_text()]))
    subprocess.run([swift, str(target)], check=True)
