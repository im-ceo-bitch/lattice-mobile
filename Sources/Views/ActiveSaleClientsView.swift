import SwiftUI

/// Session-local directory. Only assigned sales ever enter this view.
/// A page cursor is valid within one revision of the employee's directory.
@MainActor
struct ActiveSaleClientsView: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: () -> Bool
    let onAccessDenied: @MainActor () async -> Void
    var embedded = false
    var onOpenRegistry: (() -> Void)? = nil
    var onDetailChange: (Bool) -> Void = { _ in }
    var tabVisible = true
    @Environment(\.scenePhase) private var phase
    @StateObject private var cadence = AgencyPollingCadence(interval: 6)
    @State private var reads = AgencyWorkspaceReads()
    @State private var rows: [ActiveSaleClientPage.Row] = []
    @State private var selected: Selection?
    @State private var revision: Int?
    @State private var nextPage: Int?
    @State private var query = ""
    @State private var message: String?
    @State private var loadingMore = false

    private struct Selection: Hashable {
        let id = UUID()
        let row: ActiveSaleClientPage.Row
    }
    private var visible: Bool { tabVisible && phase == .active && selected == nil }
    private var matching: [ActiveSaleClientPage.Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return rows }
        return rows.filter { row in
            row.name.localizedStandardContains(term) || row.title.localizedStandardContains(term) ||
                row.sandboxMode?.exampleLabel.localizedStandardContains(term) == true
        }
    }

    var body: some View {
        List {
            if let onOpenRegistry {
                Button(action: onOpenRegistry) {
                    Label("CRM агентства", systemImage: "rectangle.stack")
                }
            }
            if let message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Обновить") { Task { await load(force: true) } }
                }
            }
            if revision == nil && message == nil { ProgressView() }
            if revision != nil {
                if matching.isEmpty {
                    ContentUnavailableView(rows.isEmpty ? "Пока нет анкет" : "Совпадений нет",
                        systemImage: "person.text.rectangle", description: Text(rows.isEmpty
                            ? "Сохраните анкету в активной продаже. Здесь появится карточка каждого паломника."
                            : "Поиск по загруженным анкетам."))
                }
                ForEach(matching) { row in
                    Button { selected = Selection(row: row) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.name).font(.headline).foregroundStyle(.primary)
                                Text(row.title + " · " + Self.day(row.startDay))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let mode = row.sandboxMode, let phase = row.sandboxPhase {
                                    Text(mode.exampleLabel + " · " + phase.title)
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(row.state == "reserved" ? "Забронировано" : "Черновик")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if nextPage != nil {
                    Button("Показать ещё") { Task { await load(force: true, append: true) } }
                        .disabled(loadingMore)
                }
            }
        }
        .navigationTitle(embedded ? "Клиенты" : "Мои клиенты").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, prompt: "Имя или пакет")
        .toolbar(embedded && selected == nil ? .visible : .hidden, for: .tabBar)
        .onChange(of: selected != nil) { _, open in onDetailChange(open) }
        .refreshable { await load(force: true) }
        .navigationDestination(item: $selected) { route in
            ActiveSaleClientDestination(client: client, org: org, id: route.row.saleID,
                valid: { valid() && selected == route }, onAccessDenied: onAccessDenied, focus: route.row)
                .id(route.id).toolbar(.hidden, for: .tabBar)
        }
        .task(id: visible) {
            guard visible else { return }
            while !Task.isCancelled && valid() {
                await load()
                try? await Task.sleep(for: .seconds(6))
            }
        }
        .onChange(of: visible) { _, active in
            if !active {
                reads.invalidate()
                loadingMore = false
                if revision == nil && message == nil { cadence.reset() }
            }
        }
        .onChange(of: phase) { _, p in
            if p == .background {
                reads.invalidate(); rows = []; query = ""; selected = nil
                message = nil; revision = nil; nextPage = nil; cadence.reset()
            }
        }
        .privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }

    private static func day(_ value: Int) -> String {
        Date(timeIntervalSince1970: Double(value) * 86400).formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }

    private func load(force: Bool = false, append: Bool = false) async {
        guard visible && valid(), !reads.inFlight, !append || nextPage != nil,
              cadence.begin(force: force), let key = reads.begin() else { return }
        func current() -> Bool { valid() && visible && !Task.isCancelled && reads.generation == key }
        if append { loadingMore = true }
        defer {
            reads.finish(key)
            if key == reads.generation && loadingMore { loadingMore = false }
        }
        do {
            if !force, let last = revision {
                let clock = try await client.saleClock(org)
                guard current() else { return }
                if last == clock {
                    if message != nil { message = nil }
                    cadence.succeed()
                    return
                }
            }
            let page = append ? nextPage ?? 0 : 0
            let result = try await client.saleClients(org, page: page, revision: append ? revision : nil)
            guard current() else { return }
            if append {
                let seen = Set(rows.map(\.id))
                guard !result.items.contains(where: { seen.contains($0.id) }) else { throw KeplerOrganizations.Fault.conflict }
                rows.append(contentsOf: result.items)
            } else if rows != result.items { rows = result.items }
            revision = result.revision
            nextPage = result.more ? result.page + 1 : nil
            message = nil; cadence.succeed()
        } catch {
            guard current() else { return }
            let lost = activeSaleAccessLost(error)
            if lost { rows = []; revision = nil; nextPage = nil; query = "" }
            if (error as? AgencySalesContract.Rejected)?.code == "CLIENT_LIST_CHANGED" {
                nextPage = nil
                message = "Список изменился на другом устройстве. Обновите его перед продолжением."
            } else { message = activeSaleError(error) }
            cadence.fail(accessLost: lost)
            if activeSaleMembershipDenied(error) { await onAccessDenied() }
        }
    }
}
