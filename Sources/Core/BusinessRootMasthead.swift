import SwiftUI
import IumrahClientConfigurator

/// Shared scrolling masthead. The client atlas and Metal shader are reused unchanged.
struct BusinessRootMasthead: View {
    let section: BusinessWorkspaceSection
    var pills: AnyView? = nil
    var onRefresh: () -> Void
    @EnvironmentObject private var sidebar: BusinessSidebarStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.businessQuickAccessAvailable) private var quickAccessAvailable

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                if quickAccessAvailable {
                    control("line.3.horizontal", label: "Быстрый доступ") { sidebar.open() }
                } else { Color.clear.frame(width: 44, height: 44) }
                Spacer(minLength: 0)
                BusinessBrandLogo(width: 150, foreground: .white).frame(height: 42)
                Spacer(minLength: 0)
                control("arrow.clockwise", label: "Обновить") { onRefresh() }
            }
            .padding(.horizontal, 18)
            Text(section.title).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(.white).padding(.horizontal, 18)
                .accessibilityAddTraits(.isHeader)
            if let pills { pills }
        }
        .padding(.top, 14).padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { IumrahWorldDotsHeaderBackground(isAnimating: navigation.selection == section).environment(\.colorScheme, .light) }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
        .environment(\.colorScheme, .dark)
    }
    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white).frame(width: 44, height: 44)
                .businessGlass(in: Circle(), interactive: true)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct BusinessHeaderPills: View {
    let labels: [String]
    let selected: Int
    let select: (Int) -> Void
    var body: some View {
        IumrahHeaderPills(labels: labels, symbols: [], selection: selected, onSelect: select)
    }
}
