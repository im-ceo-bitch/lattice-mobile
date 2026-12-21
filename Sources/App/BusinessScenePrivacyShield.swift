import SwiftUI
import UIKit

/// Per-window app-switcher shield, independent of the app's local PIN lock.
/// It covers the owning UIKit window (including sheets / full-screen covers),
/// not just the underlying SwiftUI root. It never changes active navigation,
/// layout, or the app's authentication state.
struct BusinessScenePrivacyShield: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView { AnchorView(frame: .zero) }
    func updateUIView(_ uiView: AnchorView, context: Context) {}
    static func dismantleUIView(_ uiView: AnchorView, coordinator: Void) {
        uiView.detach()
    }

    final class AnchorView: UIView {
        private weak var owningWindow: UIWindow?
        private let shield = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            shield.backgroundColor = .systemBackground
            shield.isOpaque = true
            shield.accessibilityElementsHidden = true
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(sceneWillHide(_:)),
                               name: UIScene.willDeactivateNotification, object: nil)
            center.addObserver(self, selector: #selector(sceneWillHide(_:)),
                               name: UIScene.didEnterBackgroundNotification, object: nil)
            center.addObserver(self, selector: #selector(sceneDidActivate(_:)),
                               name: UIScene.didActivateNotification, object: nil)
        }

        required init?(coder: NSCoder) { return nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard owningWindow !== window else { return }
            detach()
            owningWindow = window
            if let scene = window?.windowScene, scene.activationState != .foregroundActive {
                coverWindow()
            }
        }

        func detach() {
            shield.removeFromSuperview()
            owningWindow = nil
        }

        @objc private func sceneWillHide(_ notification: Notification) {
            guard let scene = notification.object as? UIScene,
                  scene === owningWindow?.windowScene else { return }
            coverWindow()
        }

        @objc private func sceneDidActivate(_ notification: Notification) {
            guard let scene = notification.object as? UIScene,
                  scene === owningWindow?.windowScene else { return }
            shield.removeFromSuperview()
        }

        private func coverWindow() {
            guard let window = owningWindow else { return }
            shield.frame = window.bounds
            if shield.superview !== window { window.addSubview(shield) }
            else { window.bringSubviewToFront(shield) }
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
