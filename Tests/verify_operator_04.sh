#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B -m unittest discover -s Tests/Architecture
command -v xcrun >/dev/null || { echo 'Missing xcrun. Native checks pending.' >&2; exit 2; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
{
  echo 'import Foundation'
  sed -n '/^enum StaffRecoveryInput {/,/^}/p' Sources/Networking/APIClient+StaffRecovery.swift
  sed -n '/^struct OperatorSetup: /,/^}/p' Sources/Models/OperatorSetup.swift
  cat Shared/KeplerEndpointPolicy.swift Sources/Core/AgencyIdentityPolicy.swift
  echo
  cat Sources/Models/BusinessCapacityPlan.swift
  echo
  sed -n '/^enum BusinessPlanningSource:/,/^private struct BusinessPlanningFile/{ /^private struct BusinessPlanningFile/d; p; }' Sources/Models/BusinessTourPlanning.swift
  sed -n '/^struct BusinessServerDepartureValidation: /,/^}/p' Sources/Networking/APIClient+OperatorValidation.swift
  sed -n '/^enum BusinessBoundedResponse {/,/^}/p' Sources/Networking/AgencyIdentityTransport.swift
  cat Sources/Networking/AgencyReadRepository.swift Sources/Models/BusinessActiveSale.swift Sources/Models/ActiveSalePortal.swift Sources/Models/AgencyFinance.swift Sources/Models/JourneyWork.swift
  echo
  cat Sources/Models/AgencyLogisticsDraft.swift Sources/Models/AgencyManagementContract.swift
  echo
  cat Sources/Models/AgencyPlanningContract.swift Sources/Models/AgencySalesContract.swift Sources/Models/AgencyGroupContract.swift Sources/Models/AgencyConnectContract.swift Sources/Models/AgencyLogisticsContract.swift Sources/Networking/KeplerOrganizations.swift
  echo
  sed -n '/^struct DemoClosing {/,/^}/p' Sources/Views/OperatorPresentation.swift
  sed -n '/^struct OperatorFinanceLine: /,/^}/p' Sources/Views/OperatorFinanceView.swift
  cat <<'SWIFT'
var demo = DemoClosing()
for n in 0...7 {
    precondition(demo.stage.rawValue == n)
    demo.advance()
}
precondition(demo.stage == .repeated && demo.stage.next == nil)
var profile = OperatorSetup()
profile.logo = Data([1,2,3])
profile.country = "UZ"
profile.name = " Safa "
let bytes = try JSONEncoder().encode(KeplerOrganizations.Transfer(profile))
let payload = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
precondition(payload["logo"] == nil && payload["versionID"] == nil && payload["name"] as? String == "Safa")
let member = try JSONDecoder().decode(KeplerOrganizations.Member.self, from: Data(#"{"member":null,"id":"a","recipient":"m@example.invalid","role":"operator","expiry":1500,"version":1}"#.utf8))
precondition(member.member == nil && member.role == .operatorRole)
struct BookingDetailResponse {
    enum Status { case completed, cancelled, open
        var isCompleted: Bool { self != .open }
    }
    struct Booking { let id = "b", travelerCount = 2; var bookingDisplayNumber: String?; var status = Status.open }
    struct Operation { let tripStatus: Status }
    struct Review { var reconciliationRequired = false, reconciled = false, historicalConfirmed = false; var dueCents: Int? = 200; var paidCents = 150 }
    struct Checkout { var paymentReview: Review? = Review() }
    struct Cancellation { var historicalUnverified = false, paidCents = 150, refundedCents = 0 }
    struct Close { let paidCents = 150, refundedCents = 20, retainedCents = 130, expenseCents = 140, netCents = -10 }
    struct Center { var cancellation: Cancellation?; var financialClose: Close? }
    struct Pricing { let currency: String }
    var booking = Booking()
    var operation: Operation?
    var checkout: Checkout? = Checkout()
    var operationsCenter: Center? = Center()
    var pricingLines = [Pricing]()
    var pricingReport: Pricing?
    var pricingOverride: Pricing?
}
var detail = BookingDetailResponse()
precondition(OperatorFinanceLine(detail).paid == nil)
detail.pricingReport = .init(currency: "USD")
let line = OperatorFinanceLine(detail)
precondition(line.paid == 150 && line.balance == 50 && line.refunded == nil)
detail.booking.status = .completed
precondition(OperatorFinanceLine(detail).needsReview && !OperatorFinanceLine(detail).closed)
detail.operationsCenter?.financialClose = .init()
precondition(OperatorFinanceLine(detail).net == -10 && OperatorFinanceLine(detail).closed)
detail.operationsCenter?.cancellation = .init()
precondition(OperatorFinanceLine(detail).disputed)
detail.operationsCenter?.cancellation = nil
detail.pricingOverride = .init(currency: "SAR")
precondition(OperatorFinanceLine(detail).disputed && OperatorFinanceLine(detail).paid == nil)
detail.pricingOverride = nil
detail.checkout?.paymentReview?.reconciliationRequired = true
precondition(OperatorFinanceLine(detail).net == nil)
print("Operator 04 value checks passed")
SWIFT
} > "$tmp/main.swift"
xcrun swiftc -swift-version 5 "$tmp/main.swift" -o "$tmp/operator-04"
"$tmp/operator-04"
bash Tests/verify_operator_03.sh
