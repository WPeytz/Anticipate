import Foundation

struct AXApplicationTarget: Equatable, Identifiable {
    let pid: Int32
    let bundleID: String
    let name: String
    let launchDate: Date
    let bundlePath: String
    var id: String { "\(pid)|\(bundleID)|\(launchDate.timeIntervalSinceReferenceDate)" }
}

enum AXControlOperation: String, Codable, Hashable, CaseIterable {
    case press, replaceText
    var label: String { self == .press ? "Press control" : "Set text field" }
}

struct AXControlDescription: Equatable, Identifiable {
    let id: UUID
    let path: [Int]
    let role: String
    let subrole: String
    let label: String
    let enabled: Bool
    let operations: [AXControlOperation]
}

struct AXInspectionSnapshot: Equatable {
    let id: UUID
    let application: AXApplicationTarget
    let windowTitle: String
    let controls: [AXControlDescription]
    let inspectedAt: Date
    let truncated: Bool
    var toolbarOnly: Bool = false
}

struct AXReviewedPlan: Identifiable {
    let id: UUID
    let snapshotID: UUID
    let toolbarOnly: Bool
    let application: AXApplicationTarget
    let windowTitle: String
    let control: AXControlDescription
    let operation: AXControlOperation
    let replacement: String?
    // Only the length is shown by default. Previous contents stay inside the
    // worker's transient prepared action and never reach persistent storage.
    let previousCharacterCount: Int?
    let linkedSuggestionID: UUID?
    let createdAt: Date
    let expiresAt: Date

    init(snapshot: AXInspectionSnapshot, control: AXControlDescription,
         operation: AXControlOperation, replacement: String?, previousCharacterCount: Int?,
         linkedSuggestionID: UUID?, now: Date = Date()) {
        id = UUID()
        snapshotID = snapshot.id
        toolbarOnly = snapshot.toolbarOnly
        application = snapshot.application
        windowTitle = snapshot.windowTitle
        self.control = control
        self.operation = operation
        self.replacement = replacement
        self.previousCharacterCount = previousCharacterCount
        self.linkedSuggestionID = linkedSuggestionID
        createdAt = now
        expiresAt = now.addingTimeInterval(90)
    }
}

enum AXApprovalGuard {
    static func validate(_ plan: AXReviewedPlan, approvedID: UUID, snapshotID: UUID?,
                         currentTarget: AXApplicationTarget?, liveSuggestionID: UUID?,
                         consumed: Set<UUID>, now: Date) -> String? {
        guard plan.id == approvedID, !consumed.contains(plan.id) else { return "Approval is stale or already used." }
        guard plan.createdAt <= now, now < plan.expiresAt else { return "Review expired. Inspect and review again." }
        guard plan.snapshotID == snapshotID, plan.application == currentTarget else { return "The selected snapshot or process changed." }
        if let linked = plan.linkedSuggestionID, linked != liveSuggestionID { return "The linked suggestion is no longer active." }
        guard plan.control.enabled, plan.control.operations.contains(plan.operation),
              AXControlSafety.permits(operation: plan.operation, role: plan.control.role,
                                       subrole: plan.control.subrole, label: plan.control.label) else {
            return "This control or operation is not supported."
        }
        if plan.toolbarOnly, (!AXControlSafety.toolbarScopeAllowed(bundleID: plan.application.bundleID) || plan.operation != .press) {
            return "Toolbar scope allows only reviewed presses in supported apps."
        }
        if plan.operation == .replaceText {
            guard let text = plan.replacement, AXControlSafety.validText(text),
                  let length = plan.previousCharacterCount, length >= 0, length <= AXControlSafety.maximumExistingLength else {
                return "The proposed text or previous field state is invalid."
            }
        } else if plan.replacement != nil || plan.previousCharacterCount != nil {
            return "A press plan cannot carry text."
        }
        return nil
    }
}

enum AXControlSafety {
    static let maximumTextLength = 500
    static let maximumExistingLength = 2_000

    static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    /// A conservative prototype filter, not an assurance of semantic safety.
    /// No access to secure fields, login/payment actions, or OS permission UI.
    static func isSensitive(_ value: String) -> Bool {
        let v = normalized(value)
        let phrases = ["password", "passcode", "securetext", "credential", "secret", "api key",
                       "access token", "verification code", "one-time code", "credit card", "card number",
                       "bank account", "payment", "wallet", "adgangskode", "kodeord", "betalingskort", "mitid",
                       "sign in", "log in", "login", "unlock", "authentication", "authenticate"]
        let words = Set(v.components(separatedBy: CharacterSet.alphanumerics.inverted))
        return phrases.contains { v.contains($0) } ||
            !words.isDisjoint(with: ["pin", "otp", "cvv", "cvc", "token"])
    }

    static func appAllowed(bundleID: String) -> Bool {
        let id = normalized(bundleID)
        let blocked = ["com.apple.systempreferences", "com.apple.securityagent", "com.apple.loginwindow",
                       "com.apple.systemuiserver", "com.apple.keychainaccess", "com.apple.passwords",
                       "com.apple.terminal", "com.apple.scripteditor2", "com.apple.automator",
                       "com.apple.shortcuts", "com.apple.installer", "com.apple.finder",
                       "iterm", "1password", "bitwarden", "lastpass", "dashlane",
                       "com.williampeytz.anticipate"]
        return !id.isEmpty && !blocked.contains { id.contains($0) }
    }

    // Explicit, narrow research scope. This does not bypass label policy.
    static func toolbarScopeAllowed(bundleID: String) -> Bool {
        ["com.apple.Notes", "com.apple.iWork.Numbers", "com.apple.iCal"].contains(bundleID)
    }

    /// TextEdit exposes its document text area through a stable AXIdentifier
    /// but may omit its user-facing AXTitle/AXDescription/placeholder.
    /// This deliberately does not generalize to other apps or control roles.
    static func textEditIdentifierLabel(bundleID: String, role: String, subrole: String, identifier: String) -> String? {
        guard normalized(bundleID) == "com.apple.textedit", role == "AXTextArea",
              !isSensitive(role), !isSensitive(subrole), !isSensitive(identifier),
              !identifier.isEmpty, identifier.count <= 100,
              identifier.trimmingCharacters(in: .whitespacesAndNewlines) == identifier else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._:- "))
        guard identifier.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "TextEdit text area (identifier: \(identifier))"
    }

    /// TextEdit's native document body can advertise writable AXValue without
    /// publishing AXEnabled. Only an unsupported/no-value AXEnabled response
    /// qualifies, never an explicit false, transport error, or arbitrary app.
    static func eligibleEnabledState(explicit: Bool?, enabledAttributeUnavailable: Bool,
                                     bundleID: String, role: String, subrole: String,
                                     identifier: String, label: String, valueSettable: Bool) -> Bool {
        if let explicit { return explicit }
        guard enabledAttributeUnavailable, valueSettable,
              let fallback = textEditIdentifierLabel(bundleID: bundleID, role: role, subrole: subrole, identifier: identifier),
              fallback == label else { return false }
        return true
    }

    static func permits(operation: AXControlOperation, role: String, subrole: String, label: String) -> Bool {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160,
              !isSensitive(role), !isSensitive(subrole), !isSensitive(clean) else { return false }
        switch operation {
        case .press:
            guard ["AXButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle"].contains(role) else { return false }
            let v = normalized(clean)
            let risky = ["delete", "remove", "erase", "trash", "empty", "reset", "format", "terminate", "quit",
                         "send", "submit", "publish", "post", "share", "invite", "transfer", "buy", "purchase", "pay",
                         "checkout", "order", "trade", "sell", "install", "uninstall", "authorize", "approve", "confirm",
                         "allow", "grant", "accept", "save", "export", "upload", "download", "connect", "disconnect",
                         "run", "execute", "deploy", "start", "finish", "complete", "close", "cancel subscription",
                         "slet", "fjern", "send", "del", "betal", "kob", "installer", "godkend", "tillad", "gem", "bekræft"]
            let words = Set(v.components(separatedBy: CharacterSet.alphanumerics.inverted))
            let ambiguous = ["ok", "yes", "continue", "next", "done", "cancel", "ja", "fortsæt"]
            return !risky.contains { phrase in
                phrase.contains(" ") ? v.contains(phrase) : words.contains(phrase)
            } && !ambiguous.contains(v)
        case .replaceText:
            return role == "AXTextField" || role == "AXTextArea"
        }
    }

    static func validText(_ text: String) -> Bool {
        !text.isEmpty && text.count <= maximumTextLength &&
            text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

enum AXExecutionStatus: String, Codable, Equatable {
    case started, verified, acceptedUnverified, uncertain, failed
    var label: String {
        switch self {
        case .started: return "Requested"
        case .verified: return "Readback verified"
        case .acceptedUnverified: return "Accepted · not verified"
        case .uncertain: return "Outcome uncertain"
        case .failed: return "Stopped / failed"
        }
    }
}

struct AXExecutionReceipt {
    let status: AXExecutionStatus
    let detail: String
}

struct AXAuditEvent: Codable, Identifiable, Equatable {
    let id: UUID
    let planID: UUID
    let operation: AXControlOperation
    let status: AXExecutionStatus
    let timestamp: Date

    init(planID: UUID, operation: AXControlOperation, status: AXExecutionStatus, timestamp: Date = Date()) {
        id = UUID()
        self.planID = planID
        self.operation = operation
        self.status = status
        self.timestamp = timestamp
    }
}

struct AXAuditStore {
    static let capacity = 1_000
    let fileURL: URL

    static var standard: AXAuditStore {
        return AXAuditStore(fileURL: AnticipateStorage.directory
            .appendingPathComponent("accessibility-audit.json"))
    }

    func load() throws -> [AXAuditEvent] {
        do {
            return Array(try JSONDecoder().decode([AXAuditEvent].self, from: Data(contentsOf: fileURL)).suffix(Self.capacity))
        } catch let error as NSError
                    where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return [] }
    }

    func save(_ items: [AXAuditEvent]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Array(items.suffix(Self.capacity))).write(to: fileURL, options: .atomic)
    }
}
