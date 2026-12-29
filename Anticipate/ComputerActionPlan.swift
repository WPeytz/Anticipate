import Foundation

/// A filesystem identity captured during review and checked again before use.
struct LocalIdentity: Equatable {
    let device: UInt64
    let inode: UInt64
}

struct ApprovedApplication: Equatable {
    let name: String
    let bundleID: String
    let url: URL
    let identity: LocalIdentity
}

enum ComputerActionKind: String, Codable, Equatable {
    case activateApplication, openDocument, openFolder
    var label: String {
        switch self {
        case .activateApplication: return "Open / activate app"
        case .openDocument: return "Open document"
        case .openFolder: return "Open folder"
        }
    }
}

struct SelectedLocalItem: Equatable {
    let url: URL
    let identity: LocalIdentity
    let isFolder: Bool
    let handler: ApprovedApplication
}

/// Closed, typed action set. No script, URL, keystroke, generic tool call,
/// arbitrary model instructions, or write/delete capability exists here.
enum ComputerAction: Equatable, Identifiable {
    case activate(ApprovedApplication)
    case open(SelectedLocalItem)

    var kind: ComputerActionKind {
        switch self {
        case .activate: return .activateApplication
        case .open(let item): return item.isFolder ? .openFolder : .openDocument
        }
    }

    var id: String {
        switch self {
        case .activate(let app): return "app|\(app.url.path)"
        case .open(let item): return "file|\(item.url.path)"
        }
    }

    var itemName: String {
        switch self {
        case .activate(let app): return app.name
        case .open(let item): return item.url.lastPathComponent
        }
    }

    var targetURL: URL {
        switch self {
        case .activate(let app): return app.url
        case .open(let item): return item.url
        }
    }

    var handler: ApprovedApplication {
        switch self {
        case .activate(let app): return app
        case .open(let item): return item.handler
        }
    }
}

struct ComputerActionPlan: Identifiable {
    static let lifetime: TimeInterval = 120
    static let maximumSteps = 6
    static let maximumFiles = 5

    let id: UUID
    let suggestionID: UUID
    let fingerprint: String // transient; never persisted
    let suggestionTitle: String
    let createdAt: Date
    let expiresAt: Date
    let actions: [ComputerAction]

    init(suggestionID: UUID, fingerprint: String, suggestionTitle: String,
         actions: [ComputerAction], now: Date = Date()) {
        id = UUID()
        self.suggestionID = suggestionID
        self.fingerprint = fingerprint
        self.suggestionTitle = suggestionTitle
        createdAt = now
        expiresAt = now.addingTimeInterval(Self.lifetime)
        self.actions = actions
    }

    /// Any edit creates a new approval identity. An older approval cannot
    /// authorize a changed plan.
    func replacing(actions: [ComputerAction], now: Date = Date()) -> ComputerActionPlan {
        ComputerActionPlan(suggestionID: suggestionID, fingerprint: fingerprint,
                           suggestionTitle: suggestionTitle, actions: actions, now: now)
    }
}

enum ActionPlanGuard {
    static func validate(_ plan: ComputerActionPlan, approvedPlanID: UUID, currentSuggestionID: UUID?,
                         currentFingerprint: String?, currentTitle: String?, now: Date,
                         consumed: Set<UUID>) -> String? {
        guard approvedPlanID == plan.id else { return "The reviewed plan has changed. Review it again." }
        guard !consumed.contains(plan.id) else { return "This approval was already used." }
        guard now >= plan.createdAt, now < plan.expiresAt else { return "The approval plan expired. Review it again." }
        guard plan.suggestionID == currentSuggestionID, plan.fingerprint == currentFingerprint,
              plan.suggestionTitle == currentTitle else { return "The suggestion changed or expired. No action was started." }
        guard !plan.actions.isEmpty, plan.actions.count <= ComputerActionPlan.maximumSteps else {
            return "Choose at least one action, up to six steps."
        }
        let appCount = plan.actions.filter { $0.kind == .activateApplication }.count
        let fileCount = plan.actions.count - appCount
        guard appCount <= 1, fileCount <= ComputerActionPlan.maximumFiles else { return "The plan exceeds its action limit." }
        guard Set(plan.actions.map(\.id)).count == plan.actions.count else { return "Duplicate steps are not allowed." }
        guard plan.actions.allSatisfy({ isLocal($0.targetURL) && isLocal($0.handler.url) }) else {
            return "Only local file URLs are supported."
        }
        return nil
    }

    static func isLocal(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") &&
            url.path.hasPrefix("/")
    }

    /// Deliberately narrow read/open surface. No executable, macro-enabled,
    /// installer, alias, URL shortcut, shell, or app-bundle selection.
    static func permitsDocumentExtension(_ ext: String) -> Bool {
        let allowed: Set<String> = ["pdf", "txt", "md", "rtf", "csv", "tsv", "docx", "xlsx", "pptx",
                                    "png", "jpg", "jpeg", "gif", "webp", "heic", "json"]
        return allowed.contains(ext.lowercased())
    }
}
