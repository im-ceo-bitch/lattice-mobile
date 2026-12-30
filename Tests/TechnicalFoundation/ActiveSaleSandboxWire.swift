import Foundation

/// Offline contract validation. Input is the synthetic capture produced by
/// tests/active_sale_sandbox_http.py, never an export from a customer ledger.
@main
struct ActiveSaleSandboxWire {
    static func main() throws {
        let lines = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n")
        var closed: Set<SaleFulfillmentMode> = []
        var previous: [String: ActiveSaleDetail] = [:]
        for line in lines {
            let data = Data(line.utf8)
            let detail = try JSONDecoder().decode(ActiveSaleDetail.self, from: data)
            guard detail.consistent, let ledger = detail.sandbox, let mode = detail.sale.sandboxMode else {
                fatalError("Inconsistent server detail")
            }
            let sale = detail.sale
            if let prev = previous[sale.id], let event = ledger.history.last {
                precondition(prev.sandbox?.allowed.contains(event.action) == true)
                precondition(prev.sale.revision + 1 == sale.revision)
                let command = SaleSandbox.Command(event.action, revision: prev.sale.revision,
                                                  amount: event.amountMinor, slot: event.slot)
                let encoded = try JSONEncoder().encode(command)
                let body = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
                precondition(body["action"] as? String == event.action.rawValue)
                precondition(body.count == 3 + (event.slot == nil ? 0 : 1) + (event.amountMinor == nil ? 0 : 1))
            }
            previous[sale.id] = detail
            if ledger.phase == .closed {
                closed.insert(mode)
                precondition(ledger.settledMinor + ledger.profitMinor == sale.totalMinor)
                precondition(detail.formsReady)
            }
            var untrusted = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            untrusted.removeValue(forKey: "sandbox")
            let altered = try JSONSerialization.data(withJSONObject: untrusted)
            let partial = try JSONDecoder().decode(ActiveSaleDetail.self, from: altered)
            precondition(!partial.consistent)
        }
        precondition(closed == Set(SaleFulfillmentMode.allCases))
        print("PASS \(lines.count) authenticated HTTP snapshots matched the Swift model and command encodings.")
    }
}
