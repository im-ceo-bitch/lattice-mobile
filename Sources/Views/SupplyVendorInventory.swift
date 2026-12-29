import Foundation
import Observation

/// Only the provider's own listings are retained. The server returns these
/// first (including archived entries), before any public or contract offers.
@Observable @MainActor
final class SupplyVendorInventory {
    enum Reply {
        case page(SupplyDesk.Catalog)
        case saved(SupplyDesk.Saved)
    }

    private final class Cursor { var page = 0 }
    private let cursor: Cursor
    let store: PartnerDirectoryStore
    let session: SupplySession<Reply, SupplyVendor.Publication>
    private(set) var items: [SupplyDesk.Stock] = []
    private(set) var more = false
    private(set) var verified = false
    private(set) var loaded = false
    private let owner: Bool
    private var page = 0

    init(store: PartnerDirectoryStore) {
        self.store = store
        let org = store.org
        let uid = store.client.uid
        let owner = org.role == .owner
        let cursor = Cursor()
        self.cursor = cursor
        self.owner = owner
        session = SupplySession(valid: { store.authorized && uid == store.client.uid }, validate: { reply, command in
            switch (reply, command) {
            case (.page(let page), nil): return page.valid(org: org.id, actor: uid, owner: owner)
            case (.saved(let result), .some(let command)):
                return result.valid(org: org.id, actor: uid) && command.matches(result.stock)
            default: return false
            }
        }, request: { command in
            var path = ["supply", "catalog"]
            if let command {
                let response: SupplyDesk.Saved = try await store.client.masterRequest(
                    "POST", org: org, path: path, body: JSONEncoder().encode(command))
                return .saved(response)
            }
            if cursor.page > 0 { path.append(String(cursor.page)) }
            let response: SupplyDesk.Catalog = try await store.client.masterRequest("GET", org: org, path: path)
            return .page(response)
        })
    }

    var mayPublish: Bool { owner && verified && session.ready }
    func clear() {
        session.clear()
        items = []
        page = 0
        more = false
        verified = false
        loaded = false
    }

    func load(force: Bool = false, next: Bool = false) async {
        guard session.current, !session.busy, next ? more : force || !loaded else { return }
        cursor.page = next ? page + 1 : 0
        guard await session.load(force: force || next),
              case .page(let response)? = session.snapshot, session.current else { return }
        let mine = response.items.filter { $0.supplier == response.org }
        // Page boundaries may shift after edits on another device.
        if next {
            for item in mine {
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    if items[index].revision < item.revision { items[index] = item }
                } else { items.append(item) }
            }
        } else { items = mine }
        verified = response.verified
        loaded = true
        page = cursor.page
        more = response.more && mine.count == response.items.count && !mine.isEmpty
    }

    func save(_ command: SupplyVendor.Publication) async -> Bool {
        guard mayPublish else { return false }
        guard await session.submit(command) else { return false }
        return reconcile()
    }

    func retry() async -> Bool {
        guard await session.retry() else { return false }
        return reconcile()
    }

    private func reconcile() -> Bool {
        guard case .saved(let response)? = session.snapshot, session.current else { return false }
        items.removeAll { $0.id == response.stock.id }
        items.insert(response.stock, at: 0)
        return true
    }
}
