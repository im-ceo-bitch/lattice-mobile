import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.businessAdaptiveLayout) private var layout

    @Environment(\.scenePhase) private var scenePhase
    @State private var login = ""
    @State private var legacyLogin = false
    @State private var password = ""
    @State private var working = false
    @State private var recovering = false
    @State private var showAgency = false
    @State private var recoveryEmail = ""
    @State private var recoveryChallenge: String?
    @State private var recoveryCode = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var recoveryError: String?
    @State private var recoveryNotice: String?
    private enum Field: Hashable { case login, password, recoveryEmail, recoveryCode, newPassword, confirmPassword }
    @FocusState private var focusedField: Field?
    @ScaledMetric(relativeTo: .largeTitle) private var compactTitleSize: CGFloat = 32
    @ScaledMetric(relativeTo: .largeTitle) private var desktopTitleSize: CGFloat = 48

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if layout.supportsDenseDashboard {
                        desktopComposition
                            .frame(maxWidth: 1120)
                            .padding(.horizontal, 48)
                            .padding(.vertical, 34)
                    } else {
                        compactComposition
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                            .frame(maxWidth: 620)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: layout.supportsDenseDashboard ? max(0, geometry.size.height - 30) : 0,
                       alignment: layout.supportsDenseDashboard ? .center : .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.top)
        }
        .background(BusinessDesign.background)
        .sheet(isPresented: $showAgency) { AgencyEntryView() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                password = ""; newPassword = ""; confirmPassword = ""; recoveryCode = ""
            }
        }
    }

    private var compactComposition: some View {
        VStack(alignment: .leading, spacing: 20) {
            topBrandRow
            if focusedField == nil {
                BusinessOrbit(diameter: 190, pinnedSymbol: recovering ? "envelope.fill" : nil, isActive: !working, paletteMode: .platform)
                    .accessibilityIdentifier("business.orbit.login")
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            heroCopy
            loginCard
        }
    }

    private var desktopComposition: some View {
        HStack(alignment: .center, spacing: 56) {
            VStack(alignment: .leading, spacing: 24) {
                topBrandRow
                BusinessOrbit(diameter: 280, pinnedSymbol: recovering ? "envelope.fill" : nil, isActive: focusedField == nil && !working, paletteMode: .platform)
                    .accessibilityIdentifier("business.orbit.login")
                    .accessibilityHidden(true)
                heroCopy
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            loginCard.frame(maxWidth: 440)
        }
    }

    private var topBrandRow: some View {
        BusinessBrandLogo(width: 150)
            .frame(height: 40, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(recovering ? "Восстановить доступ" : "Войдите в Business")
                .font(.system(size: layout.supportsDenseDashboard ? desktopTitleSize : compactTitleSize, weight: .bold))
                .foregroundStyle(BusinessDesign.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !recovering {
                Text("Управляйте турами, клиентами и путешествиями в одном месте.")
                    .font(.body).foregroundStyle(BusinessDesign.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var loginCard: some View {
        Group {
            if recovering { recoveryCard } else { passwordCard }
        }
    }

    private var loginInputValid: Bool {
        let value = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if legacyLogin { return !value.isEmpty && value.utf16.count <= 254 }
        return StaffRecoveryInput.isValidEmail(value)
    }

    private var passwordCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(legacyLogin ? "Логин сотрудника" : "Электронная почта").font(.subheadline.weight(.semibold))
            TextField(legacyLogin ? "Логин" : "name@example.com", text: $login)
                .keyboardType(legacyLogin ? .default : .emailAddress)
                .textContentType(.username)
                .focused($focusedField, equals: .login)
                .submitLabel(.next)
                .onSubmit { focusedField = .password }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .businessInputSurface()
                .disabled(working)
                .accessibilityLabel(legacyLogin ? "Логин сотрудника" : "Электронная почта")
            Text("Пароль").font(.subheadline.weight(.semibold)).padding(.top, 4)
            SecureField("Введите пароль", text: $password)
                .accessibilityLabel("Пароль")
                .textContentType(.password)
                .focused($focusedField, equals: .password)
                .submitLabel(.go)
                .onSubmit { submitLogin() }
                .businessInputSurface()
                .disabled(working)
            if password.utf16.count > 256 { Text("Пароль превышает 256 символов.").font(.footnote).foregroundStyle(.red) }
            if let notice = recoveryNotice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
            }
            if let error = auth.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: submitLogin) {
                HStack(spacing: 8) {
                    Text(working ? "Входим…" : "Войти")
                }
            }
            .buttonStyle(BusinessActionStyle())
            .disabled(!loginInputValid || password.isEmpty || password.utf16.count > 256 || working)
            Button("Забыли пароль?") {
                guard !working else { return }
                auth.errorMessage = nil
                recoveryNotice = nil
                recoveryEmail = login.contains("@") ? login : ""
                password = ""
                recovering = true
                focusedField = .recoveryEmail
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(working)

            BusinessInlineDivider()
            Button {
                password = ""
                focusedField = nil
                showAgency = true
            } label: {
                BusinessOperatorRow(title: "Для туристических агентств", subtitle: "Личный аккаунт и компания", symbol: "building.2")
            }.buttonStyle(.plain).disabled(working)
            BusinessInlineDivider()
            Button(legacyLogin ? "Войти по электронной почте" : "Вход для существующего логина") {
                auth.errorMessage = nil
                password = ""
                login = ""
                legacyLogin.toggle()
                focusedField = .login
            }
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(working)
            if BusinessStaffAuthPersistence.hasSavedLogin && !working {
                Button("Проверить сохранённый сеанс") {
                    working = true
                    Task { await auth.restore(); working = false }
                }
                .font(.footnote.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(BusinessDesign.Size.controlInset)
        .businessCard()
    }

    private var recoveryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(recoveryChallenge == nil ? "Введите электронную почту, настроенную для восстановления доступа." : "Введите код из письма и задайте новый пароль. Старые сеансы будут недействительны.")
                .font(.subheadline).foregroundStyle(.secondary)
            recoveryFields
            if let error = recoveryError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            recoveryActions
        }
        .padding(BusinessDesign.Size.controlInset)
        .businessCard()
    }

    @ViewBuilder
    private var recoveryFields: some View {
            if recoveryChallenge == nil {
                TextField("Email владельца", text: $recoveryEmail)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .recoveryEmail)
                    .businessInputSurface()
                    .disabled(working)
            } else {
                Text(recoveryEmail).font(.footnote).foregroundStyle(.secondary)
                Text("Введите 6 цифр и пароль от 12 до 128 символов.").font(.footnote)
                if !confirmPassword.isEmpty && newPassword != confirmPassword {
                    Text("Пароли не совпадают.").font(.footnote).foregroundStyle(.red)
                }
                TextField("Шестизначный код", text: $recoveryCode)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .onChange(of: recoveryCode) { _, code in
                        let digits = code.filter { $0.isASCII && $0.isNumber }
                        if digits != code { recoveryCode = digits }
                        if digits.count == 6 { focusedField = .newPassword }
                    }
                    .focused($focusedField, equals: .recoveryCode)
                    .disabled(working)
                    .businessInputSurface()
                SecureField("Новый пароль (от 12 символов)", text: $newPassword)
                    .textContentType(.newPassword)
                    .focused($focusedField, equals: .newPassword)
                    .disabled(working)
                    .businessInputSurface()
                SecureField("Повторите пароль", text: $confirmPassword)
                    .textContentType(.newPassword)
                    .focused($focusedField, equals: .confirmPassword)
                    .disabled(working)
                    .businessInputSurface()
                Button("Изменить почту") {
                    recoveryChallenge = nil
                    recoveryError = nil
                    recoveryCode = ""; newPassword = ""; confirmPassword = ""
                    focusedField = .recoveryEmail
                }.disabled(working)
                Button("Отправить код повторно", action: requestRecoveryCode)
                    .font(.subheadline.weight(.medium)).disabled(working)
            }
    }

    private var recoveryActions: some View {
        VStack(spacing: 12) {
            Button {
                if recoveryChallenge == nil { requestRecoveryCode() } else { confirmRecovery() }
            } label: {
                HStack {
                    Text(working ? "Подождите…" : recoveryChallenge == nil ? "Получить код" : "Изменить пароль и войти")
                }
            }
            .buttonStyle(BusinessActionStyle())
            .disabled(working || (recoveryChallenge == nil ? !StaffRecoveryInput.isValidEmail(recoveryEmail) : !recoveryInputValid))
            Button("Вернуться ко входу") {
                clearRecovery()
                recovering = false
                focusedField = nil
            }
            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 8)
            .disabled(working)
        }
    }

    private var recoveryInputValid: Bool {
        recoveryCode.utf8.count == 6 && recoveryCode.utf8.allSatisfy { (48...57).contains($0) } &&
        (12...128).contains(newPassword.utf16.count) && newPassword == confirmPassword &&
        !newPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func requestRecoveryCode() {
        guard !working else { return }
        let email = recoveryEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard StaffRecoveryInput.isValidEmail(email) else { return }
        working = true
        recoveryError = nil
        focusedField = nil
        Task {
            defer { working = false }
            do {
                recoveryChallenge = try await APIClient.shared.startStaffRecovery(email: email)
                recoveryEmail = email
                recoveryCode = ""
                focusedField = .recoveryCode
            } catch { recoveryError = error.localizedDescription }
        }
    }

    private func confirmRecovery() {
        guard !working, recoveryInputValid, let challenge = recoveryChallenge else { return }
        let email = recoveryEmail
        let chosenPassword = newPassword
        let code = recoveryCode
        working = true
        recoveryError = nil
        focusedField = nil
        Task {
            defer { working = false }
            do {
                try await APIClient.shared.resetStaffPassword(email: email, challengeID: challenge, code: code, password: chosenPassword)
                clearRecovery()
                recovering = false
                login = email
                legacyLogin = false
                recoveryNotice = "Пароль изменён. Войдите с новым паролем, если автоматический вход не выполнен."
                await auth.login(login: email, password: chosenPassword)
            } catch { recoveryError = error.localizedDescription }
        }
    }

    private func clearRecovery() {
        recoveryEmail = ""
        recoveryChallenge = nil
        recoveryCode = ""
        newPassword = ""
        confirmPassword = ""
        recoveryError = nil
    }

    private func submitLogin() {
        let username = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loginInputValid, !password.isEmpty, password.utf16.count <= 256, !working else { return }
        focusedField = nil
        working = true
        Task {
            await auth.login(login: username, password: password)
            password = ""
            working = false
        }
    }
}
