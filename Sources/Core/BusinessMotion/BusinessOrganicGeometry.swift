import Foundation

/// Brand emblem: 21 dots, symmetric 3/5/5/5/3 arrangement,
/// with radii and relative positions derived from the existing original logo asset.
/// Independent of SwiftUI: deterministic geometry, tested without rendering.
enum BusinessOrganicGeometry {
    static let side: Double = 440
    static let center = side / 2

    struct Dot: Identifiable, Equatable {
        let id: Int
        let x: Double
        let y: Double
        let radius: Double
    }

    enum Profile: String, CaseIterable {
        case organic, fluid, focus
        var scale: Double {
            switch self {
            case .organic: return 1.8
            case .fluid: return 2.1
            case .focus: return 2.4
            }
        }
        var duration: Double {
            switch self {
            case .organic: return 2.8
            case .fluid: return 3.1
            case .focus: return 3.4
            }
        }
    }

    struct Moment {
        let dots: [Dot]
        let active: Dot?
        let slot: Int
        let expansion: Double
        let symbolOpacity: Double
    }

    // All points preserve the geometry of the original mark at rest.
    static let dots: [Dot] = [
        Dot(id: 1, x: -79.5, y: -149.5, radius: 14.75),
        Dot(id: 2, x: 0.5, y: -152.5, radius: 23.75),
        Dot(id: 3, x: 80.5, y: -149.5, radius: 14.75),
        Dot(id: 5, x: -150.5, y: -74.5, radius: 14.75),
        Dot(id: 6, x: -79, y: -74, radius: 21.75),
        Dot(id: 7, x: 0, y: -74.5, radius: 32.5),
        Dot(id: 8, x: 80, y: -74, radius: 21.75),
        Dot(id: 9, x: 151.5, y: -74.5, radius: 14.25),
        Dot(id: 10, x: -152.5, y: 0.5, radius: 21.75),
        Dot(id: 11, x: -79, y: 0, radius: 32.25),
        Dot(id: 12, x: 0, y: 0, radius: 32.25),
        Dot(id: 13, x: 80, y: 0, radius: 32.25),
        Dot(id: 14, x: 153, y: 0.5, radius: 21.5),
        Dot(id: 15, x: -150.5, y: 73.5, radius: 14.75),
        Dot(id: 16, x: -79, y: 73.5, radius: 21.5),
        Dot(id: 17, x: 0, y: 74, radius: 32.25),
        Dot(id: 18, x: 80, y: 73.5, radius: 21.5),
        Dot(id: 19, x: 151.5, y: 73.5, radius: 14.25),
        Dot(id: 21, x: -79.5, y: 143.5, radius: 14.75),
        Dot(id: 22, x: 0, y: 147.5, radius: 23),
        Dot(id: 23, x: 80.5, y: 143.5, radius: 14.75)
    ]

    private static let anchors = [12, 13, 7, 11, 17]

    static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        // Quintic easing is C²-continuous at both endpoints (no entry/exit jerk).
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    static func moment(elapsed: Double, profile: Profile, duration: Double? = nil,
                       once: Bool = false, symbolsAvailable: Bool = true,
                       reduceMotion: Bool = false) -> Moment {
        let period = max(0.45, duration ?? profile.duration)
        guard symbolsAvailable, !reduceMotion, elapsed.isFinite,
              !once || elapsed < period else {
            return Moment(dots: dots, active: nil, slot: 0, expansion: 0, symbolOpacity: 0)
        }
        let time = max(0, elapsed)
        let slot = Int(time / period)
        let p = (time / period).truncatingRemainder(dividingBy: 1)
        var expansion = ease(p / 0.33) * ease((1 - p) / 0.36)
        // A small, smoothly windowed spring overshoot for Fluid only.
        if profile == .fluid, p > 0.33, p < 0.51 {
            let u = (p - 0.33) / 0.18
            expansion += 0.045 * pow(sin(Double.pi * u), 4)
        }
        return deformed(slot: slot, profile: profile, expansion: expansion)
    }

    static func deformed(slot: Int, profile: Profile, expansion: Double) -> Moment {
        let e = min(1.045, max(0, expansion))
        let index = ((slot % anchors.count) + anchors.count) % anchors.count
        guard e > 0.000001, let anchor = dots.first(where: { $0.id == anchors[index] }) else {
            return Moment(dots: dots, active: nil, slot: slot, expansion: 0, symbolOpacity: 0)
        }
        let growth = anchor.radius * (profile.scale - 1) * e
        let active = Dot(id: anchor.id, x: anchor.x, y: anchor.y, radius: anchor.radius + growth)
        let displaced = dots.map { dot -> Dot in
            guard dot.id != anchor.id else { return active }
            let dx = dot.x - anchor.x, dy = dot.y - anchor.y
            let distance = hypot(dx, dy)
            // A spatial falloff propagates the expansion without crushing the next ring.
            let falloff = exp(-0.40 * max(0, distance / 74 - 1))
            let move = growth * 0.88 * falloff
            let shrink = 1 - 0.20 * e * falloff
            return Dot(id: dot.id, x: dot.x + dx / distance * move,
                       y: dot.y + dy / distance * move, radius: dot.radius * shrink)
        }
        return Moment(dots: displaced, active: active, slot: slot, expansion: e,
                      symbolOpacity: ease((e - 0.28) / 0.55))
    }
}
