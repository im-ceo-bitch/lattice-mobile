import Foundation

/// Only whitelisted, read-only workspace projections are eligible. All payment,
/// sale status, passport/PDF, OTP and invitation-secret requests bypass storage.
enum AgencyReadPolicy: Sendable { case cached, reload, accessProof }

/// One instance per authenticated company lease; copied API facades share it.
/// Bounded RAM, monotonic freshness, no disk, no automatic write retries.
actor AgencyReadRepository {
    typealias Path = [String]
    private struct Entry {
        let data: Data
        let storedAt: TimeInterval
        var touchedAt: TimeInterval
    }
    private struct Flight {
        let id: UUID
        let generation: UUID?
        let task: Task<Data, Error>
    }
    private let clock: @Sendable () -> TimeInterval
    private var entries: [Path: Entry] = [:]
    private var flights: [Path: Flight] = [:]
    private var revisions: [Path: UUID] = [:]
    private var writes: [Path: Int] = [:]
    private var closed = false
    private let maximumEntries = 24
    private let maximumBytes = 8 * 1024 * 1024

    init(clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    static func lifetime(_ path: Path) -> TimeInterval? {
        if path == ["organizations"] { return 30 }
        guard path.count == 3, path[0] == "organizations" else { return nil }
        switch path[2] {
        case "branding": return 120
        case "team", "draft": return 60
        case "planning": return 30
        default: return nil
        }
    }

    /// Invalidate only projections a mutation can change. Even an uncertain HTTP
    /// result may be committed on the server, so never keep the old projection.
    static func affected(by path: Path) -> Set<Path> {
        let directory = ["organizations"]
        if path == directory || path == ["accept"] { return [directory] }
        guard path.count >= 2, path[0] == "organizations" else { return [] }
        let prefix = Array(path.prefix(2))
        if path.count == 2 { return [directory] }
        switch path[2] {
        case "branding": return [directory, prefix + ["branding"]]
        case "team", "invites", "finance": return [directory, prefix + ["team"]]
        case "draft": return [prefix + ["draft"]]
        case "planning": return [prefix + ["planning"]]
        default: return []
        }
    }

    func checkpoint(for path: Path) throws -> UUID? {
        guard !closed, Self.lifetime(path) != nil, writes[path, default: 0] == 0 else {
            throw CancellationError()
        }
        return revisions[path]
    }

    func validate(_ checkpoint: UUID?, for path: Path) throws {
        guard try self.checkpoint(for: path) == checkpoint else { throw CancellationError() }
    }

    func read(_ path: Path, policy: AgencyReadPolicy,
              load: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        guard !closed, writes[path, default: 0] == 0, let ttl = Self.lifetime(path) else {
            throw CancellationError()
        }
        // A pre-background flight or a cached directory is not evidence of
        // current permission. Keep this probe separate from presentation reads.
        if case .accessProof = policy {
            guard path == ["organizations"] else { throw CancellationError() }
            let version = revisions[path]
            let fresh = try await load()
            try Task.checkCancellation()
            try validate(version, for: path)
            return fresh
        }
        let flight: Flight
        if let existing = flights[path] {
            flight = existing
        } else {
            let now = clock()
            if case .cached = policy, var entry = entries[path], now - entry.storedAt < ttl {
                entry.touchedAt = now
                entries[path] = entry
                return entry.data
            }
            entries[path] = nil // An unsuccessful revalidation must not resurrect a prior cache hit.
            let started = Flight(id: UUID(), generation: revisions[path],
                                 task: Task { try await load() })
            flights[path] = started
            flight = started
        }
        do {
            let data = try await flight.task.value
            guard !closed, !flight.task.isCancelled, revisions[path] == flight.generation,
                  writes[path, default: 0] == 0 else { throw CancellationError() }
            if flights[path]?.id == flight.id {
                flights[path] = nil
                insert(data, path: path)
            }
            try Task.checkCancellation()
            return data
        } catch {
            if flights[path]?.id == flight.id { flights[path] = nil }
            throw error
        }
    }

    private func insert(_ data: Data, path: Path) {
        guard data.count <= maximumBytes else { return }
        entries[path] = nil
        let now = clock()
        while entries.count >= maximumEntries || entries.values.reduce(0, { $0 + $1.data.count }) > maximumBytes - data.count {
            guard let oldest = entries.min(by: { $0.value.touchedAt < $1.value.touchedAt })?.key else { break }
            entries[oldest] = nil
        }
        entries[path] = Entry(data: data, storedAt: now, touchedAt: now)
    }

    private func invalidate(_ path: Path) {
        revisions[path] = UUID()
        entries[path] = nil
        flights.removeValue(forKey: path)?.task.cancel()
    }

    func beginMutation(_ paths: Set<Path>) {
        guard !closed else { return }
        for path in paths {
            writes[path, default: 0] += 1
            invalidate(path)
        }
    }

    func endMutation(_ paths: Set<Path>) {
        guard !closed else { return }
        for path in paths {
            invalidate(path)
            let remaining = max(0, writes[path, default: 0] - 1)
            if remaining == 0 { writes[path] = nil } else { writes[path] = remaining }
        }
    }

    func invalidateOrganization(_ id: String) {
        guard !closed else { return }
        // A changed role/tenant must never reuse projections from prior authority.
        for kind in ["branding", "team", "draft", "planning"] {
            invalidate(["organizations", id, kind])
        }
    }

    func close() {
        closed = true
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        entries.removeAll()
        revisions.removeAll()
        writes.removeAll()
    }
}
