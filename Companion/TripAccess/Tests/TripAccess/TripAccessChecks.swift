// Compile as a separate command with TripAPI.swift. No remote calls.
import Foundation

@main struct TripAccessChecks {
    static func main() throws {
        let link = "https://iumrah.app/connect#invite=" + String(repeating: "k", count: 43)
        let first = TripInvite(url: URL(string: link)!)
        precondition(first != nil && first!.sameLink(as: TripInvite(url: URL(string: link)!)!))
        for url in [
            link + "_", link + "?a", link.replacingOccurrences(of: "/connect", with: "/connect?x=1"),
            link.replacingOccurrences(of: "iumrah.app", with: "other.invalid"),
            link.replacingOccurrences(of: "iumrah.app", with: "login@iumrah.app"),
            link.replacingOccurrences(of: "https:", with: "http:"),
            link.replacingOccurrences(of: "/connect", with: "/connect/"),
            link.replacingOccurrences(of: "/connect", with: "/co%6Enect")
        ] { precondition(TripInvite(url: URL(string: url)!) == nil) }

        var queue = TripInvitationQueue()
        let a = URL(string: link)!
        let b = URL(string: link.replacingOccurrences(of: "kkk", with: "bbb"))!
        queue.receive(a)
        let activeID = queue.current?.id
        queue.receive(a)
        precondition(queue.current?.id == activeID && queue.pending == nil)
        queue.receive(b)
        let pendingID = queue.pending?.id
        queue.receive(b)
        queue.receive(a)
        precondition(queue.current?.id == activeID && queue.pending?.id == pendingID && pendingID != nil)
        queue.dismissed()
        precondition(queue.current?.sameLink(as: TripInvite(url: b)!) == true && queue.pending == nil)
        queue.dismissed()
        precondition(queue.current == nil)

        func valid(_ total: Int, _ paid: Int, _ due: Int, _ currency: String = "USD") -> Bool {
            TripStatus(totalMinor: total, paidMinor: paid, dueMinor: due, expires: 1, currency: currency, journey: nil).valid
        }
        precondition(valid(450000,300000,150000))
        precondition(valid(450000,450000,0))
        precondition(!valid(450000,300000,0))
        precondition(!valid(450000,460000,-10000))
        precondition(!valid(450000,0,450000,"EUR"))
        print("Trip invitation and payment invariants passed")
    }
}
