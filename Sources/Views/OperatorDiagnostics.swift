import SwiftUI

struct OperatorDiagnostics: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var revision = UUID()
    @State private var hotel: String?
    @State private var flight: String?
    @State private var push: String?
    private var allowed: Bool { !lock.isLocked && auth.user?.role.lowercased() == "superadmin" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if allowed {
                    Text("Общий режим Sandbox не подтверждён. Для показа без реальных операций используйте локальную демонстрацию.").font(.subheadline).foregroundStyle(.secondary)
                    NavigationLink { NuiteeCatalogCoverageView() } label: {
                        BusinessOperatorRow(title: "Отели · Nuitee", subtitle: hotel ?? "Проверяем каталог…", symbol: "bed.double")
                    }.buttonStyle(.plain)
                    BusinessInlineDivider()
                    NavigationLink { FlightHubMonitorView() } label: {
                        BusinessOperatorRow(title: "Перелёты", subtitle: flight ?? "Проверяем источники…", symbol: "airplane")
                    }.buttonStyle(.plain)
                    BusinessInlineDivider()
                    NavigationLink { BusinessPushDiagnosticsView() } label: {
                        BusinessOperatorRow(title: "Уведомления", subtitle: push ?? "Проверяем настройки…", symbol: "bell")
                    }.buttonStyle(.plain)
                    Text("Записи каталога не гарантируют наличие мест. Для оплаты, виз и трансферов режим среды неизвестен.").font(.footnote).foregroundStyle(.secondary)
                    DisclosureGroup("Что проверено") {
                        Text("Отели · среда и синхронизация каталога.\nРейсы · конфигурация источников, без проверки тарифа и выпуска билета.\nPush · регистрация устройств, без подтверждения доставки.\nГиды · справочник команды, без проверки занятости.\nВизы, трансферы и Payments · состояние адаптеров не получено.").font(.subheadline).padding(.vertical, 8)
                    }
                    Button("Обновить") { revision = UUID() }.buttonStyle(BusinessActionStyle(primary: false))
                } else { ContentUnavailableView("Нет доступа", systemImage: "lock") }
            }.businessAdaptiveReadableWidth().padding(18)
        }.background(BusinessDesign.background).navigationTitle("Подключения").navigationBarTitleDisplayMode(.inline)
        .businessNavigationSurface().toolbar(.visible, for: .navigationBar)
        .task(id: revision) {
            guard allowed, let login = auth.user?.login else { return }
            let request = revision
            hotel = nil
            let result = try? await APIClient.shared.nuiteeCatalogCoverage(refresh: false)
            guard request == revision, login == auth.user?.login, allowed, !Task.isCancelled else { return }
            if let result, result.ok {
                let needsCheck = result.cities.isEmpty || result.cities.contains { $0.stale || !$0.complete || $0.lastError?.isEmpty == false }
                hotel = (result.sandbox ? "Sandbox" : "Production") + (needsCheck ? " · проверить синхронизацию" : " · каталог синхронизирован")
            } else { hotel = "Режим не получен" }
        }
        .task(id: revision) {
            guard allowed, let login = auth.user?.login else { return }
            let request = revision
            push = nil
            let result = try? await APIClient.shared.pushStatus()
            guard request == revision, login == auth.user?.login, allowed, !Task.isCancelled else { return }
            if let result, result.ok { push = result.configured ? "Настроены · устройств \(result.devices)" : "Не настроены" }
            else { push = "Статус недоступен" }
        }
        .task(id: revision) {
            guard allowed, let login = auth.user?.login else { return }
            let request = revision
            flight = nil
            var req = URLRequest(url: AppConfig.flightHubBaseURL.appending(path: "v1/public/status"))
            req.timeoutInterval = 20
            req.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await BusinessPublicTransport.shared.data(for: req)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let value = try JSONDecoder().decode(FlightHubStatus.self, from: data)
                guard request == revision, login == auth.user?.login, allowed, !Task.isCancelled else { return }
                flight = value.ok ? "Настроено источников · \(value.sources.filter { $0.configured }.count) из \(value.sources.count)" : "Статус недоступен"
            } catch { if request == revision && login == auth.user?.login && !Task.isCancelled && allowed { flight = "Статус недоступен" } }
        }
        .onChange(of: auth.user?.login) { _, _ in revision = UUID(); hotel = nil; push = nil; flight = nil }
        .onChange(of: allowed) { _, _ in revision = UUID(); hotel = nil; flight = nil; push = nil }
    }
}
