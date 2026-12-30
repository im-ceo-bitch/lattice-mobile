#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
capture="${1:?Provide the synthetic SALE_SANDBOX_CAPTURE file from tests/active_sale_sandbox_http.py}"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
swiftc -swift-version 5 -parse-as-library Sources/Models/BusinessActiveSale.swift \
  Sources/Models/ActiveSalePortal.swift Tests/TechnicalFoundation/ActiveSaleSandboxWire.swift \
  -o "$temp/probe"
"$temp/probe" "$capture"
