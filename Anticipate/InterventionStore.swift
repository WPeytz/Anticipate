import Foundation

struct InterventionStore {
    static let capacity = 1_000
    let fileURL: URL

    static var standard: InterventionStore {
        return InterventionStore(fileURL: AnticipateStorage.directory
            .appendingPathComponent("intervention-feedback.json"))
    }

    func load() throws -> [InterventionEvent] {
        do {
            let data = try Data(contentsOf: fileURL)
            return Array(try JSONDecoder().decode([InterventionEvent].self, from: data).suffix(Self.capacity))
        } catch let error as NSError
                    where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
    }

    func save(_ events: [InterventionEvent]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Array(events.suffix(Self.capacity))).write(to: fileURL, options: .atomic)
    }
}
