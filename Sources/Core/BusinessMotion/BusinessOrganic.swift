import SwiftUI

/// Reusable monochrome business emblem. Native Canvas for the 21 circles;
/// one native SF Symbol overlay; no timers, media assets or Metal shaders required.
struct BusinessOrganic: View {
    enum Playback: Equatable { case loop, once }

    var diameter: CGFloat = 180
    var profile: BusinessOrganicGeometry.Profile = .organic
    var playback: Playback = .loop
    var cycleDuration: TimeInterval? = nil
    var symbols: [String] = [
        "creditcard", "chart.bar.xaxis", "briefcase",
        "person.2", "doc.text", "building.2", "airplane"
    ]
    var isActive = true
    var lightOnDark: Bool? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var accumulated: TimeInterval = 0
    @State private var startedAt: Date?
    @State private var finished = false

    private var shouldRun: Bool {
        visible && isActive && scenePhase == .active && !reduceMotion && !symbols.isEmpty && !finished
    }
    private var ink: Color { (lightOnDark ?? (colorScheme == .dark)) ? .white : .black }
    private var reverseInk: Color { (lightOnDark ?? (colorScheme == .dark)) ? .black : .white }
    private var period: Double { max(0.45, cycleDuration ?? profile.duration) }
    private var side: CGFloat { max(1, diameter) }

    var body: some View {
        TimelineView(.animation(paused: !shouldRun)) { timeline in
            let elapsed = accumulated + (startedAt.map { max(0, timeline.date.timeIntervalSince($0)) } ?? 0)
            let frame = BusinessOrganicGeometry.moment(elapsed: elapsed, profile: profile,
                duration: period, once: playback == .once, symbolsAvailable: !symbols.isEmpty,
                reduceMotion: reduceMotion)
            let scale = side / CGFloat(BusinessOrganicGeometry.side)

            ZStack {
                Canvas { context, _ in
                    for dot in frame.dots {
                        let radius = CGFloat(dot.radius) * scale
                        let x = CGFloat(dot.x + BusinessOrganicGeometry.center) * scale
                        let y = CGFloat(dot.y + BusinessOrganicGeometry.center) * scale
                        let rect = CGRect(x: x - radius, y: y - radius,
                                          width: 2 * radius, height: 2 * radius)
                        context.fill(Path(ellipseIn: rect), with: .color(ink))
                    }
                }
                if let active = frame.active, !symbols.isEmpty, frame.symbolOpacity > 0.001 {
                    Image(systemName: symbols[frame.slot % symbols.count])
                        .font(.system(size: CGFloat(active.radius) * scale * 1.12, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(reverseInk)
                        .opacity(frame.symbolOpacity)
                        .blur(radius: CGFloat(1 - frame.symbolOpacity) * 2 * scale)
                        .position(x: CGFloat(active.x + BusinessOrganicGeometry.center) * scale,
                                  y: CGFloat(active.y + BusinessOrganicGeometry.center) * scale)
                }
            }
            .frame(width: side, height: side)
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true; updateClock() }
        .onDisappear { visible = false; stopClock() }
        .onChange(of: shouldRun) { _, _ in updateClock() }
        .task(id: shouldRun) {
            // The only sleep stops a completed one-shot; never delays a host screen.
            guard playback == .once, shouldRun else { return }
            let remaining = max(0, period - accumulated)
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            guard !Task.isCancelled, shouldRun else { return }
            accumulated = period
            startedAt = nil
            finished = true
        }
    }

    private func updateClock() {
        if shouldRun {
            if startedAt == nil { startedAt = Date() }
        } else { stopClock() }
    }

    private func stopClock() {
        if let startedAt {
            accumulated += max(0, Date().timeIntervalSince(startedAt))
            self.startedAt = nil
        }
    }
}

#Preview("Organic — light") {
    BusinessOrganic(diameter: 220).padding(30)
        .background(Color.white).preferredColorScheme(.light)
}

#Preview("Organic — dark") {
    BusinessOrganic(diameter: 220, profile: .focus).padding(30)
        .background(Color.black).preferredColorScheme(.dark)
}
