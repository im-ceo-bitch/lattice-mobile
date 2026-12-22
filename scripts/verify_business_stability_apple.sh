#!/bin/bash
# Standalone opt-in quality gate. Never changes the existing workflows,
# signing files, production feature flags, repository or TestFlight.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(uname -s)" != Darwin ]]; then
  echo "BLOCKED: macOS, Xcode and iOS Simulator are required; no native test attempted." >&2
  exit 2
fi
if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
  echo "Usage: $0 IPHONE_SIMULATOR_UDID [IPAD_SIMULATOR_UDID]" >&2
  exit 2
fi
for tool in swiftc xcodebuild xcodegen python3 xcrun shasum; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
for id in "$@"; do
  [[ "$id" =~ ^[0-9A-Fa-f-]{36}$ ]] || { echo "Invalid simulator identifier" >&2; exit 2; }
done
[[ "$#" -eq 1 || "$1" != "$2" ]] || { echo "Choose distinct iPhone and iPad simulators" >&2; exit 2; }
cd "$root"
bash scripts/verify_business_foundation.sh --require-swift
python3 -B scripts/verify_business_brand.py
report="$(mktemp -d "${TMPDIR:-/tmp}/iumrah-stability-results.XXXXXX")"
build="$(mktemp -d "${TMPDIR:-/tmp}/iumrah-stability-build.XXXXXX")"
trap 'rm -rf "$build"; echo "QA evidence retained: $report"' EXIT
xcodebuild -version > "$report/xcode-version.txt"
xcrun simctl list devices available > "$report/simulators.txt"
# Hash exactly the source inputs, not private signing material.
python3 - "$root" > "$report/source-inputs.sha256" <<'PY'
import hashlib, pathlib, sys
root = pathlib.Path(sys.argv[1])
paths = [root / "project.yml"]
for directory in ("Sources", "Shared", "Resources", "ClientConfigurator", "Tests"):
    paths += [p for p in (root/directory).rglob("*") if p.is_file() and "__pycache__" not in p.parts]
for path in sorted(paths):
    print(hashlib.sha256(path.read_bytes()).hexdigest(), path.relative_to(root))
PY
for item in project.yml Sources Shared Resources ClientConfigurator Tests; do
  cp -R "$root/$item" "$build/"
done
cd "$build"
xcodegen generate --spec project.yml
common=(-project iumrahBusiness.xcodeproj CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
# Functional tests of production source and hosted Debug state machine.
xcodebuild "${common[@]}" -scheme BusinessStabilityQA -configuration Debug \
  -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$build/debug" \
  -parallel-testing-enabled NO -resultBundlePath "$report/identity-and-foundation.xcresult" \
  -only-testing:BusinessTechnicalFoundationTests -only-testing:BusinessStabilityHostedTests test \
  | tee "$report/identity-and-foundation.log"
# Real app launch tests on Release with no fixture injection.
for id in "$@"; do
  xcodebuild "${common[@]}" -scheme BusinessStabilityLaunchQA -configuration Release \
    -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$build/release" \
    -parallel-testing-enabled NO DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
    -resultBundlePath "$report/launch-$id.xcresult" test | tee "$report/launch-$id.log"
done
# Catalyst compile is separate, not a runtime acceptance test.
xcodebuild "${common[@]}" -scheme iumrahBusiness -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath "$build/catalyst" build \
  | tee "$report/catalyst-build.log"
find "$build/release/Build/Products" -type d -name 'iumrahRootBiz.app.dSYM' -print0 |
while IFS= read -r -d '' symbol; do
  ditto "$symbol" "$report/iumrahRootBiz.app.dSYM"
  xcrun dwarfdump --uuid "$symbol" > "$report/simulator-dsym-uuid.txt"
done
echo "PASS: native logic, hosted identity, Release simulator cold-launch/background/rotation and Catalyst compile."
echo "Not included: live registration, tenant isolation on production, physical device, update over build 1045, TestFlight archive/dSYM."
