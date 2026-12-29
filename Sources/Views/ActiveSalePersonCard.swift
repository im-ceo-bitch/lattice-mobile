import SwiftUI

struct ActiveSalePersonCard: View {
    let person: ActiveSaleTraveler
    let detail: ActiveSaleDetail
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let fields = person.fields
        List {
            Section {
                Text(fields.firstName + " " + fields.lastName).font(.title2.weight(.semibold))
                Text(detail.sale.title).foregroundStyle(.secondary)
                if let date = person.verifiedAt, fields.verified {
                    Label("Сверено " + Date(timeIntervalSince1970: Double(date)).formatted(date: .abbreviated, time: .shortened),
                        systemImage: "checkmark.circle")
                } else { Text("Анкета требует повторной сверки.").foregroundStyle(.secondary) }
            }
            Section("Паспорт") {
                LabeledContent("Номер", value: fields.passport)
                LabeledContent("Гражданство", value: fields.nationality)
                LabeledContent("Пол", value: fields.sex)
                LabeledContent("Дата рождения", value: fields.birth)
                if let text = fields.placeOfBirth, !text.isEmpty { LabeledContent("Место рождения", value: text) }
                if let code = fields.issuingCountry, !code.isEmpty { LabeledContent("Страна выдачи", value: code) }
                if let date = fields.issueDate, !date.isEmpty { LabeledContent("Выдан", value: date) }
                LabeledContent("Действует до", value: fields.expiry)
            }
            if let c = detail.contact {
                Section("Контакт по бронированию") {
                    Text(c.name)
                    LabeledContent("Основной", value: c.phone)
                    if !c.backupPhone.isEmpty { LabeledContent("Резервный", value: c.backupPhone) }
                    if !c.email.isEmpty { LabeledContent("Почта", value: c.email) }
                }
            }
        }
        .navigationTitle("Паломник \(person.slot) из \(detail.sale.party)")
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        .privacySensitive()
    }
}

/// Only this small row ticks. Elapsed time comes from the monotonic clock,
/// never the device's calendar. The server rechecks availability on every write.
struct ActiveSaleHoldControls: View {
    let inventory: ActiveSaleInventory?
    let measuredAt: ContinuousClock.Instant
    let party: Int
    let ready, busy: Bool
    let renew, reserve: () -> Void
    var body: some View {
        if let inventory, inventory.current, inventory.open {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let elapsed = Int(measuredAt.duration(to: .now).components.seconds)
                let remaining = inventory.secondsLeft(elapsed: elapsed)
                let held = remaining > 0 && inventory.held >= party
                VStack(alignment: .leading, spacing: 12) {
                    if held {
                        let timer = String(format: "%02d:%02d", remaining / 60, remaining % 60)
                        LabeledContent("Удерживаем мест · \(party)", value: timer)
                            .monospacedDigit().accessibilityLabel("До освобождения мест \(timer)")
                        Button("Продлить удержание", action: renew).disabled(busy)
                    } else {
                        Text("Удержание закончилось. Анкеты сохранены.").font(.subheadline)
                        Button("Занять места заново", action: renew).disabled(busy || inventory.available < party)
                    }
                    Text("Свободно ещё \(inventory.available) из \(inventory.capacity)").font(.footnote).foregroundStyle(.secondary)
                    Button(action: reserve) { Label("Зарезервировать места", systemImage: "checkmark.seal") }
                        .disabled(busy || !held || !ready)
                }.padding(.vertical, 4).buttonStyle(.borderless)
            }
        } else {
            Text("Условия выезда изменились или продажи закрыты. Проверьте дату и доступность.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
