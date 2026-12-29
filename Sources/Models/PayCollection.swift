import Foundation

/// Only booked receipts reduce the USD amount due. A capture, pending
/// refund or open dispute separately describes evidence from Payments.
struct PayCollection: Decodable, Equatable, Sendable {
    enum Action: String, Codable, Sendable {
        case create, refresh, renew, reconcile, capture

        var title: String {
            switch self {
            case .create: return "Создать ссылку и QR"
            case .refresh: return "Проверить в iUmrah Pay"
            case .renew: return "Обновить ссылку"
            case .reconcile: return "Сверить с выпиской"
            case .capture: return "Подтвердить списание"
            }
        }
    }

    struct Command: Encodable, Equatable, Sendable, Identifiable {
        let id: String
        let action: Action
        let revision: Int
        let amountMinor: Int?
        let statementID: String?

        fileprivate init(action: Action, revision: Int, amount: Int?, statement: String?) {
            id = UUID().uuidString.lowercased()
            self.action = action
            self.revision = revision
            amountMinor = amount
            statementID = statement
        }
    }

    enum Status: String, Decodable, Sendable {
        case preparing, open, review, captured, settled, refundPending, refunded, dispute, reversed, failed
        var title: String {
            switch self {
            case .preparing: return "Готовим платёж"
            case .open: return "Ожидаем оплату"
            case .review: return "Платёж на проверке"
            case .captured: return "Ожидаем сверку с банком"
            case .settled: return "Зачисление подтверждено"
            case .refundPending: return "Возврат на проверке"
            case .refunded: return "Выполнен возврат"
            case .dispute: return "Открыт спор"
            case .reversed: return "Списание по спору учтено"
            case .failed: return "Оплата не прошла"
            }
        }
    }

    struct ReturnCase: Decodable, Identifiable, Equatable, Sendable {
        enum Kind: String, Decodable, Sendable { case refund, dispute }
        let id: String
        let kind: Kind
        let status: String
        let amountMinor, revision: Int

        var title: String { kind == .refund ? "Возврат" : "Спор" }
        var detail: String {
            switch (kind, status) {
            case (.refund, "requested"): return "Запрошен"
            case (.refund, "approved"): return "Одобрен"
            case (.refund, "claimed"), (.refund, "pending"): return "В обработке"
            case (.refund, "succeeded"): return "Подтверждён"
            case (.refund, "failed"): return "Не выполнен"
            case (.refund, "canceled"): return "Отменён"
            case (.dispute, "opened"): return "Открыт"
            case (.dispute, "debited"): return "Сумма списана"
            case (.dispute, "lost"): return "Решение в пользу клиента"
            case (.dispute, "won"): return "Решение в пользу компании"
            case (.dispute, "recovered"): return "Средства восстановлены"
            default: return "На проверке"
            }
        }
    }

    struct Item: Decodable, Identifiable, Equatable, Sendable {
        let id: String
        let status: Status
        let amountMinor, onlineMinor, refundedMinor, capturedMinor, disputedMinor: Int
        let updated: Int
        let expires: Int?
        let url: String?
        let returns: [ReturnCase]

        // A recovered dispute may produce a second credit. Gross cumulative
        // credits may exceed the face value, but the net never can.
        var netMinor: Int { onlineMinor - refundedMinor }

        /// Bind origin, exact path and fragment to the displayed payment.
        func paymentLink(at now: Int) -> URL? {
            guard status == .open, let expires, now < expires, let url,
                  let key = UUID(uuidString: id)?.uuidString.lowercased() else { return nil }
            let prefix = "https://iumrah-backend.helloiumrah.workers.dev/api/business/v1/pay#" + key + "."
            guard url.hasPrefix(prefix), url.utf8.count == prefix.utf8.count + 43,
                  url.utf8.suffix(43).allSatisfy({
                      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
                  }), let link = URL(string: url), link.absoluteString == url else { return nil }
            return link
        }

        func valid(total: Int, paid: Int, now: Int) -> Bool {
            guard UUID(uuidString: id) != nil, (1...total).contains(amountMinor),
                  (0...FinanceAmount.maxMinor).contains(onlineMinor),
                  (0...onlineMinor).contains(refundedMinor),
                  (0...min(paid, amountMinor)).contains(netMinor),
                  (0...amountMinor).contains(capturedMinor),
                  (0...amountMinor).contains(disputedMinor),
                  (1...now).contains(updated),
                  expires.map({ (1...253_402_300_799).contains($0) }) ?? true,
                  url == nil || paymentLink(at: now) != nil,
                  Set(returns.map { $0.id.lowercased() }).count == returns.count else { return false }
            return returns.allSatisfy {
                UUID(uuidString: $0.id) != nil && !$0.status.isEmpty &&
                (1...amountMinor).contains($0.amountMinor) && $0.revision >= 0
            }
        }
    }

    let ok: Bool
    let org, uid, saleID: String
    let now, revision: Int
    let enabled, sandbox, owner: Bool
    let totalMinor, paidMinor, dueMinor: Int
    let allowed: [Action]
    let item: Item?
    let issue: String?
    var reductionMinor: Int? = nil
    var netTotalMinor: Int { totalMinor - (reductionMinor ?? 0) }

    func valid(org organization: String, actor: String, sale: String, isOwner: Bool) -> Bool {
        guard ok, sandbox, org == organization, uid == actor, owner == isOwner,
              !org.isEmpty, !uid.isEmpty, UUID(uuidString: sale) != nil, saleID == sale,
              (1...253_402_300_799).contains(now), revision >= 0,
              (1...500_000_000).contains(totalMinor), (0...totalMinor).contains(reductionMinor ?? 0),
              (0...netTotalMinor).contains(paidMinor), netTotalMinor - paidMinor == dueMinor,
              Set(allowed).count == allowed.count,
              (revision == 0) == (item == nil),
              item?.valid(total: totalMinor, paid: paidMinor, now: now) ?? true,
              enabled || (allowed.isEmpty && item?.url == nil),
              !allowed.contains(.create) || (dueMinor > 0 && item == nil),
              item != nil || allowed.allSatisfy({ $0 == .create }),
              owner || (!allowed.contains(.capture) && !allowed.contains(.reconcile)),
              !allowed.contains(.capture) || item?.status == .review,
              !allowed.contains(.renew) || (item?.status == .open && (item?.expires ?? Int.max) <= now),
              !allowed.contains(.reconcile) || item?.capturedMinor == item?.amountMinor else { return false }
        if item?.url != nil {
            guard item?.amountMinor == dueMinor, issue != "CASH_MISMATCH", issue != "CLOSED",
                  !allowed.contains(.capture) else { return false }
        }
        return true
    }

    private func normalizedID(_ statement: String) -> String? {
        let input = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: input), uuid.uuidString.lowercased() == input.lowercased() else { return nil }
        return uuid.uuidString.lowercased()
    }

    func permits(_ action: Action, statement: String = "") -> Bool {
        guard enabled, sandbox, allowed.contains(action) else { return false }
        if action == .reconcile { return owner && normalizedID(statement) != nil }
        if action == .capture { return owner }
        return true
    }

    func command(_ action: Action, statement: String = "") -> Command? {
        guard permits(action, statement: statement) else { return nil }
        return Command(action: action, revision: revision, amount: action == .create ? dueMinor : nil,
                       statement: action == .reconcile ? normalizedID(statement) : nil)
    }

    var explanation: String? {
        if allowed.contains(.capture) && issue == "CHECK_REQUIRED" { return nil }
        switch issue {
        case "DISABLED": return "Для этой компании приём через iUmrah Pay пока отключён."
        case "LEGACY": return "По этой брони уже создан тестовый график. Сначала сверьте его в Payments."
        case "CASH_MISMATCH": return "Сумма в кассе изменилась. Сверьте журнал с платежом до следующего действия."
        case "PREPARE_UNKNOWN": return "Нет ответа о создании платежа. Проверьте статус перед повторной попыткой."
        case "CHECK_REQUIRED": return "Нужна проверка в Payments. Дождитесь результата, прежде чем принимать оплату повторно."
        case "STATEMENT_MISMATCH": return "Выписка не подтверждает операцию. Сверьте счёт, сумму, валюту и номер операции."
        case "WAITING_FOR_BANK": return "Для зачисления нужна подтверждённая операция в выписке банка."
        case "CLOSED": return "Расчёты по выезду закрыты."
        case nil: return nil
        default: return "Сверьте операцию в Payments. Статус пока не подтверждён."
        }
    }
}
