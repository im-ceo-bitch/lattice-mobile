#!/bin/bash
# Unsigned production-configuration compile gate. No upload, no signing, no deploy.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "BLOCKED: macOS + Xcode + XcodeGen are required. No Apple compilation was attempted." >&2
    exit 2
fi
for tool in xcodebuild xcodegen python3; do
    command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
tmp="$(mktemp -d "${TMPDIR:-/tmp}/iumrah-connect-compile.XXXXXX")"
report="$(mktemp -d "${TMPDIR:-/tmp}/iumrah-connect-compile-report.XXXXXX")"
trap 'rm -rf "$tmp"; echo "Build diagnostics: $report"' EXIT
xcodebuild -version > "$report/xcode-version.txt"
# Build exact repository inputs, without private signing files or workflow secrets.
for item in project.yml Sources Shared Resources ClientConfigurator Tests; do
    cp -R "$root/$item" "$tmp/"
done
cd "$tmp"
xcodegen generate --spec project.yml | tee "$report/xcodegen.log"
xcodebuild -project iumrahBusiness.xcodeproj -scheme iumrahBusiness \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$tmp/derived" -resultBundlePath "$report/ios-release.xcresult" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | tee "$report/ios-release.log"
echo "PASS: unsigned iOS Release compile. TestFlight archive, signing and device operation still require separate verification."
