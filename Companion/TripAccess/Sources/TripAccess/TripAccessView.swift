import Foundation
import Observation

/// A short-lived guest session for one invite. It never touches the app's
/// account, keychain, local database or document directory.
@MainActor @Observable
final class TripAccessState {
    enum Step { case opening, identity, code, confirmed, inactive }
    enum Operation { case preview, challenge, verify, status, document, revalidate }

    private let invite: TripInvite
    private let api: any TripServing
    private var current: UUID?
    private var closed = false
    private var suspended = false
    private var access: TripAccess?
    private(set) var inactive = false
    private(set) var preview: TripPreview?
    private(set) var challenge: TripChallenge?
    private(set) var status: TripStatus?
    private(set) var operation: Operation?
    private(set) var message: TripLanguage.Key?
    private(set) var lastCheck: Date?
    private(set) var notificationSession: UUID?
    private(set) var notificationRequest: UUID?
    private(set) var telegramReady = false
    private(set) var telegramPaired = false
    private var pendingUntil: Date?
    var telegramPending: Bool { pendingUntil != nil }

    func expirePairing(now: Date = Date()) {
        if let pendingUntil, now >= pendingUntil { self.pendingUntil = nil }
    }
    private(set) var telegramMessage: TripLanguage.Key?
    private var viewDeadline: Int?
    private(set) var showing: TripDocument?
    private(set) var pdf: Data?
    private(set) var feedback = 0

    var first = ""
    var last = ""
    var passport = ""
    var channel = "sms"
    var code = ""

    init(invite: TripInvite, api: any TripServing = TripAPI()) {
        self.invite = invite
        self.api = api
    }

    var step: Step {
        if inactive { return .inactive }
        if preview == nil { return .opening }
        if access != nil { return .confirmed }
        return challenge == nil ? .identity : .code
    }
    var busy: Bool { operation != nil && operation != .revalidate }
    var deadline: Int? {
        [preview?.expires, challenge?.expires, access?.expires, viewDeadline].compactMap { $0 }.min()
    }
    var canSubmit: Bool {
        [first, last].allSatisfy { (1...100).contains(clean($0).unicodeScalars.count) }
            && (4...24).contains(clean(passport).utf8.count)
            && clean(passport).allSatisfy { $0.isASCII && ($0.isNumber || $0.isLetter) }
            && ["sms", "email"].contains(channel)
    }
    var validCode: Bool { code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) } }

    static func digits(_ input: String) -> String {
        // Convert Arabic and Persian numeric keyboards, keeping leading zeros.
        String(input.unicodeScalars.compactMap { scalar -> Character? in
            switch scalar.value {
            case 48...57: return Character(scalar)
            case 0x0660...0x0669, 0x06f0...0x06f9: return Character(String(scalar.value & 15))
            default: return nil
            }
        }.prefix(7))
    }

    private func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func open() async {
        guard step == .opening else { return }
        await run(.preview) { id in
            let next = try await self.api.preview(self.invite)
            guard self.accepts(id) else { return }
            self.preview = next
            self.expireIfNeeded()
        }
    }

    func requestCode() async {
        guard step == .identity, canSubmit else { return }
        await run(.challenge) { id in
            let next = try await self.api.challenge(self.invite, firstName: self.clean(self.first),
                lastName: self.clean(self.last), passport: self.clean(self.passport), channel: self.channel)
            guard self.accepts(id) else { return }
            self.clearFields()
            self.challenge = next
            self.expireIfNeeded()
        }
    }

    func changeIdentity() {
        guard step == .code && !busy else { return }
        message = nil
        challenge = nil
        clearFields()
    }

    func verifyCode() async {
        guard step == .code, let challenge, validCode else { return }
        await run(.verify) { id in
            let next = try await self.api.verify(self.invite, challenge: challenge, code: self.code)
            // A late verification response may have created a valid server
            // session even after the sheet was closed. Revoke that grant too.
            guard self.accepts(id) else { self.revoke(next); return }
            self.clearFields()
            self.challenge = nil
            self.access = next
            guard !self.expireIfNeeded() else { return }
            self.feedback += 1
            if !self.suspended { try await self.fetchStatus(next, id: id) }
        }
    }

    func refresh(automatic: Bool = false, now: Date = Date()) async {
        guard let access else { return }
        if automatic {
            guard operation == nil, status != nil, let lastCheck,
                  now.timeIntervalSince(lastCheck) >= (showing == nil ? 60 : 20) else { return }
        } else if operation == .revalidate {
            // Never send another copy of an in-flight read.
            return
        }
        await run(automatic ? .revalidate : .status) { id in
            try await self.fetchStatus(access, id: id)
        }
    }

    func switchTraveler() async {
        guard !closed, !suspended, step == .confirmed, (preview?.party ?? 0) > 1 else { return }
        // Never send a passenger index, copy contact data or reuse a proof.
        // The same invitation can be verified by a different family member.
        lock(inactive: false, reason: nil)
        preview = nil
        await open()
    }

    private func fetchStatus(_ access: TripAccess, id: UUID) async throws {
        let next = try await api.status(access)
        guard accepts(id), !suspended else { return }
        viewDeadline = min(viewDeadline ?? next.expires, next.expires)
        guard !expireIfNeeded() else { return }
        if status != next { status = next }
        lastCheck = Date()
        if notificationSession == nil { notificationSession = UUID() }
        if let showing, !contains(showing) {
            hideDocument()
            message = .withdrawn
        }
        expireIfNeeded()
    }

    /// An optional notification service cannot block a document or payment read.
    /// Only a foreground user action receives a URL, never cached in state.
    func notifications(_ action: TripNotificationAction, launch: (@MainActor (URL) -> Void)? = nil) async {
        expirePairing()
        guard let access, let session = notificationSession, notificationRequest == nil,
              !closed, !suspended, status != nil, !expireIfNeeded(), !Task.isCancelled else { return }
        if action == .telegram && (!telegramReady || telegramPaired || launch == nil) { return }
        if action == .disconnect && !telegramPaired { return }
        let id = UUID()
        notificationRequest = id
        telegramMessage = nil
        defer { if notificationRequest == id { notificationRequest = nil } }
        do {
            let reply = try await api.notifications(access, action: action)
            guard notificationSession == session, notificationRequest == id, !expireIfNeeded(),
                  !Task.isCancelled else { return }
            guard reply.valid(for: action) else { throw TripError.telegram }
            telegramReady = reply.telegramReady
            telegramPaired = reply.telegramPaired
            if action == .disconnect || telegramPaired || !telegramReady { pendingUntil = nil }
            if action == .telegram, let url = reply.pairingURL {
                pendingUntil = Date().addingTimeInterval(300)
                launch?(url)
            }
        } catch {
            guard notificationSession == session, notificationRequest == id, !expireIfNeeded() else { return }
            if case TripError.inactive = error { lock(inactive: true) }
            else if case TripError.locked = error { lock(inactive: false) }
            else if !(error is CancellationError) {
                telegramMessage = (error as? TripError)?.copyKey ?? .network
            }
        }
    }

    func telegramLaunchFailed(session: UUID) {
        guard session == notificationSession, telegramPending else { return }
        pendingUntil = nil
        telegramMessage = .failed
    }

    private func clearStatus() {
        hideDocument()
        status = nil
        lastCheck = nil
        notificationRequest = nil
        notificationSession = nil
        telegramReady = false
        telegramPaired = false
        telegramMessage = nil
    }

    private func contains(_ item: TripDocument) -> Bool {
        status?.journey?.documents.contains(item) == true
    }

    func openDocument(_ item: TripDocument) async {
        guard let access, contains(item), showing == nil else { return }
        await run(.document) { id in
            let data = try await self.api.document(access, item: item)
            guard self.accepts(id), !self.suspended, self.contains(item) else { return }
            self.pdf = data
            self.showing = item
        }
    }

    func hideDocument() {
        showing = nil
        pdf = nil
    }

    func enteredBackground() {
        suspended = true
        clearFields()
        clearStatus()
        // Keep only the opaque challenge while switching to Mail or Messages.
        // Verification already in flight must finish or revoke its grant.
        if operation != .challenge && !(operation == .verify && access == nil) { invalidateRequest() }
    }

    func activate() async {
        guard !closed else { return }
        suspended = false
        guard !expireIfNeeded(), !busy else { return }
        if step == .opening { await open() }
        else if step == .confirmed && status == nil { await refresh() }
    }

    @discardableResult
    func expireIfNeeded(now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        guard let deadline, deadline <= now else { return false }
        if let preview, preview.expires <= now { lock(inactive: true) }
        else if challenge != nil { lock(inactive: false, reason: .codeExpired) }
        else { lock(inactive: false) }
        return true
    }

    func close() {
        guard !closed else { return }
        closed = true
        lock(inactive: true)
    }

    private func clearFields() {
        first = ""
        last = ""
        passport = ""
        code = ""
    }

    private func invalidateRequest() {
        current = nil
        operation = nil
    }

    private func lock(inactive: Bool, reason: TripLanguage.Key? = .locked) {
        invalidateRequest()
        clearFields()
        self.inactive = inactive
        if inactive { preview = nil }
        message = inactive ? nil : reason
        challenge = nil
        clearStatus()
        pendingUntil = nil
        viewDeadline = nil
        channel = "sms"
        if let access { revoke(access) }
        access = nil
    }

    private func revoke(_ grant: TripAccess) {
        let api = api
        Task { await api.logout(grant) }
    }

    private func accepts(_ id: UUID) -> Bool {
        current == id && !closed && !expireIfNeeded()
    }

    private func run(_ op: Operation, _ work: @MainActor (UUID) async throws -> Void) async {
        guard !busy, !closed, !inactive, !suspended, !expireIfNeeded(), !Task.isCancelled else { return }
        let id = UUID()
        current = id
        operation = op
        if op != .revalidate { message = nil }
        defer { if current == id { invalidateRequest() } }
        do {
            try await work(id)
        } catch {
            guard accepts(id) else { return }
            hideDocument()
            if case TripError.inactive = error { lock(inactive: true) }
            else if case TripError.locked = error { lock(inactive: false) }
            else {
                if op == .verify { code = "" }
                if op == .document, case TripError.document = error { clearStatus() }
                // A failed refresh cannot establish continued authorization.
                if op == .status || op == .revalidate { clearStatus() }
                message = (error as? TripError)?.copyKey ?? .network
            }
        }
    }
}

#if canImport(SwiftUI) && canImport(PDFKit) && canImport(UIKit)
import SwiftUI
import PDFKit
import UIKit

@MainActor
struct TripAccessView: View {
    let invite: TripInvite

    var body: some View {
        TripAccessSheet(invite: invite).id(invite.id)
    }
}

@MainActor
private struct TripAccessSheet: View {
    @State private var state: TripAccessState
    @State private var t = TripLanguage.preferred()
    @State private var confirmingSwitch = false
    @State private var confirmingDisconnect = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @FocusState private var focus: Field?
    private enum Field { case first, last, passport, code }

    init(invite: TripInvite) {
        _state = State(initialValue: TripAccessState(invite: invite))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let preview = state.preview { heading(preview) }
                    switch state.step {
                    case .opening: opening
                    case .inactive:
                        ContentUnavailableView(t(.inactive), systemImage: "link.badge.plus",
                            description: Text(t(.scan)))
                    case .identity: identity
                    case .code: confirmation
                    case .confirmed: details
                    }
                }
                .padding(20).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
            }
            .id(state.step)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(t(.title)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t(.close), action: close) }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker(t(.language), selection: $t) {
                            ForEach(TripLanguage.allCases, id: \.self) { option in
                                Text(option.name).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "globe")
                    }
                    .accessibilityLabel(t(.language))
                    .accessibilityValue(t.name)
                }
            }
            .navigationDestination(isPresented: Binding(get: { state.showing != nil }, set: { visible in
                if !visible { state.hideDocument() }
            })) {
                if let item = state.showing, let pdf = state.pdf {
                    TripDocumentReader(data: pdf, pages: item.pages, t: t)
                        .navigationTitle(documentName(item.kind)).navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .environment(\.locale, t.locale)
        .environment(\.layoutDirection, t == .ar ? .rightToLeft : .leftToRight)
        .privacySensitive()
        .accessibilityHidden(phase != .active)
        .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .onChange(of: phase) { _, next in
            if next == .background { state.enteredBackground() }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await state.activate()
        }
        .task(id: state.notificationSession) {
            if state.notificationSession != nil { await state.notifications(.status) }
        }
        // A single timer covers both the trip and its PDF viewer. There are
        // no reads during OTP entry, after logout or behind another app.
        .task(id: state.lastCheck != nil && phase == .active) {
            guard state.lastCheck != nil, phase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard phase == .active else { return }
                state.expirePairing()
                await state.refresh(automatic: true)
            }
        }
        .task(id: state.deadline) {
            while let deadline = state.deadline, !Task.isCancelled {
                let remaining = TimeInterval(deadline) - Date().timeIntervalSince1970
                if remaining <= 0 { state.expireIfNeeded(); return }
                do { try await Task.sleep(for: .seconds(min(remaining, 3600))) } catch { return }
            }
        }
        .onChange(of: state.step) { _, next in focus = next == .code ? .code : nil }
        .onChange(of: state.message) { _, key in
            if let key, phase == .active { UIAccessibility.post(notification: .announcement, argument: t(key)) }
        }
        .sensoryFeedback(.success, trigger: state.feedback)
        .onDisappear { state.close() }
    }

    @ViewBuilder private var opening: some View {
        if state.message == nil {
            ProgressView(t(.loading)).frame(maxWidth: .infinity).padding(.vertical, 48)
        } else {
            notice
            primary(t(.retry)) { Task { await state.open() } }
        }
    }

    @ViewBuilder private func heading(_ value: TripPreview) -> some View {
        let date = Date(timeIntervalSince1970: Double(value.startDay) * 86_400)
        let formatter = Date.FormatStyle(date: .long, time: .omitted, locale: t.locale, calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
        VStack(alignment: .leading, spacing: 8) {
            Label(t(.reserved), systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
            Text(value.title).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
            Text(date.formatted(formatter) + " · " + t(.party) + " · " + value.party.formatted(.number.locale(t.locale))).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t(.confirm)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(t(.intro))
                .font(.subheadline).foregroundStyle(.secondary)
            Group {
                TextField(t(.first), text: $state.first).focused($focus, equals: .first)
                    .submitLabel(.next).onSubmit { focus = .last }
                TextField(t(.last), text: $state.last).focused($focus, equals: .last)
                    .submitLabel(.next).onSubmit { focus = .passport }
                SecureField(t(.passport), text: $state.passport).focused($focus, equals: .passport)
                    .keyboardType(.asciiCapable).submitLabel(.done).onSubmit { focus = nil }
            }.modifier(TripField()).textInputAutocapitalization(.characters)
                .autocorrectionDisabled().disabled(state.busy)
            if !state.passport.isEmpty && !state.canSubmit && !state.first.isEmpty && !state.last.isEmpty {
                Text(t(.format))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(t(.destination)).font(.headline)
            Picker(t(.destination), selection: $state.channel) {
                Text("SMS").tag("sms")
                Text(t(.email)).tag("email")
            }.pickerStyle(.segmented).disabled(state.busy)
                .accessibilityLabel(t(.destination))
            Text(t(.contact)).font(.footnote).foregroundStyle(.secondary)
            notice
            primary(t(.send), enabled: state.canSubmit) {
                focus = nil
                Task { await state.requestCode() }
            }
        }.modifier(TripCard())
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t(.verify)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(state.channel == "sms" ? t(.smsSent) : t(.emailSent))
                .font(.subheadline).foregroundStyle(.secondary)
            TextField(t(.code), text: $state.code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                .font(.title2.monospacedDigit()).multilineTextAlignment(.center)
                .environment(\.layoutDirection, .leftToRight).focused($focus, equals: .code)
                .modifier(TripField()).disabled(state.busy)
                .onChange(of: state.code) { _, raw in
                    let digits = TripAccessState.digits(raw)
                    if digits != raw { state.code = digits }
                }
            if let end = state.deadline {
                HStack {
                    Text(t(.time))
                    Text(Date(timeIntervalSince1970: Double(end)), style: .timer).monospacedDigit()
                }.font(.footnote).foregroundStyle(.secondary)
            }
            notice
            primary(t(.open), enabled: state.validCode) {
                focus = nil
                Task { await state.verifyCode() }
            }
            Button(t(.newCode)) { state.changeIdentity() }
                .frame(maxWidth: .infinity, minHeight: 44).disabled(state.busy)
        }.modifier(TripCard())
    }

    @ViewBuilder private var details: some View {
        if let info = state.status {
            payment(info)
            documents(info.journey?.documents ?? [])
            if let journey = info.journey {
                program(journey)
                hotels(journey)
            }
            telegram
            if let date = state.lastCheck {
                LabeledContent(t(.updated), value: date.formatted(.dateTime.hour().minute().locale(t.locale)))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        notice
        primary(state.status == nil ? t(.load) : t(.refresh)) { Task { await state.refresh() } }
        if (state.preview?.party ?? 0) > 1 {
            Button {
                confirmingSwitch = true
            } label: {
                Label(t(.traveler), systemImage: "person.2")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .confirmationDialog(t(.switchPrompt), isPresented: $confirmingSwitch, titleVisibility: .visible) {
                Button(t(.traveler)) { Task { await state.switchTraveler() } }
                Button(t(.cancel), role: .cancel) {}
            }
        }
        Button(t(.end), action: close)
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder private var telegram: some View {
        if state.telegramReady || state.telegramPaired || state.telegramMessage != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text(t(.alerts)).font(.headline).accessibilityAddTraits(.isHeader)
                if state.telegramPaired {
                    Label(t(.paired), systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    Button(t(.disconnect), role: .destructive) { confirmingDisconnect = true }
                        .frame(minHeight: 44)
                        .confirmationDialog(t(.disconnect), isPresented: $confirmingDisconnect) {
                            Button(t(.disconnect), role: .destructive) {
                                Task { await state.notifications(.disconnect) }
                            }
                            Button(t(.cancel), role: .cancel) {}
                        }
                } else if state.telegramReady {
                    Text(t(state.telegramPending ? .pending : .instructions))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(t(.connect)) {
                        guard let session = state.notificationSession else { return }
                        Task {
                            await state.notifications(.telegram) { url in
                                openURL(url) { opened in
                                    if !opened {
                                        Task { @MainActor in state.telegramLaunchFailed(session: session) }
                                    }
                                }
                            }
                        }
                    }.frame(minHeight: 44)
                }
                if let key = state.telegramMessage {
                    Text(t(key)).font(.footnote).foregroundStyle(.red)
                }
                if state.telegramPending || state.telegramMessage != nil {
                    Button(t(.check)) { Task { await state.notifications(.status) } }.frame(minHeight: 44)
                }
            }
            .disabled(state.notificationRequest != nil)
            .modifier(TripCard())
        }
    }

    private func payment(_ info: TripStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(info.dueMinor > 0 ? t(.balance) : t(.full)).font(.headline)
            Text(amount(info.dueMinor > 0 ? info.dueMinor : info.paidMinor))
                .font(.largeTitle.bold().monospacedDigit())
                .minimumScaleFactor(0.78).fixedSize(horizontal: false, vertical: true)
            ProgressView(value: Double(info.paidMinor), total: Double(info.totalMinor))
                .tint(.green).accessibilityHidden(true)
            LabeledContent(t(.total), value: amount(info.totalMinor))
            LabeledContent(t(.paid), value: amount(info.paidMinor))
            if (state.preview?.party ?? 0) > 1 {
                Text(t(.family)).font(.footnote).foregroundStyle(.secondary)
            }
        }.modifier(TripCard())
    }

    private func documents(_ items: [TripDocument]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t(.docs)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text(t(.empty)).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                Button {
                    Task { await state.openDocument(item) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text").font(.title3).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(documentName(item.kind)).font(.headline)
                            Text("PDF · " + t(.pages) + " · " + item.pages.formatted(.number.locale(t.locale))).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(state.busy)
            }
        }.modifier(TripCard())
    }

    @ViewBuilder private func program(_ item: TripJourney) -> some View {
        let phone = phoneURL(item.guidePhone)
        if ![item.group, item.bus, item.meeting, item.program, item.guideName].allSatisfy(\.isEmpty)
            || item.meetingAt != nil || phone != nil {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.group.isEmpty ? t(.group) : item.group).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if !item.bus.isEmpty { LabeledContent(t(.bus), value: item.bus) }
                if !item.meeting.isEmpty { LabeledContent(t(.meeting), value: item.meeting) }
                if let stamp = item.meetingAt {
                    let date = Date(timeIntervalSince1970: Double(stamp))
                    LabeledContent(t(.when), value: date.formatted(.dateTime.day().month(.wide).hour().minute().timeZone().locale(t.locale)))
                }
                if !item.program.isEmpty {
                    Divider()
                    Text(t(.program)).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(item.program).fixedSize(horizontal: false, vertical: true)
                }
                if !item.guideName.isEmpty { LabeledContent(t(.guide), value: item.guideName) }
                if let phone {
                    Link(destination: phone) { Label(t(.call), systemImage: "phone").frame(minHeight: 44) }
                }
            }.modifier(TripCard())
        }
    }

    @ViewBuilder private func hotels(_ item: TripJourney) -> some View {
        if !item.makkahHotel.isEmpty || !item.madinahHotel.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(t(.hotel)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                hotel(t(.makkah), item.makkahHotel, item.makkahRoom)
                hotel(t(.madinah), item.madinahHotel, item.madinahRoom)
            }.modifier(TripCard())
        }
    }

    @ViewBuilder private func hotel(_ city: String, _ name: String, _ room: String) -> some View {
        if !name.isEmpty {
            LabeledContent(city, value: room.isEmpty ? name : name + " · " + t(.room) + " " + room)
        }
    }

    @ViewBuilder private var notice: some View {
        if let message = state.message {
            Text(t(message)).font(.subheadline).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func primary(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).opacity(state.busy ? 0 : 1)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 54)
                .overlay { if state.busy { ProgressView().tint(Color(uiColor: .systemBackground)) } }
                .foregroundStyle(Color(uiColor: .systemBackground))
                .background(Color(uiColor: .label), in: Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled || state.busy).opacity(!enabled && !state.busy ? 0.48 : 1)
    }

    private func amount(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "USD").locale(t.locale))
    }

    private func phoneURL(_ value: String) -> URL? {
        guard value.range(of: #"^\+[1-9][0-9]{7,14}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "tel:" + value)
    }

    private func documentName(_ kind: String) -> String {
        switch kind {
        case "ticket": return t(.ticket)
        case "visa": return t(.visa)
        case "voucher": return t(.voucher)
        default: return t(.document)
        }
    }

    private func close() {
        state.close()
        dismiss()
    }
}

private struct TripCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

private struct TripField: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct TripDocumentReader: View {
    let data: Data
    let pages: Int
    let t: TripLanguage
    @State private var file: PDFDocument?
    @State private var failed = false

    var body: some View {
        Group {
            if let file {
                TripPDFCanvas(file: file).privacySensitive()
            } else if failed {
                ContentUnavailableView(t(.unavailableDoc), systemImage: "doc",
                                       description: Text(t(.backToTrip)))
            } else {
                ProgressView(t(.openDoc))
            }
        }
        // Keep page and zoom stable when a permission recheck completes.
        .task {
            guard file == nil else { return }
            guard let loaded = PDFDocument(data: data), !loaded.isEncrypted, loaded.pageCount == pages else {
                failed = true
                return
            }
            file = loaded
        }
        .onDisappear { file = nil }
    }
}

private struct TripPDFCanvas: UIViewRepresentable {
    let file: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = file
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== file { view.document = file; view.autoScales = true }
    }
    static func dismantleUIView(_ view: PDFView, coordinator: Void) { view.document = nil }
}
#endif
