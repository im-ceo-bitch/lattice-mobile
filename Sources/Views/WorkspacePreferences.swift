import SwiftUI
import UIKit
import UserNotifications

/// Non-sensitive, per-installation presentation preferences only.
enum AgencyAppearance: String, CaseIterable {
    static let key = "agency.preferences.appearance"
    case system, light, dark
    var title: String {
        switch self {
        case .system: return "Как на устройстве"
        case .light: return "Светлое"
        case .dark: return "Тёмное"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct WorkspaceAppearancePicker: View {
    @AppStorage(AgencyAppearance.key) private var appearance: AgencyAppearance = .system
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        VStack(spacing: 0) {
            ForEach(AgencyAppearance.allCases, id: \.rawValue) { style in
                if style != .system { BusinessInlineDivider() }
                Button { appearance = style } label: {
                    HStack {
                        Text(style.title).foregroundStyle(BusinessDesign.ink)
                        Spacer()
                        if appearance == style {
                            Image(systemName: "checkmark").foregroundStyle(brand.tint).accessibilityHidden(true)
                        }
                    }.frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(appearance == style ? .isSelected : [])
            }
        }.padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
    }
}

/// Query local permissions only. Opening this page never prompts for push access,
/// registers a staff device, or changes the company's delivery settings.
struct WorkspaceSystemSettings: View {
    @Environment(\.agencyBrand) private var brand
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var failed = false

    var body: some View {
        #if targetEnvironment(macCatalyst)
        EmptyView()
        #else
        let hasNotifications = authorization != .notDetermined
        let destination = hasNotifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
        VStack(spacing: 0) {
            BusinessInlineDivider().padding(.leading, 44)
            Button {
                guard let url = URL(string: destination) else { failed = true; return }
                openURL(url) { accepted in failed = !accepted }
            } label: {
                BusinessOperatorRow(title: hasNotifications ? "Уведомления" : "Настройки приложения",
                                    subtitle: hasNotifications ? "В настройках устройства" : "Разрешения на этом устройстве",
                                    symbol: hasNotifications ? "bell" : "gearshape", symbolColor: brand.tint)
            }.buttonStyle(.plain)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if !Task.isCancelled { authorization = settings.authorizationStatus }
        }
        .alert("Не удалось открыть настройки", isPresented: $failed) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text("Откройте настройки устройства и выберите iumrah Business в списке приложений.")
        }
        #endif
    }
}

struct WorkspaceHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            question("Как создать выезд?", "Откройте «Пакеты», выберите пакет и создайте выезд. Укажите даты, места и ответственных.")
            BusinessInlineDivider()
            question("Где выбирается способ оформления?", "В календаре откройте выезд и его план. В разделе «Оформление услуг» выберите своих поставщиков, гибридный способ или оформление через iumrah. Доступность изменения зависит от этапа выезда.")
            BusinessInlineDivider()
            question("Как оформить продажу?", "Во вкладке «Брони» выберите «Новая продажа». Укажите выезд и количество человек, затем проверьте анкеты и способ оплаты.")
            BusinessInlineDivider()
            question("Как пригласить сотрудника?", "Откройте «Управление» → «Команда и полномочия». Выберите роль и передайте одноразовый код выбранному сотруднику. Если раздел скрыт, обратитесь к владельцу.")
            BusinessInlineDivider()
            question("Как завершить сеанс?", "В разделе «Аккаунт и безопасность» выберите устройство. Завершить другие сеансы можно с основного устройства.")
        }.padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
    }

    private func question(_ title: String, _ answer: String) -> some View {
        DisclosureGroup {
            Text(answer).font(.body).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16)
        } label: {
            Text(title).font(.headline).frame(minHeight: 56).padding(.vertical, 4)
        }
    }
}

struct WorkspaceAbout: View {
    var body: some View {
        VStack(spacing: 12) {
            BusinessOrganic(diameter: 96, playback: .once)
            Text("iumrah Business").font(.title.bold())
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
               let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                Text("Версия \(version) (\(build))").font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

/// This greeting occupies no layout space and never intercepts scrolling.
struct WorkspaceWelcome: View {
    let active: Bool
    @AppStorage("agency.preferences.welcomeShown") private var didWelcome = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var visible = false
    private let greeting = "Добро пожаловать в iumrah Business"

    var body: some View {
        ZStack {
            if visible && active {
                HStack(spacing: 10) {
                    BusinessOrganic(diameter: 27, playback: .once, cycleDuration: 1.6, symbols: ["airplane"])
                    Text(greeting).font(.subheadline.weight(.semibold))
                        .foregroundStyle(BusinessDesign.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background {
                    if reduceTransparency { Capsule().fill(BusinessDesign.card) }
                    else { Capsule().fill(.regularMaterial) }
                }
                .overlay { Capsule().strokeBorder(BusinessDesign.line) }
                .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
                .padding(.horizontal, 54).padding(.top, 5)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -14)))
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.success, trigger: visible) { _, next in next }
        .task(id: active) {
            guard active, !didWelcome else { visible = false; return }
            // The optional delay allows the launch mark to finish, without
            // delaying authentication, navigation, or any business operation.
            do { try await Task.sleep(for: .milliseconds(1460)) } catch { return }
            guard !Task.isCancelled, active, !didWelcome else { return }
            didWelcome = true
            let animation: Animation = reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0.15)
            withAnimation(animation) { visible = true }
            UIAccessibility.post(notification: .announcement, argument: greeting)
            do { try await Task.sleep(for: .seconds(typeSize.isAccessibilitySize ? 4 : 2)) } catch { return }
            withAnimation(.easeOut(duration: 0.22)) { visible = false }
        }
    }
}
