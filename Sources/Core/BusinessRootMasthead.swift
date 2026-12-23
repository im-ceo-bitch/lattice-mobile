import SwiftUI
import UIKit

private struct BusinessSecondaryPageKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var businessSecondaryPage: Bool {
        get { self[BusinessSecondaryPageKey.self] }
        set { self[BusinessSecondaryPageKey.self] = newValue }
    }
}

/// White content masthead. No content-layer mesh or glass card.
struct BusinessRootMasthead: View {
    let section: BusinessWorkspaceSection
    var pills: AnyView? = nil
    var notifications: AnyView? = nil
    var onRefresh: () -> Void
    @EnvironmentObject private var setup: OperatorSetupStore
    @EnvironmentObject private var sidebar: BusinessSidebarStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.businessQuickAccessAvailable) private var quickAccessAvailable
    @Environment(\.businessSecondaryPage) private var isSecondary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    BusinessBrandLogo(width: 136)
                    BusinessBrandLogo(width: 106)
                    BusinessBrandLogo(width: 80)
                }.frame(height: 36)
                Spacer(minLength: 6)
                if isSecondary {
                    control("xmark", label: "Закрыть") { dismiss() }
                } else if quickAccessAvailable && section == navigation.selection {
                    control("ellipsis", label: "Быстрый доступ") { sidebar.open() }
                }
                if let notifications { notifications }
                control("arrow.clockwise", label: "Обновить") { onRefresh() }
            }
            .padding(.horizontal, BusinessDesign.Space.page)
            if section == .overview || section == .account, !setup.saved.trimmedName.isEmpty {
                HStack(spacing: 8) {
                    if let data = setup.saved.logo, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: 32, height: 32).accessibilityHidden(true)
                    }
                    Text(setup.saved.trimmedName + " · Черновик на устройстве")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, BusinessDesign.Space.page)
            }
            BusinessPageHeading(title: section.title)
                .padding(.horizontal, BusinessDesign.Space.page)
            if let pills { pills }
        }
        .padding(.top, 10)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BusinessDesign.background)
    }

    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(BusinessDesign.ink)
                .frame(width: 44, height: 44)
                .businessGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Scrollable navigation segments are intentionally not compressed to fit.
/// Full labels, native interaction on the selected control and stable identity.
struct BusinessHeaderPills: View {
    @Environment(\.agencyBrand) private var brand
    let labels: [String]
    let selected: Int
    let select: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewport: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(labels.indices, id: \.self) { index in
                        Button {
                            select(index)
                        } label: {
                            segment(labels[index], active: index == selected)
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityIdentifier("business.segment.\(index)")
                        .accessibilityValue("\(index + 1) из \(labels.count)")
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, BusinessDesign.Space.page)
            }
            .background {
                GeometryReader { size in
                    Color.clear.onChange(of: size.size.width, initial: true) { _, width in
                        viewport = width
                        if labels.indices.contains(selected) { proxy.scrollTo(selected, anchor: .center) }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: selected, initial: true) { _, index in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    private func segment(_ title: String, active: Bool) -> some View {
        let limit = max(44, viewport - BusinessDesign.Space.page * 2 - 32)
        return ViewThatFits(in: .horizontal) {
            Text(title).fixedSize(horizontal: true, vertical: false)
            Text(title).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
            .frame(maxWidth: viewport > 0 ? limit : nil)
            .font(.subheadline.weight(active ? .semibold : .medium))
            .foregroundStyle(active ? (brand.hex == nil ? BusinessDesign.ink : brand.tint) : BusinessDesign.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: BusinessDesign.Size.tap)
            .background(active ? BusinessDesign.secondarySurface : Color.clear, in: Capsule())
            .modifier(BusinessSelectedNavigationMaterial(active: active))
            .contentShape(Capsule())
    }
}

/// Only the selected navigation segment participates in the system glass layer.
private struct BusinessSelectedNavigationMaterial: ViewModifier {
    let active: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), active {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
        }
    }
}
