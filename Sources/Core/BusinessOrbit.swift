import SwiftUI

/// Reusable Business Orbit. The existing native geometry and service reveals are
/// independent of the wordmark and the optional, company-scoped color palette.
struct BusinessOrbit: View {
    enum PaletteMode { case automatic, platform }

    var diameter: CGFloat = 240
    var pinnedSymbol: String? = nil
    var isActive = true
    var paletteMode: PaletteMode = .automatic
    var lightOnDark: Bool? = nil
    var services: [IumrahOrbitV5Service] = BusinessOrbit.defaultServices

    @Environment(\.agencyBrand) private var brand
    @Environment(\.colorScheme) private var colorScheme

    static let defaultServices: [IumrahOrbitV5Service] = [
        .init(id: "booking", symbol: "checkmark.seal.fill"),
        .init(id: "clients", symbol: "person.2.fill"),
        .init(id: "analytics", symbol: "chart.bar.fill"),
        .init(id: "flight", symbol: "airplane"),
        .init(id: "hotel", symbol: "building.2.fill"),
        .init(id: "chat", symbol: "bubble.left.and.bubble.right.fill"),
        .init(id: "sync", symbol: "arrow.triangle.2.circlepath"),
        .init(id: "security", symbol: "lock.shield.fill")
    ]

    private var palette: BusinessOrbitPalette {
        let dark = lightOnDark ?? (colorScheme == .dark)
        switch paletteMode {
        case .automatic: return .agency(hex: brand.hex, dark: dark)
        case .platform: return .platform(dark: dark)
        }
    }

    var body: some View {
        // The supplied transparent wordmark has 32% horizontal transparent padding.
        // 0.56 restores the original visible center-logo width (~0.38 of the frame).
        // Native template tint uses the exact same alpha mask in both themes.
        IumrahOrbitAdaptive(maxDiameter: diameter, logo: Image("BusinessOrbitWordmark"),
                           services: services, lightOnDark: lightOnDark,
                           accessibilityTitle: "iumrah Business", pinnedSymbol: pinnedSymbol,
                           isActive: isActive, logoWidthFraction: 0.56, palette: palette)
    }
}

#Preview("Orbit — platform") {
    BusinessOrbit(diameter: 240, paletteMode: .platform)
        .padding(20).background(Color.white).preferredColorScheme(.light)
}

#Preview("Orbit — agency") {
    BusinessOrbit(diameter: 240)
        .agencyBrand(AgencyBrandPalette("#176B52"))
        .padding(20).background(Color.black).preferredColorScheme(.dark)
}
