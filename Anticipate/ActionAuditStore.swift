import Foundation

enum ActionAuditStatus: String, Codable {
    case started, handedOff, failed, skipped
}

struct ActionAuditEvent: Codable, Identifiable, Equatable {
    let id: UUID
    let planID: UUID
    let suggestionID: UUID
    let step: Int
    let kind: ComputerActionKind
    let status: ActionAuditStatus
    let timestamp: Date

    init(planID: UUID, suggestionID: UUID, step: Int, kind: ComputerActionKind,
         status: ActionAuditStatus, timestamp: Date = Date(), id: UUID = UUID()) {
        self.id = id
        self.planID = planID
        self.suggestionID = suggestionID
        self.step = step
        self.kind = kind
        self.status = status
        self.timestamp = timestamp
    }
}

struct ActionAuditStore {
    static let capacity = 1_000
    let fileURL: URL

    static var standard: ActionAuditStore {
        return ActionAuditStore(fileURL: AnticipateStorage.directory
            .appendingPathComponent("action-audit.json"))
    }

    func load() throws -> [ActionAuditEvent] {
        do {
            return Array(try JSONDecoder().decode([ActionAuditEvent].self, from: Data(contentsOf: fileURL))
                .suffix(Self.capacity))
        } catch let error as NSError
                    where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
    }

    func save(_ items: [ActionAuditEvent]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Array(items.suffix(Self.capacity))).write(to: fileURL, options: .atomic)
    }
}
