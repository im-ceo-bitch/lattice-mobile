import Foundation

/// Tunable, device-independent parameters. Distances are iOS points, times seconds.
public struct OverlayConfiguration: Equatable, Sendable {
    public var openingDuration: Double
    public var closingDuration: Double
    public var backgroundBlur: Double
    public var menuBlur: Double
    public var menuTravel: Double
    public var backgroundTravel: Double
    public var dragDistance: Double
    public var edgeWidth: Double
    public var edgeSwipeEnabled: Bool
    public var openingAnywhere: Bool
    public var openingAxisRatio: Double
    public var hapticsEnabled: Bool
    public var tintStrength: Double

    public init(openingDuration: Double = 0.34, closingDuration: Double = 0.30,
                backgroundBlur: Double = 25, menuBlur: Double = 9,
                menuTravel: Double = 52, backgroundTravel: Double = 0,
                dragDistance: Double = 260, edgeWidth: Double = 22,
                edgeSwipeEnabled: Bool = true, hapticsEnabled: Bool = false,
                openingAnywhere: Bool = false, openingAxisRatio: Double = 1.25,
                tintStrength: Double = 1) {
        self.openingDuration = openingDuration
        self.closingDuration = closingDuration
        self.backgroundBlur = backgroundBlur
        self.menuBlur = menuBlur
        self.menuTravel = menuTravel
        self.backgroundTravel = backgroundTravel
        self.dragDistance = dragDistance
        self.edgeWidth = edgeWidth
        self.edgeSwipeEnabled = edgeSwipeEnabled
        self.openingAnywhere = openingAnywhere
        self.openingAxisRatio = openingAxisRatio
        self.hapticsEnabled = hapticsEnabled
        self.tintStrength = tintStrength
    }
    public static let reference = Self()
}

/// Pure motion math, shared by the renderer and portable tests.
public enum OverlayMotion {
    public static func clamp(_ x: Double) -> Double { min(1, max(0, x.isFinite ? x : 0)) }
    public static func phase(_ p: Double, _ start: Double, _ end: Double) -> Double {
        guard end > start else { return p >= end ? 1 : 0 }
        return clamp((p - start) / (end - start))
    }
    public static func smooth(_ x: Double) -> Double {
        let t = clamp(x); return t * t * (3 - 2 * t)
    }
    /// Monotonic critically damped response, normalized to reach the endpoint exactly.
    public static func settle(_ time: Double) -> Double {
        let t = clamp(time), k = 6.0
        return clamp((1 - (1 + k * t) * exp(-k * t)) / (1 - (1 + k) * exp(-k)))
    }
    /// Directional intent; only the configured leading edge or full surface can open.
    public static func acceptsOpeningDrag(x: Double, y: Double, start: Double, configuration: OverlayConfiguration) -> Bool {
        configuration.edgeSwipeEnabled && x > 0 && x > abs(y) * max(1, configuration.openingAxisRatio) &&
            (configuration.openingAnywhere || start <= max(0, configuration.edgeWidth))
    }
    public static func dragProgress(origin: Double, translation: Double, distance: Double) -> Double {
        clamp(origin + translation / max(1, distance))
    }
    /// Projected end translation from DragGesture. Small drags revert to the original state.
    public static func destination(progress: Double, predictedProgress: Double, wasOpen: Bool) -> Bool {
        let p = clamp(progress), q = clamp(predictedProgress)
        if abs(q - p) > 0.18 && abs(p - (wasOpen ? 1 : 0)) > 0.045 { return q > p }
        return p >= (wasOpen ? 0.58 : 0.42)
    }
    public struct Frame: Equatable, Sendable {
        public let background: Double
        public let menuOpacity: Double
        public let menuPosition: Double
        public let menuFocus: Double
        public let controls: Double
        public let originalControls: Double
        public init(progress: Double) {
            let p = OverlayMotion.clamp(progress)
            background = OverlayMotion.smooth(OverlayMotion.phase(p, 0, 0.84))
            menuOpacity = OverlayMotion.smooth(OverlayMotion.phase(p, 0.18, 0.73))
            menuPosition = OverlayMotion.settle(OverlayMotion.phase(p, 0.12, 1))
            menuFocus = OverlayMotion.smooth(OverlayMotion.phase(p, 0.30, 0.92))
            controls = OverlayMotion.smooth(OverlayMotion.phase(p, 0.19, 0.70))
            originalControls = 1 - OverlayMotion.smooth(OverlayMotion.phase(p, 0, 0.36))
        }
    }
}
