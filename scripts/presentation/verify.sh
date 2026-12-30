#!/usr/bin/env bash
set -eu
API="$(cd "${1:?provide the path to the backend repository}" && pwd)"
cd "$(dirname "$0")/../.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
swiftc -swift-version 5 -D DEBUG Sources/Models/PresentationModels.swift \
  Sources/Networking/PresentationClient.swift Sources/App/PresentationStore.swift \
  scripts/presentation/Verify.swift -o "$temp/probe"
PRESENTATION_PROBE="$temp/probe" node "$API/presentation/check.cjs"
