#if os(iOS)
import SwiftUI
import UIKit
import QuartzCore

@MainActor private final class DisplayLinkProxy: NSObject {
    weak var owner: OverlayDriver?
    @objc func tick(_ link: CADisplayLink) {
        if let owner = owner { owner.tick(link) } else { link.invalidate() }
    }
}

@MainActor private final class OverlayDriver: ObservableObject {
    @Published private(set) var progress: Double = 0
    @Published private(set) var active = false
    private var link: CADisplayLink?
    private var proxy: DisplayLinkProxy?
    private var start = 0.0, target = 0.0, startTime = 0.0, duration = 0.0
    var dragging = false

    func snap(_ open: Bool) { cancel(); dragging = false; progress = open ? 1 : 0; active = open }
    func cancel() { link?.invalidate(); link = nil; proxy = nil }
    func beginDrag() { cancel(); dragging = true; active = true }
    func drag(_ value: Double) { progress = OverlayMotion.clamp(value) }
    func animate(to open: Bool, configuration: OverlayConfiguration, reduceMotion: Bool) {
        let nextTarget = open ? 1.0 : 0.0
        if link != nil, target == nextTarget, !dragging { return }
        cancel(); dragging = false
        target = nextTarget
        let distance = abs(target - progress)
        guard distance > 0.0001 else { snap(open); return }
        active = true
        start = progress; startTime = CACurrentMediaTime()
        let requested = open ? configuration.openingDuration : configuration.closingDuration
        let base = requested.isFinite ? max(0.08, requested) : 0.34
        duration = reduceMotion ? 0.15 : max(0.10, base * (0.45 + 0.55 * distance))
        let proxy = DisplayLinkProxy(); proxy.owner = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        // Native display cadence on 60 Hz and ProMotion devices; no polling when idle.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: Float(UIScreen.main.maximumFramesPerSecond), preferred: Float(UIScreen.main.maximumFramesPerSecond))
        self.proxy = proxy; self.link = link
        link.add(to: .main, forMode: .common)
    }
    func tick(_ link: CADisplayLink) {
        let t = OverlayMotion.clamp((link.targetTimestamp - startTime) / duration)
        progress = start + (target - start) * OverlayMotion.settle(t)
        if t >= 1 { snap(target == 1) }
    }
}

/// A full-screen, interruptible navigation overlay. Mount once at the app's root.
/// The content and menu remain mounted; visibility does not recreate their state.
/// Supply your own scrollable menu and both bottom control groups.
@MainActor public struct NavigationOverlay<Content: View, Menu: View, ClosedControls: View, OpenControls: View>: View {
    @Binding private var isPresented: Bool
    private let configuration: OverlayConfiguration
    private let content: Content
    private let menu: Menu
    private let closedControls: ClosedControls
    private let openControls: OpenControls
    private let onClosed: () -> Void
    @StateObject private var driver = OverlayDriver()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var direction
    @AccessibilityFocusState private var menuFocused: Bool
    @State private var dragOrigin: Double? = nil
    @State private var rejected = false
    @GestureState private var gestureActive = false

    public init(isPresented: Binding<Bool>, configuration: OverlayConfiguration = .reference,
                onClosed: @escaping () -> Void = {},
                @ViewBuilder content: () -> Content, @ViewBuilder menu: () -> Menu,
                @ViewBuilder closedControls: () -> ClosedControls,
                @ViewBuilder openControls: () -> OpenControls) {
        _isPresented = isPresented; self.configuration = configuration
        self.content = content(); self.menu = menu()
        self.closedControls = closedControls(); self.openControls = openControls(); self.onClosed = onClosed
    }

    public var body: some View {
        GeometryReader { geometry in
            let p = driver.progress
            let f = OverlayMotion.Frame(progress: p)
            let sign = direction == .leftToRight ? 1.0 : -1.0
            let motion = !reduceMotion
            ZStack(alignment: .bottom) {
                // Do not conditionally insert the underlying content.
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .blur(radius: motion && !reduceTransparency ? max(0, configuration.backgroundBlur) * f.background : 0)
                    .offset(x: motion ? sign * configuration.backgroundTravel * f.background : 0)
                    .allowsHitTesting(!driver.active)
                    .accessibilityHidden(driver.active)

                backdrop(progress: f.background)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                // Menu and its scroll state persist across transitions.
                menu
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .opacity(f.menuOpacity)
                    .blur(radius: motion && !reduceTransparency && p > 0 ? max(0, configuration.menuBlur) * (1 - f.menuFocus) : 0)
                    .offset(x: motion ? -sign * max(0, configuration.menuTravel) * (1 - f.menuPosition) : 0)
                    .allowsHitTesting(driver.active && p > 0.74)
                    .accessibilityHidden(!isPresented)
                    .accessibilityFocused($menuFocused)
                    .accessibilityAction(.escape) { isPresented = false }

                closedControls
                    .opacity(f.originalControls)
                    .blur(radius: motion && !reduceTransparency ? 7 * (1 - f.originalControls) : 0)
                    .offset(y: motion ? 6 * (1 - f.originalControls) : 0)
                    .allowsHitTesting(!driver.active)
                    .accessibilityHidden(driver.active)

                openControls
                    .opacity(f.controls)
                    .blur(radius: motion && !reduceTransparency && p > 0 ? 5 * (1 - f.controls) : 0)
                    .offset(y: motion ? 9 * (1 - f.controls) : 0)
                    .allowsHitTesting(driver.active && p > 0.74)
                    .accessibilityHidden(!isPresented)
                    .accessibilityAction(.escape) { isPresented = false }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(dragGesture(width: geometry.size.width, sign: sign), including: .all)
        }
        .transaction { transaction in
            // Progress is already animated by the display link. Avoid inherited implicit animations.
            if driver.active { transaction.animation = nil }
        }
        .onAppear { driver.snap(isPresented) }
        .onDisappear { driver.snap(isPresented) }
        .onChange(of: isPresented) { _, open in
            if open { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            if !driver.dragging { driver.animate(to: open, configuration: configuration, reduceMotion: reduceMotion) }
            menuFocused = open
        }
        .onChange(of: driver.active) { _, active in
            if !active && !isPresented { onClosed() }
        }
        .onChange(of: gestureActive) { _, active in
            if !active, driver.dragging {
                // The system may cancel gestures (e.g. an interruption or competing recognizer).
                dragOrigin = nil; rejected = false
                driver.animate(to: isPresented, configuration: configuration, reduceMotion: reduceMotion)
            }
            if !active { rejected = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { dragOrigin = nil; rejected = false; driver.snap(isPresented) }
        }
    }

    @ViewBuilder private func backdrop(progress: Double) -> some View {
        if reduceTransparency {
            Color(uiColor: .systemBackground).opacity(progress)
        } else {
            let tint = OverlayMotion.clamp(configuration.tintStrength)
            let base = scheme == .dark ? Color.black : Color.white
            let side = scheme == .dark ? Color(white: 0.13) : Color(white: 0.83)
            ZStack {
                base.opacity(0.62 * progress * tint)
                LinearGradient(colors: [side.opacity(0.70), base.opacity(0.47), base.opacity(0.14)],
                               startPoint: .leading, endPoint: .trailing)
                    .opacity(progress * tint)
            }
        }
    }

    private func dragGesture(width: CGFloat, sign: Double) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .updating($gestureActive) { _, state, _ in state = true }
            .onChanged { value in
                guard !rejected else { return }
                let x = Double(value.translation.width) * sign
                let y = abs(Double(value.translation.height))
                if dragOrigin == nil {
                    guard abs(x) > y * max(1, configuration.openingAxisRatio) else { rejected = true; return }
                    let start = direction == .leftToRight ? Double(value.startLocation.x) : Double(width - value.startLocation.x)
                    if !driver.active {
                        guard OverlayMotion.acceptsOpeningDrag(x: x, y: y, start: start, configuration: configuration) else { rejected = true; return }
                    } else if driver.progress >= 0.999 && x > 0 { rejected = true; return }
                    dragOrigin = driver.progress
                    driver.beginDrag()
                    if driver.progress == 0 { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
                if let origin = dragOrigin {
                    driver.drag(OverlayMotion.dragProgress(origin: origin, translation: x, distance: dragDistance(width)))
                }
            }
            .onEnded { value in
                defer { dragOrigin = nil; rejected = false }
                guard let origin = dragOrigin, driver.dragging else { return }
                let projected = OverlayMotion.dragProgress(origin: origin, translation: Double(value.predictedEndTranslation.width) * sign, distance: dragDistance(width))
                let open = OverlayMotion.destination(progress: driver.progress, predictedProgress: projected, wasOpen: isPresented)
                if configuration.hapticsEnabled, open != isPresented { UISelectionFeedbackGenerator().selectionChanged() }
                if open != isPresented { isPresented = open }
                driver.animate(to: open, configuration: configuration, reduceMotion: reduceMotion)
            }
    }
    private func dragDistance(_ width: CGFloat) -> Double {
        max(1, min(max(1, configuration.dragDistance), Double(width) * 0.75))
    }
}

/// Optional chrome for the overlay's lower controls. Actual Liquid Glass on iOS 26
/// when compiled with Xcode 26+, native material on earlier OS versions.
public struct OverlayGlassCapsule: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive())
        } else { fallback(content) }
        #else
        fallback(content)
        #endif
    }
    private func fallback(_ content: Content) -> some View {
        content.background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.5) }
    }
}
public extension View {
    func overlayGlassCapsule() -> some View { modifier(OverlayGlassCapsule()) }
}
#endif
