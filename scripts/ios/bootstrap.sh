#!/bin/bash
set -euo pipefail
version=2.49.1
dir="$HOME/Library/Caches/LatticeMobile/XcodeGen/$version"
bin="$dir/xcodegen/bin/xcodegen"
if [[ -x "$bin" ]] && [[ "$("$bin" --version)" == "Version: $version" ]]; then exit 0; fi
mkdir -p "$(dirname "$dir")"
tmp=$(mktemp -d "$(dirname "$dir")/install.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
digest=$(gh api "repos/yonaskolb/XcodeGen/releases/tags/$version" --jq '.assets[] | select(.name=="xcodegen.zip") | .digest')
gh release download "$version" -R yonaskolb/XcodeGen -p xcodegen.zip -D "$tmp"
actual=$(shasum -a 256 "$tmp/xcodegen.zip" | cut -d' ' -f1)
[[ "sha256:$actual" == "$digest" ]]
unzip -q "$tmp/xcodegen.zip" -d "$tmp/package"
[[ "$("$tmp/package/xcodegen/bin/xcodegen" --version)" == "Version: $version" ]]
mv "$tmp/package" "$dir"
