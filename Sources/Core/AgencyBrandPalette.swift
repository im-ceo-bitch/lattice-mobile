import SwiftUI
import UIKit

/// Scoped to one authenticated company. Never modifies global/static colors or
/// the existing staff/client brand. Security/status colors stay semantic.
struct AgencyBrandPalette: Equatable {
    let hex: String?
    init(_ hex: String? = nil) {
        if let hex, hex.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil {
            self.hex = hex.uppercased()
        } else { self.hex = nil }
    }
    private var rgb: UInt32? { hex.flatMap { UInt32($0.dropFirst(), radix: 16) } }
    private static func components(_ value: UInt32) -> (Double, Double, Double) {
        (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }
    private static func luminance(_ value: UInt32) -> Double {
        let (r,g,b) = components(value)
        func channel(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
    var fill: Color {
        guard let rgb else { return BusinessDesign.primaryControl }
        let (r,g,b) = Self.components(rgb)
        return Color(red: r, green: g, blue: b)
    }
    var onFill: Color {
        guard let rgb else { return BusinessDesign.onPrimaryControl }
        return Self.luminance(rgb) > 0.179 ? .black : .white
    }
    // For small labels/buttons on neutral surfaces, retain the brand hue while
    // mixing toward black/white until foreground contrast is adequate.
    var tint: Color {
        guard let rgb else { return BusinessDesign.accent }
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let (r,g,b) = Self.components(rgb)
            let target = dark ? 1.0 : 0.0
            for step in 0...20 {
                let m = Double(step) / 20
                let c = (r*(1-m)+target*m, g*(1-m)+target*m, b*(1-m)+target*m)
                let n = (UInt32(c.0*255)<<16)|(UInt32(c.1*255)<<8)|UInt32(c.2*255)
                let l = Self.luminance(n)
                let contrast = dark ? (l+0.05)/0.05 : 1.05/(l+0.05)
                if contrast >= 4.5 {
                    return UIColor(red: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: 1)
                }
            }
            return dark ? .white : .black
        })
    }
}
private struct AgencyBrandKey: EnvironmentKey { static let defaultValue = AgencyBrandPalette() }
extension EnvironmentValues {
    var agencyBrand: AgencyBrandPalette {
        get { self[AgencyBrandKey.self] }
        set { self[AgencyBrandKey.self] = newValue }
    }
}
extension View {
    func agencyBrand(_ palette: AgencyBrandPalette) -> some View {
        environment(\.agencyBrand, palette).tint(palette.hex == nil ? nil : palette.tint)
    }
}
