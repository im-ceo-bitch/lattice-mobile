import Foundation

/// Run with swiftc Shared/KeplerEndpointPolicy.swift Sources/Core/AgencyIdentityPolicy.swift
/// Sources/Models/StaffInvitationContent.swift Tests/TechnicalFoundation/StaffInvitationChecks.swift
@main
struct StaffInvitationChecks {
    static func main() {
        typealias Invite = StaffInvitationContent
        let token = String(repeating: "abcde99_", count: 5) + "x-0"
        let expiry = Date(timeIntervalSince1970: 1_798_769_421)
        let invitation = Invite(organization: "  Safa \n Travel ", inviter: "Али\t Ахмед",
                                duties: ["Менеджер", "Кассир", "", " Кассир "],
                                code: token, expiresAt: expiry, boundToEmail: true)
        let message = invitation.message
        precondition(invitation.available(at: expiry.addingTimeInterval(-1)))
        precondition(!invitation.available(at: expiry))
        precondition(invitation.organization == "Safa Travel")
        precondition(invitation.inviter == "Али Ахмед")
        precondition(invitation.dutyText == "Менеджер · Кассир")
        precondition(message.contains("Али Ахмед приглашает вас в команду «Safa Travel» в iumrah Business."))
        precondition(message.contains(invitation.dutyText))
        precondition(message.contains("подтверждённой почтой"))
        precondition(message.contains("Проверить код"))
        precondition(message.contains("Код действует до"))
        precondition(!message.contains("https://") || Invite.installLink != nil)
        precondition(!invitation.instructions.contains(token))
        precondition(message.components(separatedBy: token).count == 2)
        precondition(Invite.extractedCode(from: " \(token)\r\n") == token)
        precondition(Invite.extractedCode(from: message) == token)
        precondition(Invite.extractedCode(from: message.replacingOccurrences(of: "\n", with: "\r\n")) == token)
        precondition(Invite.extractedCode(from: message.replacingOccurrences(of: "\n", with: " ")) == token)
        precondition(Invite.extractedCode(from: message.replacingOccurrences(of: "\n", with: "")) == token)
        for invalid in ["", message + "\n" + token, "https://iumrah.app/invite/" + token,
                        message + "\n" + message, message.replacingOccurrences(of: token, with: "abc"),
                        String(repeating: "x", count: 8193), "Код\n" + token] {
            precondition(Invite.extractedCode(from: invalid) == nil)
        }
        let anonymous = Invite(organization: "Safa", inviter: "", duties: [], code: "too-short", expiresAt: expiry)
        precondition(!anonymous.available(at: Date()))
        precondition(anonymous.message.contains("Представитель компании"))
        precondition(anonymous.message.contains("создайте аккаунт"))
        precondition(anonymous.message.contains("Код действует до"))
        precondition(Invite.installLink != nil || message.contains("ссылку на установку"))
        let path = "https://iumrah.app/invite"
        precondition(Invite.validatedInstallLink(path)?.absoluteString == path)
        precondition(Invite.validatedInstallLink(nil) == nil)
        for invalid in ["http://iumrah.app/invite", path + "?token=" + token, path + "#" + token,
                        path + "\n", path + "/" + token, "https://iumrah.app.invalid/invite",
                        "https://user@iumrah.app/invite", "https://iumrah.app:443/invite",
                        "https://apps.apple.com/app/" + token, "https://testflight.apple.com/join/" + token] {
            precondition(Invite.validatedInstallLink(invalid) == nil)
        }
        print("Staff invitations passed")
    }
}
