import SwiftUI

/// Preserve the existing layered blur/wordmark reveal and the host's original
/// launch duration. Only the emblem becomes a reusable, one-shot Organic view.
struct BusinessLaunchMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    private let delays: [Double] = [0, 0.06, 0.12, 0.24, 0.38, 0.72]

    var body: some View {
        GeometryReader { proxy in
            let width = min(360, proxy.size.width * 0.78)
            let artworkScale = width / 1568
            let height = 425 * artworkScale
            ZStack {
                // Draw in the existing emblem's original artwork coordinates.
                // A one-shot completes inside RootView's unchanged 1.28-second reveal.
                BusinessOrganic(diameter: CGFloat(BusinessOrganicGeometry.side) * artworkScale,
                                playback: .once, cycleDuration: 1.12,
                                symbols: ["briefcase"], isActive: revealed)
                    .scaleEffect(revealed || reduceMotion ? 1 : 0.86)
                    .blur(radius: revealed || reduceMotion ? 0 : 5)
                    .opacity(revealed || reduceMotion ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.42), value: revealed)
                    .position(x: 205.5 * artworkScale, y: 223 * artworkScale)

                // Keep the original wordmark and BUSINESS layers, delays and aspect.
                ForEach(4..<delays.count, id: \.self) { i in
                    Image("BusinessLaunchLayer\(i)").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: width)
                        .foregroundStyle(Color.primary)
                        .offset(y: !revealed && !reduceMotion ? 12 : 0)
                        .blur(radius: revealed || reduceMotion ? 0 : 5)
                        .opacity(revealed || reduceMotion ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.5).delay(delays[i]), value: revealed)
                }
            }
            .frame(width: width, height: height)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .ignore).accessibilityLabel("Business")
        .task { revealed = true }
    }
}
