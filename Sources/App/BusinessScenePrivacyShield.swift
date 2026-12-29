import SwiftUI
import UIKit

/// Per-window app-switcher shield, independent of the app's local PIN lock.
/// It covers the owning UIKit window (including sheets / full-screen covers),
/// even if the underlying SwiftUI root is off screen. The optional company
/// anchor holds the cover until this scene has reconfirmed its membership.
struct BusinessScenePrivacyShield: UIViewRepresentable {
    var identity: AgencyIdentityStore? = nil

    func makeUIView(context: Context) -> AnchorView {
        let anchor = AnchorView(frame: .zero)
        anchor.identity = identity
        return anchor
    }
    func updateUIView(_ uiView: AnchorView, context: Context) {
        uiView.identity = identity
        uiView.updateVerification(required: identity?.accessProof.mustConfirm == true)
    }
    static func dismantleUIView(_ uiView: AnchorView, coordinator: Void) {
        uiView.detach()
    }

    final class AnchorView: UIView {
        private weak var owningWindow: UIWindow?
        weak var identity: AgencyIdentityStore?
        private var proof: AgencyWorkspaceProof? { identity?.accessProof }
        private let shield = UIView()
        private let progress = UIActivityIndicatorView(style: .medium)

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            shield.backgroundColor = .systemBackground
            shield.isOpaque = true
            shield.accessibilityElementsHidden = true
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            progress.isAccessibilityElement = true
            progress.accessibilityLabel = "Проверяем доступ к компании"
            progress.translatesAutoresizingMaskIntoConstraints = false
            shield.addSubview(progress)
            NSLayoutConstraint.activate([
                progress.centerXAnchor.constraint(equalTo: shield.centerXAnchor),
                progress.centerYAnchor.constraint(equalTo: shield.centerYAnchor)
            ])

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(verificationChanged(_:)),
                               name: AgencyWorkspaceProof.visibilityChanged, object: nil)
            center.addObserver(self, selector: #selector(denialReceived(_:)),
                               name: AgencyMembershipAlert.name, object: nil)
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
            if proof != nil {
                updateVerification(required: proof?.mustConfirm == true)
            } else if let scene = window?.windowScene, scene.activationState != .foregroundActive {
                coverWindow()
            }
        }

        func detach() {
            shield.removeFromSuperview()
            owningWindow = nil
        }

        @objc private func verificationChanged(_ notification: Notification) {
            guard let current = notification.object as? AgencyWorkspaceProof, proof === current else { return }
            updateVerification(required: current.mustConfirm)
        }

        @objc private func denialReceived(_ notification: Notification) {
            guard let signal = notification.object as? AgencyMembershipAlert else { return }
            identity?.challengeWorkspace(signal)
        }

        @objc private func sceneWillHide(_ notification: Notification) {
            guard let scene = notification.object as? UIScene,
                  scene === owningWindow?.windowScene else { return }
            if let proof {
                if notification.name == UIScene.didEnterBackgroundNotification {
                    identity?.suspendWorkspaceChecks()
                    updateVerification(required: proof.mustConfirm)
                }
                return
            }
            coverWindow()
        }

        @objc private func sceneDidActivate(_ notification: Notification) {
            guard let scene = notification.object as? UIScene,
                  scene === owningWindow?.windowScene else { return }
            if let proof {
                identity?.resumeWorkspaceChecks()
                updateVerification(required: proof.mustConfirm)
            } else {
                shield.removeFromSuperview()
            }
        }

        func updateVerification(required: Bool) {
            // After revocation, keep the overlay until this workspace is
            // dismantled. There must be no frame revealing the previous sheet.
            guard identity?.session != nil else { return }
            if required {
                shield.accessibilityViewIsModal = true
                shield.accessibilityElementsHidden = false
                progress.startAnimating()
                coverWindow()
            } else {
                progress.stopAnimating()
                shield.removeFromSuperview()
            }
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
