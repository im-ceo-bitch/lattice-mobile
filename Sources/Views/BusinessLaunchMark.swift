import SwiftUI

/// Layered original iUmrah artwork. All layers have the original aspect ratio.
struct BusinessLaunchMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    private let delays: [Double] = [0, 0.06, 0.12, 0.24, 0.38, 0.72]
    var body: some View {
        GeometryReader { proxy in
            let width = min(360, proxy.size.width * 0.78)
            ZStack {
                ForEach(delays.indices, id: \.self) { i in
                    Image("BusinessLaunchLayer\(i)").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: width)
                        .foregroundStyle(Color.primary)
                        .scaleEffect(i < 4 && !revealed && !reduceMotion ? 0.86 : 1, anchor: UnitPoint(x: 0.13, y: 0.52))
                        .offset(y: i >= 4 && !revealed && !reduceMotion ? 12 : 0)
                        .blur(radius: revealed || reduceMotion ? 0 : 5)
                        .opacity(revealed || reduceMotion ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: i < 4 ? 0.42 : 0.5).delay(delays[i]), value: revealed)
                }
            }.position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .ignore).accessibilityLabel("iUmrah Business")
        .task { revealed = true }
    }
}
