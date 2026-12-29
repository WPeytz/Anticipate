import Foundation

struct MemoryStore {
    static let maximumNotes = 500
    static let maximumTitleLength = 100
    static let maximumDetailLength = 4_000

    enum StoreError: LocalizedError {
        case invalidNote
        case capacityExceeded
        case duplicateIdentifiers

        var errorDescription: String? {
            switch self {
            case .invalidNote: return "A memory needs a title of 1–100 characters and up to 4,000 characters of detail."
            case .capacityExceeded: return "Your notebook is full. Delete a memory before adding another."
            case .duplicateIdentifiers: return "The notebook contains duplicate memory identifiers."
            }
        }
    }

    let fileURL: URL

    static var standard: MemoryStore {
        return MemoryStore(fileURL: AnticipateStorage.directory
            .appendingPathComponent("memory-notes.json"))
    }

    func load() throws -> [MemoryNote] {
        do {
            let data = try Data(contentsOf: fileURL)
            let notes = try JSONDecoder().decode([MemoryNote].self, from: data)
            try validate(notes)
            return notes
        } catch let error as NSError
                    where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
    }

    func save(_ notes: [MemoryNote]) throws {
        try validate(notes)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(notes).write(to: fileURL, options: .atomic)
    }

    private func validate(_ notes: [MemoryNote]) throws {
        guard notes.count <= Self.maximumNotes else { throw StoreError.capacityExceeded }
        guard Set(notes.map(\.id)).count == notes.count else { throw StoreError.duplicateIdentifiers }
        guard notes.allSatisfy({ note in
            !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            note.title.count <= Self.maximumTitleLength && note.detail.count <= Self.maximumDetailLength
        }) else { throw StoreError.invalidNote }
    }
}
