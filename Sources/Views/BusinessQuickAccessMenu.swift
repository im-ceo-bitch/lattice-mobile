import SwiftUI

private struct BusinessQuickAccessAvailableKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var businessQuickAccessAvailable: Bool {
        get { self[BusinessQuickAccessAvailableKey.self] }
        set { self[BusinessQuickAccessAvailableKey.self] = newValue }
    }
}

private struct BusinessQuickAccessRootModifier: ViewModifier {
    @EnvironmentObject private var sidebar: BusinessSidebarStore
    let section: BusinessWorkspaceSection
    func body(content: Content) -> some View {
        content
            .onAppear { sidebar.setQuickAccessRoot(section, visible: true) }
            .onDisappear { sidebar.setQuickAccessRoot(section, visible: false) }
    }
}
extension View {
    func businessQuickAccessRoot(_ section: BusinessWorkspaceSection) -> some View {
        modifier(BusinessQuickAccessRootModifier(section: section))
    }
}

enum BusinessQuickAccessAction {
    case createTrip, requests, availability, payment, active, flights

    @MainActor func perform(using navigation: BusinessNavigationStore) {
        switch self {
        case .createTrip: navigation.showConfigurator()
        case .requests: navigation.showRequests()
        case .availability: navigation.openBookings(filter: "availability")
        case .payment: navigation.openBookings(filter: "payment")
        case .active: navigation.openBookings(filter: "active")
        case .flights:
            navigation.openFlightCatalog = true
            navigation.navigate(to: .flights)
        }
    }
}

/// Initial operational shortcuts; the five primary tabs remain the navigation source of truth.
struct BusinessQuickAccessMenu: View {
    let select: (BusinessQuickAccessAction) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                BusinessBrandLogo(width: 154)
                    .frame(height: 42, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Быстрый доступ").font(BusinessDesign.TypeStyle.hero)
                        .accessibilityAddTraits(.isHeader)
                    Text("Рабочие действия без лишних переходов")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Button { select(.createTrip) } label: {
                    Label("Создать поездку", systemImage: "plus")
                }.buttonStyle(BusinessActionStyle())
                VStack(alignment: .leading, spacing: 8) {
                    Text("В работе").font(BusinessDesign.TypeStyle.section)
                    shortcut(.requests, title: "Заявки", symbol: "tray")
                    shortcut(.availability, title: "Проверка наличия", symbol: "checkmark.magnifyingglass")
                    shortcut(.payment, title: "Ожидают оплаты", symbol: "creditcard")
                    shortcut(.active, title: "Активные поездки", symbol: "suitcase.rolling")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Инструменты").font(BusinessDesign.TypeStyle.section)
                    shortcut(.flights, title: "Авиакаталог", symbol: "airplane")
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 92)
            .frame(maxWidth: 540, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(BusinessDesign.ink)
    }

    private func shortcut(_ action: BusinessQuickAccessAction, title: String, symbol: String) -> some View {
        Button { select(action) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 21, weight: .medium)).frame(width: 30)
                Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
