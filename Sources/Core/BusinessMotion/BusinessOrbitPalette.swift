import Foundation

/// Per-view palette. No mutable global tint or cross-organization state.
struct BusinessOrbitPalette: Equatable {
    let stops: [UInt32]
    let isAgency: Bool

    /// Preserve the original security-blue ring when there is no company context.
    static func platform(dark: Bool = false) -> Self {
        let base = BusinessAnimationPalette.orbit
        return Self(stops: dark ? base.map { visible($0, dark: true) } : base,
                    isAgency: false)
    }

    /// Generate a coherent, cyclical tonal ring from a validated company accent.
    /// Invalid/incomplete custom hex input intentionally falls back to platform blue.
    static func agency(hex: String?, dark: Bool) -> Self {
        guard let hex, hex.count == 7, hex.first == "#",
              hex.dropFirst().utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) }),
              let rgb = UInt32(hex.dropFirst(), radix: 16), rgb <= 0xFFFFFF else {
            return platform(dark: dark)
        }
        let accents = (-3...3).map { Double($0) / 3 * 0.25 }
        let cycle = accents + Array(accents.dropFirst().dropLast().reversed())
        let stops = cycle.map { amount in
            let tone = blend(rgb, with: amount < 0 ? 0x000000 : 0xFFFFFF, amount: abs(amount))
            return visible(tone, dark: dark)
        }
        return Self(stops: stops, isAgency: true)
    }

    func sample(at angle: Double) -> UInt32 {
        let fraction = IumrahOrbitV5Geometry.huePosition(angle)
        let scaled = fraction * Double(stops.count)
        let index = Int(scaled.rounded(.down)) % stops.count
        return Self.blend(stops[index], with: stops[(index + 1) % stops.count],
                          amount: scaled - floor(scaled))
    }

    /// Black or white whichever has greater contrast. Used on custom agency bubbles.
    static func usesDarkGlyph(on rgb: UInt32) -> Bool {
        luminance(rgb) >= 0.179
    }

    static func channels(_ rgb: UInt32) -> (Double, Double, Double) {
        (Double((rgb >> 16) & 255) / 255,
         Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255)
    }

    static func luminance(_ rgb: UInt32) -> Double {
        let (r, g, b) = channels(rgb)
        func linear(_ x: Double) -> Double {
            x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func blend(_ a: UInt32, with b: UInt32, amount: Double) -> UInt32 {
        let t = min(1, max(0, amount))
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            return UInt32((x + (y - x) * t).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    /// Keep tenant colors recognizable, including very pale/dark/grayscale accents.
    /// Neutralize only as much as necessary to retain 3:1 ring contrast.
    private static func visible(_ rgb: UInt32, dark: Bool) -> UInt32 {
        let surface: UInt32 = dark ? 0x1C1C1E : 0xFFFFFF
        let target: UInt32 = dark ? 0xFFFFFF : 0x000000
        for step in 0...40 {
            let color = blend(rgb, with: target, amount: Double(step) / 40)
            if contrast(color, surface) >= 3 { return color }
        }
        return target
    }
}
