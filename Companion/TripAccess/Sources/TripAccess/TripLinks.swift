import SwiftUI

/// Attach once to the client scene's stable root, outside the sign-in branch.
/// A second delivery of the same Universal Link must not reset an active OTP.
private struct TripLinks: ViewModifier {
    @State private var queue = TripInvitationQueue()
    @State private var dismissing = false

    func body(content: Content) -> some View {
        content
            .onOpenURL { queue.receive($0) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL { queue.receive(url) }
            }
            .sheet(item: Binding(get: { dismissing ? nil : queue.current }, set: { item in
                if item == nil { dismissing = true }
            }), onDismiss: {
                queue.dismissed()
                dismissing = false
            }) { invite in
                TripAccessView(invite: invite).id(invite.id)
            }
    }
}

extension View {
    func tripInvitationLinks() -> some View { modifier(TripLinks()) }
}
