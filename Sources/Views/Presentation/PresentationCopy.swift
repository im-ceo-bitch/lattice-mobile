import Foundation

// The server owns the sequence. Only the labels are local.
extension DemoMode {
    var presentationTitle: String {
        AgencyDepartureWork.Mode(rawValue: rawValue)?.title ?? rawValue
    }

    var presentationSummary: String {
        switch self {
        case .manual: return "Агентство само оформляет и оплачивает все услуги."
        case .hybrid: return "Билеты агентство покупает напрямую, отели бронирует через iUmrah."
        case .iumrah: return "iUmrah оформляет семь услуг в пределах лимита владельца."
        }
    }

    var presentationIcon: String {
        switch self {
        case .manual: return "briefcase"
        case .hybrid: return "arrow.triangle.branch"
        case .iumrah: return "circle.grid.3x3.fill"
        }
    }
}

enum PresentationCopy {
    // Offer shown before a booking exists in scenario v1. The posted amounts
    // and closing balance are always read from the verified trip snapshot.
    static let packageMinor = 150_000

    static func usd(_ cents: Int) -> String {
        let precision = cents.isMultiple(of: 100) ? 0 : 2
        return (Decimal(cents) / 100).formatted(
            .currency(code: "USD").precision(.fractionLength(precision)).locale(Locale(identifier: "ru_RU"))
        )
    }

    static func date(_ day: Int) -> String {
        day > 0 ? AgencyDepartureWork.dateText(day) : "Дата уточняется"
    }

    static func receipt(_ action: String, mode: DemoMode) -> String {
        switch action {
        case "plan": return "План выезда сохранён"
        case "sale": return "Место забронировано"
        case "advance": return "Аванс принят в кассу"
        case "order": return mode == .manual ? "Счёт зарегистрирован" : "Заказ отправлен"
        case "approve": return "Поставщик подтвердил заказ"
        case "pay":
            switch mode {
            case .manual: return "Оплата поставщику записана"
            case .hybrid: return "Прямые расходы учтены, создан резерв"
            case .iumrah: return "Средства зарезервированы"
            }
        case "reconcile": return "Выписка сверена"
        case "documents": return "Документы выданы"
        case "gather": return "Участник отмечен на сборе"
        case "depart": return "Группа отправилась"
        case "return": return "Группа вернулась"
        case "balance": return "Бронь оплачена полностью"
        case "audit": return "Касса и счёт сверены"
        case "close": return "Выезд закрыт"
        default: return "Событие выезда"
        }
    }

    static func symbol(_ action: String) -> String {
        switch action {
        case "plan": return "calendar"
        case "sale": return "person.crop.rectangle"
        case "advance", "balance": return "banknote"
        case "order", "approve": return "building.2"
        case "pay", "reconcile": return "creditcard"
        case "documents": return "doc.on.doc"
        case "gather": return "person.2"
        case "depart": return "airplane.departure"
        case "return": return "airplane.arrival"
        case "audit": return "checklist"
        case "close": return "checkmark.seal"
        default: return "circle"
        }
    }
}

struct PresentationPrompt {
    let title: String
    let detail: String
    let button: String

    private init(_ title: String, _ detail: String, _ button: String) {
        self.title = title
        self.detail = detail
        self.button = button
    }

    static func make(_ trip: DemoTrip) -> Self {
        switch trip.next {
        case "plan":
            return Self("Пакет «Комфорт»", trip.mode.presentationSummary, "Создать выезд")
        case "sale":
            return Self("Продажа пакета", "Сверьте данные из учебного паспорта. Бронь закрепит за клиентом одно место.", "Подтвердить бронь")
        case "advance":
            return Self("Аванс наличными", "Клиент вносит часть стоимости. Остаток он оплатит после возвращения.", "Принять " + PresentationCopy.usd(50_000))
        case "order":
            switch trip.mode {
            case .manual:
                return Self("Счёт поставщика", "Услуги заказаны напрямую. Зарегистрируйте счёт от поставщика, чтобы отметить его оплату.", "Записать счёт")
            case .hybrid:
                return Self("Бронь отелей", "Перелёт и ещё пять услуг агентство оформляет самостоятельно. Запрос на проживание получит поставщик.", "Запросить отели")
            case .iumrah:
                return Self("Заказы на группу", "Отправьте заказы в пределах лимита. Деньги пока останутся на счёте.", "Отправить заказы")
            }
        case "approve":
            return Self("Ответ поставщика", "Сейчас вы на стороне Hijaz Services. Подтвердите наличие и условия, чтобы агентство могло оплатить услуги.",
                        trip.mode == .hybrid ? "Подтвердить отели" : "Подтвердить заказы")
        case "pay":
            switch trip.mode {
            case .manual:
                return Self("Прямая оплата", "Агентство оплатило счёт напрямую. Отразите расход в кассе выезда.", "Записать оплату")
            case .hybrid:
                return Self("Два способа оплаты", "Запишите прямые расходы агентства. Для отелей iUmrah Pay зарезервирует сумму с комиссией.", "Учесть оплату и создать резерв")
            case .iumrah:
                return Self("Оплата услуг", "iUmrah Pay зарезервирует сумму семи заказов и комиссию. Списание подтвердит выписка.", "Создать резерв")
            }
        case "reconcile":
            return Self("Выписка банка", "Примите тестовую выписку. После сверки резерв перейдёт в оплаченные расходы.", "Сверить платёж")
        case "documents":
            return Self("Документы поездки", "Гид и номера в отелях назначены. Подготовьте три учебных PDF для клиента.", "Выдать документы")
        case "gather":
            return Self("Сбор группы", "Гид встречает клиента в аэропорту. Проверьте документы и отметьте его присутствие.", "Отметить на сборе")
        case "depart":
            return Self("Отправление", "Переведите календарь выезда на день отправления. Дата на iPhone останется прежней.", "Отправить группу")
        case "return":
            return Self("Возвращение", "Перейдите к последнему дню поездки и подтвердите возвращение группы.", "Подтвердить возвращение")
        case "balance":
            return Self("Доплата клиента", "Поездка завершена. Примите остаток наличными, чтобы полностью оплатить бронь.",
                        "Принять " + PresentationCopy.usd(PresentationCopy.packageMinor - trip.paidMinor))
        case "audit":
            return Self("Сверка остатков", "Сравните наличные в кассе и остаток на счёте с журналом операций.", "Сверить кассу и счёт")
        case "close":
            return Self("Итоги выезда", "После закрытия финансовый результат сохранится в истории выезда.", "Закрыть выезд")
        case nil:
            return Self("Выезд закрыт", "Все расчёты завершены.", "К выездам")
        default:
            return Self("Обновите данные", "Приложение не распознало действие. Проверьте версию сборки.", "Обновить")
        }
    }
}
