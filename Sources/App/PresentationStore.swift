import Foundation
#if canImport(Combine)
import Combine
#endif

/// The hub is created after all three authenticated snapshots arrive. No
/// synthetic local success or default trip is shown when the server is down.
@MainActor
final class PresentationStore: ObservableObject {
    private let client: PresentationClient
    private let onDisconnect: @MainActor () -> Void
    @Published private var manual: DemoTrip
    @Published private var hybrid: DemoTrip
    @Published private var managed: DemoTrip
    @Published private(set) var busy: DemoMode?
    @Published private(set) var message: String?
    @Published private(set) var messageMode: DemoMode?
    @Published private var pending: Pending?

    private struct Pending {
        let mode: DemoMode
        let command: PresentationCommand
    }

    var pendingMode: DemoMode? { pending?.mode }
    var uncertain: Bool { pending != nil && busy == nil }

    private init(client: PresentationClient, trips: (DemoTrip, DemoTrip, DemoTrip),
                 onDisconnect: @escaping @MainActor () -> Void) {
        self.client = client
        self.manual = trips.0
        self.hybrid = trips.1
        self.managed = trips.2
        self.onDisconnect = onDisconnect
    }

    static func load(_ client: PresentationClient, onDisconnect: @escaping @MainActor () -> Void) async throws -> PresentationStore {
        async let manual = client.trip(.manual)
        async let hybrid = client.trip(.hybrid)
        async let managed = client.trip(.iumrah)
        let trips = try await (manual, hybrid, managed)
        return PresentationStore(client: client, trips: trips, onDisconnect: onDisconnect)
    }

    func trip(_ mode: DemoMode) -> DemoTrip {
        switch mode {
        case .manual: return manual
        case .hybrid: return hybrid
        case .iumrah: return managed
        }
    }

    private func install(_ trip: DemoTrip) {
        switch trip.mode {
        case .manual: manual = trip
        case .hybrid: hybrid = trip
        case .iumrah: managed = trip
        }
    }

    func disconnect() { onDisconnect() }

    func refresh(_ mode: DemoMode) async {
        guard busy == nil, pending == nil else { return }
        await perform(mode, command: nil)
    }

    func advance(_ mode: DemoMode, expectedRevision: Int) async {
        let current = trip(mode)
        guard busy == nil, pending == nil, expectedRevision == current.revision, let next = current.next else { return }
        await perform(mode, command: PresentationCommand(current, action: next))
    }

    func reset(_ mode: DemoMode) async {
        guard busy == nil, pendingMode == nil || pendingMode == mode else { return }
        await perform(mode, command: PresentationCommand(trip(mode), action: "reset"))
    }

    func retry() async {
        guard busy == nil, let pending else { return }
        await perform(pending.mode, command: pending.command)
    }

    func document(_ mode: DemoMode, kind: String) async throws -> Data {
        let current = trip(mode)
        guard (kind == "traveler" ? !current.reference.isEmpty : current.documents == 3) else { throw PresentationFailure.missingDocument }
        let bytes = try await client.document(mode, kind: kind, generation: current.generation)
        guard trip(mode).generation == current.generation else { throw PresentationFailure.missingDocument }
        return bytes
    }

    private func perform(_ mode: DemoMode, command: PresentationCommand?) async {
        busy = mode
        message = nil
        messageMode = nil
        pending = command.map { Pending(mode: mode, command: $0) }
        defer { busy = nil }
        do {
            do {
                install(try await client.trip(mode, command: command))
            } catch PresentationFailure.stale {
                // Another tap or session already committed. Read instead of
                // automatically applying a command to the next step.
                install(try await client.trip(mode))
                message = "Данные выезда изменились. Проверьте текущий шаг."
                messageMode = mode
            }
            pending = nil
        } catch PresentationFailure.unauthorized {
            pending = nil
            onDisconnect()
        } catch {
            messageMode = mode
            message = command == nil
                ? "Не удалось обновить выезд. Показаны последние полученные данные."
                : "Сервер не подтвердил результат. Проверьте операцию, чтобы продолжить без повторного списания."
        }
    }
}

