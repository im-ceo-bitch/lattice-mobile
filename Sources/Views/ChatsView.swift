import Foundation
import PhotosUI
import SwiftUI
import UIKit

private func businessPilgrimName(_ booking: BookingSummary?) -> String {
    let value = booking?.clientName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return value.isEmpty || value == "Паломник" ? "Имя не синхронизировано" : value
}

private enum ChatFilter: String, CaseIterable, Identifiable {
    case all = "Все"
    case new = "Новые"
    case active = "В процессе"
    case completed = "Завершённые"
    case app = "Приложение"
    case telegram = "Telegram"
    case archive = "Архив"
    var id: String { rawValue }
}

private enum BusinessInboxItem: Identifiable {
    case app(ChatThread), telegram(TelegramCareThread)
    var id: String { switch self { case .app(let t): return "app:" + t.id; case .telegram(let t): return "tg:" + t.id } }
    var date: String { switch self { case .app(let t): return t.lastMessageAt; case .telegram(let t): return t.updatedAt } }
}

struct ChatsView: View {
    @Environment(\.businessAdaptiveLayout) private var layout
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var auth: AuthStore
    @State private var archivedThreads: [String: String] = [:]
    @State private var archiveAccount: String?
    @State private var pendingArchive: ChatThread?
    @State private var showArchiveConfirmation = false
    @State private var search = ""
    @State private var telegramThreads: [TelegramCareThread] = []
    @State private var telegramError: String?
    @State private var telegramArchive: [String: String] = [:]
    @State private var pinned: Set<String> = []
    @State private var telegramGeneration = UUID()
    @State private var selectedTelegram: TelegramCareThread?

    @State private var threads: [ChatThread] = []
    @State private var bookings: [BookingSummary] = []
    @State private var filter: ChatFilter = .all
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var selectedThread: ChatThread?
    @State private var pushedThread: ChatThread?
    @State private var loadGeneration = UUID()
    @State private var hasLoadedThreads = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if layout.supportsTwoPaneWorkspace {
                desktopWorkspace
            } else {
                compactWorkspace
            }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .overlay { if loading && !hasLoadedThreads { ProgressView() } }
        .task { await load(); openPendingChat() }
        .task { while !Task.isCancelled { await loadTelegram(); try? await Task.sleep(for: .seconds(15)) } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatOpen)) { _ in
            Task { await load(); openPendingChat() }
        }
        .navigationDestination(isPresented: Binding(get: { pushedThread != nil }, set: { if !$0 { pushedThread = nil } })) {
            if let thread = pushedThread { ChatConversationView(thread: thread) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("iumrah.business.bookingOperationsChanged"))) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatChanged)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatRead)) { _ in
            Task { await load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .onChange(of: filter) { _, _ in
            if let selectedTelegram, !filteredTelegram.contains(where: { $0.id == selectedTelegram.id }) { self.selectedTelegram = nil }
            guard layout.supportsTwoPaneWorkspace else { return }
            if let selectedThread,
               !filteredThreads.contains(where: { $0.id == selectedThread.id }) {
                self.selectedThread = filteredThreads.first
            }
        }
        .refreshable { await load(); await loadTelegram() }
        .confirmationDialog("Убрать чат из основного списка?", isPresented: $showArchiveConfirmation, titleVisibility: .visible) {
            Button("Убрать в архив", role: .destructive) { if let thread = pendingArchive { archive(thread) }; pendingArchive = nil }
            Button("Отмена", role: .cancel) { pendingArchive = nil }
        } message: { Text("Переписка и бронирования сохранятся. Архив действует только на этом устройстве. Новое сообщение вернёт чат в основной список.") }
    }

    private func openPendingChat() {
        guard let key = BusinessNotificationRoute.pendingChat,
              let thread = threads.first(where: { $0.id == key || $0.booking?.id == key || $0.relatedBookings.contains(where: { $0.id == key }) }) else { return }
        restore(thread)
        filter = .all; search = ""
        if layout.supportsTwoPaneWorkspace { selectedTelegram = nil; selectedThread = thread } else { pushedThread = thread }
        BusinessNotificationRoute.pendingChat = nil
    }

    private var compactWorkspace: some View {
        List {
            BusinessRootMasthead(section: .chats, pills: AnyView(chatRootPills), onRefresh: { Task { await load(); await loadTelegram() } })
                .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            threadListHeader
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            if filteredThreads.isEmpty && filteredTelegram.isEmpty && !loading {
                ContentUnavailableView(search.isEmpty ? emptyTitle : "Ничего не найдено", systemImage: "message", description: Text(search.isEmpty ? emptySubtitle : "Измените поисковый запрос."))
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            ForEach(inboxItems) { item in
                switch item {
                case .telegram(let thread):
                    NavigationLink { TelegramCareConversation(thread: thread) } label: { telegramRow(thread) }
                        .listRowSeparator(.visible).listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button { toggleTelegramArchive(thread) } label: { Label(isTelegramArchived(thread) ? "Вернуть" : "В архив", systemImage: "archivebox") }.tint(.gray) }
                        .contextMenu { Button(isTelegramArchived(thread) ? "Вернуть" : "В архив") { toggleTelegramArchive(thread) }; Button(pinned.contains(item.id) ? "Открепить" : "Закрепить") { togglePin(item.id) } }
                case .app(let thread):
                    NavigationLink { ChatConversationView(thread: thread) } label: { appRow(thread) }
                        .listRowSeparator(.visible).listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if isArchived(thread) { Button { restore(thread) } label: { Label("Вернуть", systemImage: "arrow.uturn.backward") }.tint(.gray) }
                            else { Button { pendingArchive = thread; showArchiveConfirmation = true } label: { Label("В архив", systemImage: "archivebox") }.tint(.gray) }
                        }.contextMenu { threadActions(thread) }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var inboxItems: [BusinessInboxItem] {
        (filteredThreads.map(BusinessInboxItem.app) + filteredTelegram.map(BusinessInboxItem.telegram)).sorted { a,b in
            let ap = pinned.contains(a.id), bp = pinned.contains(b.id)
            if ap != bp { return ap }
            return a.date == b.date ? a.id < b.id : a.date > b.date
        }
    }
    private func appRow(_ thread: ChatThread) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text("Приложение").font(.caption).foregroundStyle(.secondary); if pinned.contains("app:" + thread.id) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }; Spacer() }
            ThreadCard(thread: thread, showsChevron: false)
        }
    }
    private var filteredTelegram: [TelegramCareThread] {
        guard filter == .all || filter == .telegram || filter == .archive else { return [] }
        return telegramThreads.filter { thread in
            (filter == .archive ? isTelegramArchived(thread) : !isTelegramArchived(thread)) && (search.isEmpty || thread.name.localizedCaseInsensitiveContains(search) || thread.preview.localizedCaseInsensitiveContains(search))
        }.sorted { a,b in
            let ap = pinned.contains("tg:" + a.id), bp = pinned.contains("tg:" + b.id)
            return ap == bp ? a.updatedAt > b.updatedAt : ap
        }
    }
    private func isTelegramArchived(_ thread: TelegramCareThread) -> Bool { telegramArchive[thread.id] == thread.updatedAt }
    private func toggleTelegramArchive(_ thread: TelegramCareThread) {
        bindArchive(); guard let account = archiveAccount else { return }
        if isTelegramArchived(thread) { telegramArchive.removeValue(forKey: thread.id) } else { telegramArchive[thread.id] = thread.updatedAt }
        UserDefaults.standard.set(telegramArchive, forKey: "iumrah.business.telegramArchive." + account)
        if selectedTelegram?.id == thread.id { selectedTelegram = nil }
    }
    private func togglePin(_ id: String) {
        bindArchive(); guard let account = archiveAccount else { return }
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
        UserDefaults.standard.set(Array(pinned), forKey: "iumrah.business.chatPins." + account)
    }
    private func telegramRow(_ thread: TelegramCareThread) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "paperplane.circle.fill").font(.largeTitle).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text(thread.name).font(.headline); if pinned.contains("tg:" + thread.id) { Image(systemName: "pin.fill").font(.caption) }; Spacer(); Text(thread.mode == "human" ? "Оператор" : "Авто").font(.caption).foregroundStyle(.secondary) }
                Text("Telegram · " + thread.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }.padding(.vertical, 12)
    }
    @MainActor private func loadTelegram() async {
        bindArchive(); let account = archiveAccount; let token = UUID(); telegramGeneration = token
        do { let values = try await APIClient.shared.telegramCareThreads(); guard telegramGeneration == token, archiveAccount == account, !Task.isCancelled else { return }; telegramThreads = values; telegramError = nil }
        catch { if telegramGeneration == token && !Task.isCancelled { telegramError = "Не удалось обновить диалоги" } }
    }
    private var archiveKey: String? { archiveAccount.map { "iumrah.business.chatArchive.v1." + $0 } }
    private func bindArchive() {
        let account = auth.user?.login
        guard account != archiveAccount else { return }
        archiveAccount = account
        telegramThreads = []; selectedTelegram = nil
        telegramArchive = account.flatMap { UserDefaults.standard.dictionary(forKey: "iumrah.business.telegramArchive." + $0) as? [String:String] } ?? [:]
        pinned = Set(account.flatMap { UserDefaults.standard.stringArray(forKey: "iumrah.business.chatPins." + $0) } ?? [])
        archivedThreads = archiveKey.flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: String] } ?? [:]
    }
    private func persistArchive() {
        if let key = archiveKey { UserDefaults.standard.set(archivedThreads, forKey: key) }
    }
    private func isArchived(_ thread: ChatThread) -> Bool { archivedThreads[thread.id] == thread.lastMessageAt }
    private func archive(_ thread: ChatThread) {
        bindArchive()
        guard archiveAccount != nil else { return }
        archivedThreads[thread.id] = thread.lastMessageAt
        persistArchive()
        if selectedThread?.id == thread.id { selectedThread = filteredThreads.first }
    }
    private func restore(_ thread: ChatThread) {
        if archivedThreads.removeValue(forKey: thread.id) != nil { persistArchive() }
        if filter == .archive, selectedThread?.id == thread.id { selectedThread = filteredThreads.first }
    }
    @ViewBuilder private func threadActions(_ thread: ChatThread) -> some View {
        Button(pinned.contains("app:" + thread.id) ? "Открепить" : "Закрепить") { togglePin("app:" + thread.id) }
        if isArchived(thread) {
            Button { restore(thread) } label: { Label("Вернуть из архива", systemImage: "arrow.uturn.backward") }
        } else {
            Button { pendingArchive = thread; showArchiveConfirmation = true } label: { Label("Убрать из списка", systemImage: "archivebox") }
        }
    }

    private var desktopWorkspace: some View {
        HStack(spacing: 0) {
            ScrollView {
                threadListContent(navigates: false)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .frame(width: layout.listPaneWidth)
            .background(BusinessDesign.background)

            Divider()

            Group {
                if let selectedTelegram { TelegramCareConversation(thread: selectedTelegram).id(selectedTelegram.id) }
                else if let selectedThread {
                    BusinessAdaptivePaneHost {
                        ChatConversationView(thread: selectedThread)
                    }
                    .id(selectedThread.id)
                } else {
                    ContentUnavailableView(
                        "Выберите чат",
                        systemImage: "message",
                        description: Text("Диалог откроется здесь, а список поездок останется доступен слева.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BusinessDesign.background)
        }
    }

    private var chatRootPills: some View {
        VStack(spacing: 12) {
            BusinessHeaderPills(labels: ChatFilter.allCases.map(\.rawValue), selected: ChatFilter.allCases.firstIndex(of: filter) ?? 0) { filter = ChatFilter.allCases[$0] }
            HStack { Image(systemName: "magnifyingglass"); TextField("Имя, iumrah ID или номер брони", text: $search) }
                .padding(.horizontal, 16).frame(minHeight: 48).foregroundStyle(.white).businessGlass(in: Capsule()).padding(.horizontal, 18)
        }
    }
    private var threadListHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            if layout.supportsTwoPaneWorkspace {
                BusinessRootMasthead(section: .chats, pills: AnyView(chatRootPills), onRefresh: { Task { await load(); await loadTelegram() } })
            }
            NavigationLink { NewChatBookingPicker(bookings: bookings) } label: { Label("Новый чат", systemImage: "square.and.pencil") }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(bookings.isEmpty)
            if let telegramError { Label("Telegram: " + telegramError, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary) }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }

        }
    }

    @ViewBuilder
    private func threadListContent(navigates: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            threadListHeader
            if filteredThreads.isEmpty && filteredTelegram.isEmpty && !loading {
                ContentUnavailableView(search.isEmpty ? emptyTitle : "Ничего не найдено", systemImage: "message", description: Text(search.isEmpty ? emptySubtitle : "Измените поисковый запрос."))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 42)
            } else {
                ForEach(inboxItems) { item in
                    switch item {
                    case .telegram(let thread):
                        Button { selectedTelegram = thread; selectedThread = nil } label: { telegramRow(thread) }.buttonStyle(.plain)
                            .contextMenu { Button(isTelegramArchived(thread) ? "Вернуть" : "В архив") { toggleTelegramArchive(thread) }; Button(pinned.contains(item.id) ? "Открепить" : "Закрепить") { togglePin(item.id) } }
                    case .app(let thread):
                        Button { selectedTelegram = nil; selectedThread = thread } label: { appRow(thread) }.buttonStyle(.plain)
                            .contextMenu { threadActions(thread) }
                    }
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(ChatFilter.allCases) { item in
                    Button { withAnimation(.snappy(duration: 0.25)) { filter = item } } label: {
                        HStack(spacing: 6) {
                            Text(item.rawValue)
                            if item == .new || item == .archive {
                                let count = threads.filter { $0.unreadForStaff && (item == .archive ? isArchived($0) : !isArchived($0)) }.count
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(BusinessDesign.secondarySurface, in: Capsule())
                                }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BusinessDesign.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(item == filter ? BusinessDesign.secondarySurface : Color.clear, in: Capsule())
                        .businessGlass(in: Capsule(), interactive: true)
                        .accessibilityAddTraits(item == filter ? .isSelected : [])
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var scopedThreads: [ChatThread] {
        let main = threads.filter { !isArchived($0) }
        switch filter {
        case .all, .app: return main
        case .telegram: return []
        case .new: return main.filter(\.unreadForStaff)
        case .active: return main.filter { !isCompleted($0.booking) }
        case .completed: return main.filter { isCompleted($0.booking) }
        case .archive: return threads.filter { isArchived($0) }
        }
    }
    private var filteredThreads: [ChatThread] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return scopedThreads.filter { thread in
            query.isEmpty || [thread.pilgrimName ?? businessPilgrimName(thread.booking), thread.pilgrimID ?? "", thread.booking?.bookingDisplayNumber ?? "", thread.lastMessagePreview].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { a,b in
            let ap = pinned.contains("app:" + a.id), bp = pinned.contains("app:" + b.id)
            return ap == bp ? a.lastMessageAt > b.lastMessageAt : ap
        }
    }

    private func isCompleted(_ booking: BookingSummary?) -> Bool {
        guard let booking else { return false }
        if let raw = booking.operationStatus, let status = TripStatus(rawValue: raw) { return status.isCompleted }
        return booking.status == .completed
    }

    private var emptyTitle: String {
        switch filter {
        case .all, .app, .telegram: return "Чатов пока нет"
        case .new: return "Новых сообщений нет"
        case .active: return "Активных чатов нет"
        case .completed: return "Завершённых чатов нет"
        case .archive: return "Архив пуст"
        }
    }

    private var emptySubtitle: String {
        switch filter {
        case .all, .app, .telegram: return "Здесь появятся диалоги с клиентами."
        case .new: return "Непрочитанные сообщения появятся здесь."
        case .active, .completed: return "Чаты сгруппированы по статусу связанной поездки."
        case .archive: return "Убранные из списка чаты можно восстановить. Архив локальный."
        }
    }

    @MainActor private func load() async {
        bindArchive()
        let generation = UUID()
        loadGeneration = generation
        if threads.isEmpty { loading = true }
        defer { if loadGeneration == generation { loading = false } }
        errorMessage = nil
        do {
            async let chatThreadsRequest = APIClient.shared.businessChatThreads()
            async let bookingsRequest = APIClient.shared.bookings()
            let cloudThreads = try await chatThreadsRequest
            // The server's conversation list is authoritative even if the separate booking lookup fails.
            let resolvedBookings: [BookingSummary]
            var bookingLookupError: String?
            do { resolvedBookings = try await bookingsRequest }
            catch is CancellationError { return }
            catch {
                resolvedBookings = bookings
                bookingLookupError = "Не удалось обновить связанные поездки: " + error.localizedDescription
            }
            guard !Task.isCancelled, loadGeneration == generation else { return }
            bookings = resolvedBookings
            errorMessage = bookingLookupError
            let bookingsByID = Dictionary(resolvedBookings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            threads = cloudThreads.map { cloud in
                let booking = bookingsByID[cloud.bookingID]
                return ChatThread(
                    conversationID: cloud.id,
                    booking: booking,
                    pilgrimID: cloud.pilgrimID ?? booking?.pilgrimID,
                    pilgrimName: cloud.pilgrimName,
                    tripCount: cloud.tripCount ?? 1,
                    relatedBookings: cloud.pilgrimID.map { owner in resolvedBookings.filter { $0.pilgrimID == owner } } ?? (booking.map { [$0] } ?? []),
                    lastMessageAt: cloud.lastMessageAt,
                    lastMessagePreview: cloud.lastMessagePreview,
                    lastSenderType: cloud.lastSenderType,
                    unreadForStaff: cloud.unreadForStaff
                )
            }
            // Only a changed last-message timestamp restores an archived thread.
            for thread in threads where archivedThreads[thread.id] != nil && !isArchived(thread) { archivedThreads.removeValue(forKey: thread.id) }
            persistArchive()
            if !hasLoadedThreads, threads.filter(\.unreadForStaff).isEmpty, filter == .new { filter = .active }
            hasLoadedThreads = true
            navigation.unreadChatCount = threads.filter(\.unreadForStaff).count
            if layout.supportsTwoPaneWorkspace {
                if let selectedThread,
                   let refreshed = filteredThreads.first(where: { $0.id == selectedThread.id }) {
                    self.selectedThread = refreshed
                } else {
                    selectedThread = filteredThreads.first
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

private struct ThreadCard: View {
    let thread: ChatThread
    var showsChevron = true

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                Circle().fill(BusinessDesign.secondarySurface)
                Text(initials).font(.headline.weight(.bold))
            }
            .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(thread.pilgrimName ?? businessPilgrimName(thread.booking))
                        .font(.subheadline.bold()).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(chatTime(thread.lastMessageAt)).font(.caption2).foregroundStyle(.tertiary)
                }
                Text(thread.lastMessagePreview.isEmpty ? "Нет сообщений" : thread.lastMessagePreview)
                    .font(.subheadline).foregroundStyle(thread.unreadForStaff ? .primary : .secondary)
                    .fontWeight(thread.unreadForStaff ? .semibold : .regular).lineLimit(2)
                HStack(spacing: 5) {
                    Text(thread.pilgrimID.map { "iumrah ID \($0)" } ?? "iumrah ID —").monospaced()
                    Text("·")
                    Text("Поездок: \(thread.tripCount)")
                    if let number = thread.booking?.bookingDisplayNumber { Text("· \(number)").monospaced() }
                    if thread.unreadForStaff { Spacer(); Circle().fill(BusinessDesign.accent).frame(width: 8, height: 8) }
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 10)
    }

    private var initials: String {
        let name = thread.pilgrimName ?? businessPilgrimName(thread.booking)
        return name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

private struct NewChatBookingPicker: View {
    let bookings: [BookingSummary]
    var body: some View {
        List(bookings) { booking in
            NavigationLink { ChatConversationView(booking: booking) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(businessPilgrimName(booking)).font(.subheadline.bold())
                    Text("\(booking.bookingDisplayNumber.map { "Бронь \($0)" } ?? "Бронь #----") · \(booking.pilgrimID.map { "Iumrah ID \($0)" } ?? "Iumrah ID —") · \(booking.originCode) → \(booking.outboundDestination)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Новый чат").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }
}

struct ChatConversationView: View {
    @Environment(\.colorScheme) private var colorScheme

    let booking: BookingSummary?
    let conversationID: String
    let pilgrimID: String?
    let displayName: String
    let tripCount: Int
    let relatedBookings: [BookingSummary]

    init(booking: BookingSummary) {
        self.booking = booking
        conversationID = booking.id
        pilgrimID = booking.pilgrimID
        displayName = businessPilgrimName(booking)
        tripCount = 1
        relatedBookings = [booking]
    }

    init(thread: ChatThread) {
        booking = thread.booking
        conversationID = thread.id
        pilgrimID = thread.pilgrimID
        displayName = thread.pilgrimName ?? businessPilgrimName(thread.booking)
        tripCount = thread.tripCount
        relatedBookings = thread.relatedBookings
    }

    @State private var messages: [BusinessChatMessage] = []
    @State private var cursor = "0"
    @State private var scopeVersion: String?
    @State private var syncing = false
    @State private var pendingSync = false
    @State private var attemptedHistoryCache = false
    @State private var acknowledgedCursor: String?
    @State private var acknowledgedScope: String?
    @State private var retryText: String?
    @State private var retryMessageID: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var showQuickReplies = false
    @State private var loading = true
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @FocusState private var composerFocused: Bool

    private let bottomAnchorID = "business-chat-bottom"

    var body: some View {
        ScrollViewReader { proxy in
            conversation(proxy: proxy)
                .background { BusinessDesign.background.ignoresSafeArea() }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 6) {
                        if let errorMessage { errorBar(errorMessage) }
                        if showQuickReplies { quickReplies }
                        composer(proxy: proxy)
                    }
                    .businessAdaptiveDetailWidth()
                    .padding(.vertical, 8)
                    .background(BusinessDesign.background)
                    .overlay(alignment: .top) { Divider() }
                }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        pilgrimAvatar(size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(pilgrimID.map { "iumrah ID \($0)" } ?? "Паломник").font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !relatedBookings.isEmpty {
                        Menu {
                            ForEach(relatedBookings) { trip in
                                NavigationLink { BookingDetailView(bookingID: trip.id, initialSummary: trip) } label: {
                                    Text("\(trip.bookingDisplayNumber ?? "#----") · \(trip.status.shortLabel)")
                                }
                            }
                        } label: {
                            Image(systemName: "info.circle").font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                        }
                    }
                }
            }
            .task {
                await reload()
                await Task.yield()
                scrollToLatest(proxy, animated: false)
                await poll()
            }
            .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatChanged)) { event in
                if let key = event.object as? String,
                   key == conversationID || relatedBookings.contains(where: { $0.id == key }) {
                    Task { await reload() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await reload() } }
            }
            .onChange(of: selectedPhoto) { _, item in
                if let item { Task { await sendPhoto(item) } }
            }
            .onChange(of: messages.count) { _, _ in
                scrollToLatest(proxy)
            }
            .onChange(of: composerFocused) { _, focused in
                guard focused else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    scrollToLatest(proxy)
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.visible, for: .tabBar)
        .businessNavigationSurface()
    }

    private func conversation(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                bookingContext
                    .padding(.bottom, 10)

                if loading && messages.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Загрузка чата…")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 74)
                } else if messages.isEmpty {
                    VStack(spacing: 13) {
                        pilgrimAvatar(size: 74)
                        Text("Начните диалог")
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                        Text("Сообщения и фотографии сохраняются в iumrah Cloud.")
                            .font(.system(size: 15.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 34)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 58)
                } else {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if shouldShowDate(at: index) {
                            dateSeparator(message.createdAt)
                                .padding(.vertical, index == 0 ? 10 : 16)
                        }

                        BusinessChatMessageRow(
                            message: message,
                            pilgrimName: displayName,
                            groupStart: isGroupStart(at: index),
                            groupEnd: isGroupEnd(at: index),
                            timestampText: timeLabel(message.createdAt)
                        )
                        .id(message.id)
                        .padding(.bottom, isGroupEnd(at: index) ? 8 : 2)
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: .bottom)
                                    .combined(with: .scale(scale: 0.96, anchor: message.isStaff ? .bottomTrailing : .bottomLeading))
                                    .combined(with: .opacity),
                                removal: .opacity
                            )
                        )
                    }
                }

                Color.clear
                    .frame(height: 2)
                    .id(bottomAnchorID)
            }
            .businessAdaptiveDetailWidth()
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)

    }

    @ViewBuilder private var bookingContext: some View {
        if let booking {
        NavigationLink {
            BookingDetailView(bookingID: booking.id, initialSummary: booking)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "suitcase.rolling.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(booking.bookingDisplayNumber.map { "Бронь \($0)" } ?? "Бронь #----")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Text("·")
                    .foregroundStyle(.secondary)
                Text("\(booking.originCode) → \(booking.outboundDestination)")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .businessChatGlassSurface(in: Capsule(), interactive: true, tint: contextGlassTint)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        }
    }

    private func pilgrimAvatar(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(uiColor: .systemGray5))
            Text(pilgrimInitials)
                .font(.system(size: max(10, size * 0.34), weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .frame(width: size, height: size)
        .overlay { Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.65) }
    }

    private var pilgrimInitials: String {
        let name = displayName
        let result = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        return result.isEmpty ? "I" : result
    }

    private var quickReplies: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["Ассаляму алейкум! Чем могу помочь?", "Уточняем наличие и сообщим вам.", "Пожалуйста, проверьте данные поездки.", "Спасибо! Мы на связи."], id: \.self) { reply in
                    Button { draft = draft.isEmpty ? reply : draft + "\n" + reply; showQuickReplies = false; composerFocused = true } label: {
                        Text(reply).font(.caption.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 44).background(BusinessDesign.secondarySurface, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 12)
        }.accessibilityLabel("Быстрые ответы. Добавляются в черновик, не отправляются автоматически.")
    }
    private func composer(proxy: ScrollViewProxy) -> some View {
        // Keep the Business composer in parity with the proven client Care chat:
        // compact when empty, centered controls, and controlled growth for multiline text.
        BusinessChatGlassContainer(spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Button { showQuickReplies.toggle() } label: { Image(systemName: "text.bubble").frame(width: 44, height: 44).foregroundStyle(BusinessDesign.ink) }.buttonStyle(.plain).accessibilityLabel("Быстрые ответы")
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Group {
                        if sending && selectedPhoto != nil {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .businessChatGlassButton()
                .accessibilityLabel("Прикрепить фотографию")
                .disabled(sending)

                HStack(alignment: .center, spacing: 6) {
                    TextField("Сообщение…", text: $draft, axis: .vertical)
                        .focused($composerFocused)
                        .font(.body)
                        .textFieldStyle(.plain)
                        .lineLimit(1...3)
                        // Keep an empty vertical TextField at its true single-line
                        // height on iOS 26; grow only when actual extra lines exist.
                        .fixedSize(horizontal: false, vertical: true)
                        .submitLabel(.send)
                        .tint(BusinessDesign.ink)
                        .onSubmit {
                            guard canSend else { return }
                            send()
                        }
                        .padding(.leading, 14)
                        .padding(.vertical, 9)

                    if canSend || sending {
                        Button {
                            send()
                        } label: {
                            Group {
                                if sending {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .tint(.white)
                                } else {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 14.5, weight: .bold))
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(outgoingAccent, in: Circle())
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Отправить сообщение")
                        .disabled(!canSend)
                        .padding(.trailing, 5)
                        .transition(.scale(scale: 0.82).combined(with: .opacity))
                    }
                }
                .frame(minHeight: 48, alignment: .center)
                .contentShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                .onTapGesture { composerFocused = true }
                .businessChatGlassSurface(
                    in: RoundedRectangle(cornerRadius: 21, style: .continuous),
                    interactive: true,
                    tint: composerGlassTint
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? (composerFocused ? 0.20 : 0.10) : (composerFocused ? 0.07 : 0.025)),
                    radius: composerFocused ? 8 : 4,
                    y: composerFocused ? 3 : 1
                )
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: composerFocused)
                .animation(.spring(response: 0.28, dampingFraction: 0.84), value: canSend)
            }
        }
        .padding(.horizontal, 12)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending
    }

    private var outgoingAccent: Color {
        BusinessDesign.primaryControl
    }

    private var composerGlassTint: Color? {
        if colorScheme == .dark {
            return composerFocused ? outgoingAccent.opacity(0.16) : Color.white.opacity(0.045)
        }
        return composerFocused ? outgoingAccent.opacity(0.065) : Color.primary.opacity(0.018)
    }

    private var contextGlassTint: Color? {
        colorScheme == .dark ? Color.white.opacity(0.035) : Color.primary.opacity(0.012)
    }

    private func errorBar(_ message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .padding(.horizontal, 12)
    }

    @MainActor private func syncMessages() async throws {
        guard let sessionToken = BusinessSessionVault.sessionToken else { throw APIError.unauthorized }
        // Validate the conversation and scope with the server before displaying
        // cached staff messages. A new session never receives another session's cache.
        var snapshot: BusinessChatHistorySnapshot?
        if !attemptedHistoryCache, messages.isEmpty, cursor == "0" {
            attemptedHistoryCache = true
            snapshot = await APIClient.shared.cachedChatHistory(conversationID: conversationID)
        }
        var historyChanged = false
        for _ in 0..<20 {
            try Task.checkCancellation()
            let before = snapshot?.cursor ?? cursor
            let requestedScope = snapshot?.scope ?? scopeVersion
            let page = try await APIClient.shared.businessChatMessages(bookingID: conversationID, after: before, scope: requestedScope)
            try Task.checkCancellation()
            guard BusinessSessionVault.sessionToken == sessionToken else { throw CancellationError() }
            guard page.ok, let next = page.nextCursor, let scope = page.scopeVersion else {
                throw APIError.invalidResponse
            }
            // Unexpected scope changes must never append to a stale local history.
            if let requestedScope, requestedScope != scope, page.reset != true {
                historyChanged = true
                snapshot = nil; messages = []; cursor = "0"; scopeVersion = nil
                acknowledgedCursor = nil; acknowledgedScope = nil
                continue
            }
            if page.reset == true {
                historyChanged = true
                messages = []; acknowledgedCursor = nil; acknowledgedScope = nil
            } else if let snapshot {
                messages = snapshot.messages
            }
            snapshot = nil
            if !page.messages.isEmpty {
                historyChanged = true
                var indexed = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for message in page.messages { indexed[message.id] = message }
                messages = indexed.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
            }
            scopeVersion = scope
            cursor = next
            guard page.hasMore == true, cursor != before || page.reset == true else { break }
        }
        // Encode only when history changed, not on each empty polling response.
        // The snapshot contains the full fetched prefix, never a truncated cursor.
        if historyChanged, let scope = scopeVersion {
            await APIClient.shared.saveChatHistory(
                BusinessChatHistorySnapshot(messages: messages, cursor: cursor, scope: scope),
                conversationID: conversationID, sessionToken: sessionToken)
        }
        if let scope = scopeVersion, cursor != "0",
           acknowledgedCursor != cursor || acknowledgedScope != scope {
            try Task.checkCancellation()
            guard BusinessSessionVault.sessionToken == sessionToken else { throw CancellationError() }
            try await APIClient.shared.markBusinessChatRead(bookingID: conversationID, through: cursor, scope: scope)
            acknowledgedCursor = cursor
            acknowledgedScope = scope
            NotificationCenter.default.post(name: .iumrahBusinessChatRead, object: conversationID)
        }
    }

    @MainActor private func reload() async {
        if syncing { pendingSync = true; return }
        syncing = true
        defer { syncing = false; loading = false }
        // A push arriving during a request schedules a follow-up rather than being lost.
        for _ in 0..<3 {
            pendingSync = false
            do { try await syncMessages(); errorMessage = nil }
            catch is CancellationError { return }
            catch { errorMessage = error.localizedDescription; return }
            if !pendingSync { break }
        }
    }

    @MainActor private func poll() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(errorMessage == nil ? 15 : 30)) } catch { break }
            guard !Task.isCancelled, !sending, scenePhase == .active else { continue }
            await reload()
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        let messageID = retryText == text ? (retryMessageID ?? UUID().uuidString) : UUID().uuidString
        retryText = text; retryMessageID = messageID
        draft = ""; sending = true; errorMessage = nil
        Task { @MainActor in
            do {
                let message = try await APIClient.shared.sendBusinessChatMessage(bookingID: conversationID, body: text, clientMessageID: messageID)
                if !messages.contains(where: { $0.id == message.id }) { messages.append(message) }
                retryText = nil; retryMessageID = nil
                NotificationCenter.default.post(name: .iumrahBusinessChatRead, object: conversationID)
            } catch {
                if draft.isEmpty { draft = text }
                errorMessage = error.localizedDescription
            }
            sending = false
        }
    }

    @MainActor private func sendPhoto(_ item: PhotosPickerItem) async {
        sending = true; errorMessage = nil; selectedPhoto = nil
        do {
            guard let raw = try await item.loadTransferable(type: Data.self), let optimized = chatJPEG(raw) else { throw APIError.server("Не удалось подготовить фотографию") }
            let message = try await APIClient.shared.sendBusinessChatImage(bookingID: conversationID, data: optimized)
            if !messages.contains(where: { $0.id == message.id }) { messages.append(message) }
            NotificationCenter.default.post(name: .iumrahBusinessChatRead, object: conversationID)
        } catch { errorMessage = error.localizedDescription }
        sending = false
    }

    private func chatJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: size)
        let rendered = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return rendered.jpegData(compressionQuality: 0.78)
    }

    private func shouldShowDate(at index: Int) -> Bool {
        guard index >= 0, index < messages.count else { return false }
        if index == 0 { return true }
        guard let current = parseISO(messages[index].createdAt), let previous = parseISO(messages[index - 1].createdAt) else { return false }
        return !Calendar.current.isDate(current, inSameDayAs: previous)
    }

    private func isGroupStart(at index: Int) -> Bool {
        guard index > 0 else { return true }
        return !sameMessageGroup(messages[index - 1], messages[index])
    }

    private func isGroupEnd(at index: Int) -> Bool {
        guard index < messages.count - 1 else { return true }
        return !sameMessageGroup(messages[index], messages[index + 1])
    }

    private func sameMessageGroup(_ lhs: BusinessChatMessage, _ rhs: BusinessChatMessage) -> Bool {
        guard lhs.isStaff == rhs.isStaff,
              let first = parseISO(lhs.createdAt),
              let second = parseISO(rhs.createdAt) else { return false }
        return abs(second.timeIntervalSince(first)) < 120
    }

    private func dateSeparator(_ value: String) -> some View {
        Text(dateSeparatorLabel(value))
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }

    private func dateSeparatorLabel(_ value: String) -> String {
        guard let date = parseISO(value) else { return value }
        if Calendar.current.isDateInToday(date) {
            return "Сегодня, \(date.formatted(date: .omitted, time: .shortened))"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Вчера, \(date.formatted(date: .omitted, time: .shortened))"
        }
        return date.formatted(.dateTime.day().month(.wide).hour().minute())
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard !messages.isEmpty else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }
}

private func parseISO(_ value: String) -> Date? {
    let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
}

private func timeLabel(_ value: String) -> String {
    parseISO(value)?.formatted(date: .omitted, time: .shortened) ?? ""
}

private func chatTime(_ value: String) -> String {
    guard let date = parseISO(value) else { return "" }
    if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    return date.formatted(.dateTime.day().month(.abbreviated))
}
