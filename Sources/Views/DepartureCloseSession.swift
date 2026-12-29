import Foundation
import Observation

/// No polling or persistent cache. A single command returns the next complete
/// snapshot, including the new revision and audit event.
@MainActor @Observable
final class DepartureCloseSession {
    typealias Request = @MainActor (DepartureClose.Change?) async throws -> DepartureClose
    private let organization: String
    private let actor: String
    private let departure: String
    private let owner: Bool
    private let lease: @MainActor () -> Bool
    private let request: Request
    private var epoch = UUID()
    private var writing = false
    private(set) var snapshot: DepartureClose?
    private(set) var busy = false
    private(set) var denied = false
    private(set) var needsReload = false
    private(set) var message: String?
    private(set) var feedback = 0
    var current: Bool { !denied && lease() }
    var ready: Bool { current && snapshot != nil && !busy && !needsReload }

    convenience init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, id: String,
                     valid: @escaping @MainActor () -> Bool) {
        self.init(organization: org.id, actor: client.uid, departure: id, owner: org.role == .owner,
                  valid: { org.managesDepartureWork && valid() }) { command in
            let body = try command.map { try JSONEncoder().encode($0) }
            return try await client.masterRequest(command == nil ? "GET" : "POST", org: org,
                                                  path: ["departure-close", id.uppercased()], body: body)
        }
    }

    init(organization: String, actor: String, departure: String, owner: Bool,
         valid: @escaping @MainActor () -> Bool, request: @escaping Request) {
        self.organization = organization
        self.actor = actor
        self.departure = departure
        self.owner = owner
        lease = valid
        self.request = request
    }

    func suspendReads() {
        if busy && !writing {
            epoch = UUID()
            busy = false
        }
    }

    func clear() {
        epoch = UUID()
        writing = false
        snapshot = nil
        busy = false
        needsReload = false
        if !denied { message = nil }
    }

    func dismissValidation() {
        if !denied && !needsReload { message = nil }
    }

    @discardableResult
    func run(_ command: DepartureClose.Change? = nil) async -> Bool {
        guard current, !busy, !Task.isCancelled, UUID(uuidString: departure) != nil else { return false }
        if let command {
            guard ready, let snapshot else { return false }
            guard snapshot.revision == command.revision, snapshot.stamp == command.stamp,
                  snapshot.allows(command.action, issueID: command.reference) else {
                conflict()
                return false
            }
        }
        let token = epoch
        busy = true
        writing = command != nil
        defer {
            if epoch == token {
                busy = false
                writing = false
            }
        }
        do {
            let result = try await request(command)
            guard epoch == token else { return false }
            guard current else { clear(); return false }
            if Task.isCancelled && command == nil { return false }
            guard result.valid(organization: organization, actor: actor, departure: departure, owner: owner) else {
                clear()
                message = "Не удалось сверить выезд и права доступа. Обновите данные."
                needsReload = true
                return false
            }
            if let command {
                guard result.revision > command.revision,
                      result.history.contains(where: {
                          $0.id == command.id && $0.actorID == actor && $0.action == command.action
                      }) else {
                    needsReload = true
                    message = "Проверьте историю выезда. Не удалось сверить запись с подтверждением сервера."
                    return false
                }
                feedback += 1
            } else if let previous = snapshot, previous.revision > result.revision {
                conflict()
                return false
            }
            if result != snapshot { snapshot = result }
            needsReload = false
            message = nil
            return true
        } catch {
            guard epoch == token else { return false }
            guard current else { clear(); return false }
            if Task.isCancelled && command == nil { return false }
            reject(error, writing: command != nil)
            return false
        }
    }

    private func conflict() {
        needsReload = true
        message = "Данные выезда изменились. Обновите их и проверьте перед подтверждением."
    }

    private func reject(_ error: Error, writing: Bool) {
        let rejected = error as? AgencySalesContract.Rejected
        if let fault = error as? KeplerOrganizations.Fault, fault == .login || fault == .denied {
            denied = true
        }
        if denied || rejected?.status == 403 || rejected?.status == 404 {
            denied = true
            clear()
            message = "Доступ к этому выезду закрыт."
        } else if rejected?.code == "DEPARTURE_NOT_MANUAL" || rejected?.code == "DEPARTURE_PLAN_REQUIRED" {
            clear()
            message = rejected?.code == "DEPARTURE_NOT_MANUAL"
                ? "Проведение выезда доступно при самостоятельной работе с поставщиками."
                : "Сначала сохраните план работ в календаре выездов."
        } else if rejected?.status == 409 {
            conflict()
        } else if writing && rejected?.status == 422 {
            message = "Проверьте основание, сумму и привязку к продаже этого выезда."
        } else if rejected?.status == 429 {
            message = "Слишком много запросов. Повторите чуть позже."
        } else {
            needsReload = true
            message = writing
                ? "Сервер не подтвердил запись. Обновите данные и проверьте историю перед повтором."
                : "Не удалось загрузить выезд. Проверьте подключение и повторите."
        }
    }
}
