import SwiftUI

struct CompanyReview: View {
    let draft: OperatorSetup
    var body: some View {
        DisclosureGroup("Сохранённые данные") {
            VStack(alignment: .leading, spacing: 12) {
                if let data = draft.logo, let logo = UIImage(data: data) {
                    Image(uiImage: logo).resizable().scaledToFit().frame(height: 50).accessibilityLabel("Логотип компании")
                }
                item("Страна", draft.country)
                item("Юридическое название", draft.legalName)
                item("Почта", draft.email)
                item("Телефон", draft.phone)
                item("Поддомен", draft.slug)
                item("Города вылета", draft.origins)
                item("Валюта", draft.currency)
                item("Мест по умолчанию", draft.capacity)
                Text(draft.issues.isEmpty ? "Обязательные поля заполнены" : draft.issues.joined(separator: "\n")).font(.subheadline)
                Text("Локальный черновик. Проверка компании и публикация поддомена не подтверждены.").font(.footnote).foregroundStyle(.secondary)
            }.padding(.vertical, 12)
        }.padding(.vertical, 10).privacySensitive()
    }
    private func item(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.isEmpty ? "Не указано" : value).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OperatorHelp: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topic("Как подготовить компанию?", "Сохраните анкету в разделе управления. Укажите название и страну. Поддомен в анкете остаётся пожеланием до публикации. Цвет интерфейса меняется в «Оформлении» на этом устройстве.")
                topic("Как дать доступ сотруднику?", "Карточка в «Команде» описывает сотрудника. Для приглашения нужен персональный вход Kepler и роль владельца организации. Если раздела «Организации» нет, такой вход ещё не подключён. Не передавайте свой пароль.")
                topic("Что доступно по ролям?", "В персональном разделе владелец управляет командой и черновиком. Администратор также может изменить название и поддомен. Оператор и наблюдатель видят список организаций. Эти роли действуют отдельно от прав служебного аккаунта.")
                topic("Почему суммы отличаются?", "Откройте «Финансы» и проверьте состав выборки, валюту и строки для сверки. Прочерк означает отсутствие подтверждённой суммы. Завершение поездки и финансовое закрытие учитываются отдельно.")
                topic("Связь оборвалась после сохранения", "Снова откройте список и проверьте изменения перед повтором. Если код приглашения потерян, сначала отзовите старое приглашение. Для повторного создания организации используйте сохранённый запрос в текущем сеансе.")
                topic("Потеряно устройство", "С основного устройства откройте список сеансов, завершите доступ потерянного устройства и обновите список. При утрате основного устройства обратитесь к администратору. Никому не отправляйте коды подтверждения.")
                topic("Как показать приложение безопасно?", "В управлении выберите «Демонстрация». Там используются учебные данные. За пределами показа операции могут быть реальными. Режим отелей не определяет режим других поставщиков.")
            }.padding(18).businessAdaptiveReadableWidth()
        }.background(BusinessDesign.background).navigationTitle("Помощь").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar(.visible, for: .navigationBar)
    }
    private func topic(_ title: String, _ answer: String) -> some View {
        DisclosureGroup {
            Text(answer).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
        } label: { Text(title).font(.headline).frame(minHeight: 44) }
        .tint(.primary)
    }
}
