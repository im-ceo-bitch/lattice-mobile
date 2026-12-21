#!/bin/bash
# Opt-in unsigned QA on an Apple host. No signing material, deploy or upload.
# Generate the Xcode project and all build outputs in a temporary copy.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Requires macOS + Xcode + XcodeGen + Swift + Python 3. No build attempted." >&2
  exit 2
fi
if [[ "$#" -gt 2 || ( "$#" -gt 0 && ( "$1" != --simulator-id || "$#" -ne 2 ) ) ]]; then
  echo "Usage: $0 [--simulator-id UDID]" >&2
  exit 2
fi
for tool in swiftc xcodebuild xcodegen python3; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
if [[ "$#" -eq 2 && ! "$2" =~ ^[0-9A-Fa-f-]{36}$ ]]; then
  echo "Invalid simulator identifier" >&2
  exit 2
fi
cd "$root"
bash scripts/verify_business_foundation.sh --require-swift
python3 -B scripts/verify_business_brand.py
tmp="$(mktemp -d "${TMPDIR:-/tmp}/iumrah-business-qa.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
# Only target inputs. Do not copy Signing, .git, CI configuration or old ZIPs.
for item in project.yml Sources Shared Resources ClientConfigurator Tests; do
  cp -R "$root/$item" "$tmp/"
done
cd "$tmp"
xcodegen generate --spec project.yml
common=(-project iumrahBusiness.xcodeproj -scheme iumrahBusiness -configuration Debug CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
xcodebuild "${common[@]}" -destination 'generic/platform=iOS Simulator' -derivedDataPath "$tmp/ios" build
xcodebuild "${common[@]}" -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath "$tmp/catalyst" build
if [[ "$#" -eq 2 ]]; then
  xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$2" -derivedDataPath "$tmp/ios-test" test
else
  echo "Simulator XCTest not requested; provide --simulator-id to run it."
fi
echo "Native unsigned compile gates passed. Live backend, device UX and TestFlight acceptance remain separate."
