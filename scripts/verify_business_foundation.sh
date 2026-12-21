#!/bin/bash
# Offline checks. Does not sign, deploy, send a request, or launch an app.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---source-only}"
case "$mode" in
  --source-only|--require-swift) ;;
  *) echo "Usage: $0 [--source-only|--require-swift]" >&2; exit 2 ;;
esac
python3 -B scripts/verify_root_identity.py
python3 -B -m unittest discover -s Tests/Architecture
if [[ "$mode" == --source-only ]]; then
  echo "Source checks only; native Swift, Xcode and runtime validation not claimed."
  exit 0
fi
command -v swiftc >/dev/null || { echo "Swift compiler required" >&2; exit 2; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -parse-as-library Shared/KeplerEndpointPolicy.swift \
  Sources/Networking/BusinessPublicTransport.swift Tests/TechnicalFoundation/EndpointPolicyChecks.swift \
  -o "$tmp/endpoint-policy"
"$tmp/endpoint-policy"
swiftc -swift-version 5 -parse-as-library Sources/Networking/BusinessSessionMemoryCache.swift \
  Tests/Performance/BusinessSessionMemoryCacheTests.swift -o "$tmp/session-cache"
"$tmp/session-cache"
swiftc -swift-version 5 -parse-as-library Shared/KeplerEndpointPolicy.swift \
  Sources/Core/AgencyIdentityPolicy.swift Sources/Networking/AgencyIdentityTransport.swift \
  Tests/IdentityOrganization/AgencyIdentityChecks.swift -o "$tmp/agency-identity"
"$tmp/agency-identity"
python3 -B Tests/run_agency_planning_checks.py
swiftc -swift-version 5 -parse-as-library Sources/Models/AgencySalesContract.swift \
  Tests/AgencySales/AgencySalesChecks.swift -o "$tmp/agency-sales"
"$tmp/agency-sales"
swiftc -swift-version 5 -parse-as-library Sources/Models/AgencySalesContract.swift \
  Sources/Models/AgencyGroupContract.swift Sources/Models/AgencyConnectContract.swift Tests/AgencyGroup/AgencyGroupChecks.swift -o "$tmp/agency-group"
"$tmp/agency-group"
swiftc -swift-version 5 -parse-as-library Sources/Models/AgencySalesContract.swift \
  Sources/Models/AgencyGroupContract.swift Sources/Models/AgencyConnectContract.swift Sources/Models/AgencyLogisticsContract.swift \
  Sources/Models/AgencyLogisticsDraft.swift Tests/AgencyLogistics/AgencyLogisticsChecks.swift -o "$tmp/agency-logistics"
"$tmp/agency-logistics"
swiftc -swift-version 5 -parse-as-library Sources/Models/AgencySalesContract.swift \
  Sources/Models/AgencyGroupContract.swift Sources/Models/AgencyConnectContract.swift \
  Tests/AgencyConnect/AgencyConnectChecks.swift -o "$tmp/agency-connect"
"$tmp/agency-connect"
swiftc -swift-version 5 -parse-as-library Sources/Models/AgencySalesContract.swift \
  Sources/Models/AgencyGroupContract.swift Sources/Models/AgencyConnectContract.swift Sources/Models/AgencyManagementContract.swift \
  Tests/AgencyManagement/AgencyManagementChecks.swift -o "$tmp/agency-management"
"$tmp/agency-management"
echo "Offline native checks complete; build and device QA are separate."
