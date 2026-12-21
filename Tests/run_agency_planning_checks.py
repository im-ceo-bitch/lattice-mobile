#!/usr/bin/env python3
"""Compile production value types, extracted before the separate staff disk store."""
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
def read(path):
    return (ROOT / path).read_text()

swift = shutil.which("swiftc")
if not swift:
    raise SystemExit("Swift compiler required; agency planning native checks not run")
models = read("Sources/Models/BusinessTourPlanning.swift")
models = models[models.index("enum BusinessPlanningSource:"):models.index("private struct BusinessPlanningFile:")]
validation = read("Sources/Networking/APIClient+OperatorValidation.swift")
validation = validation[validation.index("struct BusinessServerDepartureValidation:"):validation.index("extension APIClient {")]
with tempfile.TemporaryDirectory() as tmp:
    out = Path(tmp)
    (out / "ProductionTypes.swift").write_text("import Foundation\n" + models + "\n" + validation)
    subprocess.run([swift, "-swift-version", "5", "-parse-as-library",
                    str(out / "ProductionTypes.swift"),
                    str(ROOT / "Sources/Models/BusinessCapacityPlan.swift"),
                    str(ROOT / "Sources/Models/AgencyPlanningContract.swift"),
                    str(ROOT / "Tests/AgencyPlanning/AgencyPlanningChecks.swift"),
                    "-o", str(out / "checks")], check=True)
    subprocess.run([str(out / "checks")], check=True)
