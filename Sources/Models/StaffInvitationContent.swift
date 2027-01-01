import Foundation

/// An invitation exists only for the current presentation. The secret is never
/// added to link previews or to the image that messaging apps may save.
struct StaffInvitationContent {
    let organization: String
    let inviter: String
    let duties: [String]
    let code: String
    let expiresAt: Date
    let boundToEmail: Bool

    init(organization: String, inviter: String, duties: [String], code: String,
         expiresAt: Date, boundToEmail: Bool = false) {
        let name = Self.line(organization)
        self.organization = name.isEmpty ? "Ваша компания" : name
        let sender = Self.line(inviter)
        self.inviter = sender.isEmpty ? "Представитель компании" : sender
        var labels = [String]()
        for label in duties.map(Self.line) where !label.isEmpty && !labels.contains(label) {
            labels.append(label)
        }
        self.duties = labels
        self.code = code
        self.expiresAt = expiresAt
        self.boundToEmail = boundToEmail
    }

    private static func line(_ value: String) -> String {
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        return value.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var dutyText: String { duties.joined(separator: " · ") }

    var expiration: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = .current
        formatter.dateFormat = "d MMMM yyyy 'в' HH:mm (ZZZZ)"
        return "Код действует до \(formatter.string(from: expiresAt))."
    }

    func available(at date: Date) -> Bool {
        AgencyIdentityPolicy.validSecret(code) && date < expiresAt
    }

    /// Only a fixed, public installation or help page from the signed bundle.
    /// No fallback URL until an iOS distribution link is actually provisioned.
    static let installLink = validatedInstallLink(
        Bundle.main.object(forInfoDictionaryKey: "BusinessInvitationInstallURL") as? String
    )

    static func validatedInstallLink(_ value: String?) -> URL? {
        guard let value, value.utf8.count <= 150,
              let match = value.range(of: #"^https://(?:(?:business\.)?iumrah\.app/invite/?|apps\.apple\.com/app/id[0-9]{6,12}|testflight\.apple\.com/join/[a-zA-Z0-9]{8})$"#, options: .regularExpression),
              match == value.startIndex..<value.endIndex else { return nil }
        return URL(string: value)
    }

    private static let marker = "Одноразовый код"
    var instructions: String {
        var lines = [String]()
        if let link = Self.installLink {
            lines.append("Установка на iPhone — \(link.absoluteString)")
        } else {
            lines.append("Если на iPhone ещё нет iumrah Business, попросите ссылку на установку у отправителя.")
        }
        lines.append(boundToEmail
            ? "Войдите в iumrah Business с подтверждённой почтой, на которую вас пригласили."
            : "Войдите в iumrah Business или создайте аккаунт.")
        lines.append("Выберите «Принять приглашение», вставьте это сообщение или код и нажмите «Проверить код». Сверьте компанию и права перед подтверждением.")
        return lines.joined(separator: "\n")
    }

    var message: String {
        var lines = ["\(inviter) приглашает вас в команду «\(organization)» в iumrah Business."]
        if !duties.isEmpty { lines.append("Ваши обязанности — \(dutyText).") }
        lines += ["", instructions, "", Self.marker, code, "", expiration, "Не пересылайте приглашение другим людям."]
        return lines.joined(separator: "\n")
    }

    /// Allows a paste from a messenger that copies the whole caption. Only
    /// the opaque token is used. Organization and roles come from API preview.
    static func extractedCode(from text: String) -> String? {
        guard text.utf8.count <= 8_192 else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if AgencyIdentityPolicy.validSecret(value) { return value }
        // Single-line fields and messengers can flatten or drop line breaks.
        // The fixed Russian labels delimit the secret even in that case.
        let chunks = value.components(separatedBy: marker)
        guard chunks.count == 2, chunks[0].contains("iumrah Business"),
              let end = chunks[1].range(of: "Код действует") else { return nil }
        let code = String(chunks[1][..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard AgencyIdentityPolicy.validSecret(code) else { return nil }
        let candidates = value.split(whereSeparator: { $0.isWhitespace })
            .map(String.init).filter(AgencyIdentityPolicy.validSecret)
        guard candidates.isEmpty || candidates == [code] else { return nil }
        return code
    }
}
