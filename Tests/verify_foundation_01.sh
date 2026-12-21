#!/bin/bash
# Local only. No signing, publishing, or device access.
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in xcrun xcodegen xcodebuild python3; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
python3 -B -m unittest discover -s Tests/Architecture -p test_foundation_audit_01.py
# Run production validation types in isolation without accessing real user data.
{
  echo 'import Foundation'
  sed -n '/^enum StaffRecoveryInput {/,/^}/p' Sources/Networking/APIClient+StaffRecovery.swift
  sed -n '/^struct OperatorSetup: /,/^}/p' Sources/Models/OperatorSetup.swift
  cat <<'SWIFT'
var a = OperatorSetup()
precondition(!a.issues.isEmpty)
a.name = " Safa "
a.country = "UZ"
a.email = "team@example.org"
a.capacity = "50"
a.slug = "safa-umrah"
precondition(a.trimmedName == "Safa" && a.issues.isEmpty)
for label in ["a","safa-umrah",String(repeating:"a",count:63)] {
    a.slug = label
    precondition(a.slugValid)
}
for label in ["a-","-safa","Safa","safa.test",String(repeating:"a",count:64)] {
    a.slug = label
    precondition(!a.slugValid)
}
a.slug = ""
for bad in ["0","-1","2.5","12a"] {
    a.capacity = bad
    precondition(!a.issues.isEmpty)
}
a.capacity = "1"
a.email = "test@@example.org"
precondition(!a.issues.isEmpty)
a.versionID = UUID()
a.logo = Data([1,2,3])
let restored = try JSONDecoder().decode(OperatorSetup.self,from: JSONEncoder().encode(a))
precondition(restored == a)
print("Draft checks passed")
SWIFT
} > "$tmp/main.swift"
xcrun --sdk macosx swiftc "$tmp/main.swift" -o "$tmp/check"
"$tmp/check"
mkdir "$tmp/app"
cp -R Sources Resources ClientConfigurator Shared Tests project.yml "$tmp/app/"
cd "$tmp/app"
xcodegen generate
for dest in 'generic/platform=iOS Simulator' 'generic/platform=macOS,variant=Mac Catalyst'; do
  xcodebuild -project iumrahBusiness.xcodeproj -scheme iumrahBusiness -configuration Debug -destination "$dest" -derivedDataPath "$tmp/derived" CODE_SIGNING_ALLOWED=NO build
done
