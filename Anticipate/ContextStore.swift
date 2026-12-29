import Foundation

/// The log is a small, bounded JSON file. All I/O is local.
struct ContextStore {
    let fileURL: URL
    let capacity: Int

    init(fileURL: URL, capacity: Int = 2_000) {
        precondition(capacity > 0)
        self.fileURL = fileURL
        self.capacity = capacity
    }

    static var standard: ContextStore {
        return ContextStore(fileURL: AnticipateStorage.directory
            .appendingPathComponent("context-events.json"))
    }

    /// Events are always ordered oldest to newest.
    func load() throws -> [ContextEvent] {
        do {
            let data = try Data(contentsOf: fileURL)
            return bounded(try JSONDecoder().decode([ContextEvent].self, from: data))
        } catch let error as NSError
                       where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
    }

    func bounded(_ events: [ContextEvent]) -> [ContextEvent] {
        Array(events.suffix(capacity))
    }

    func save(_ events: [ContextEvent]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(bounded(events))
        try data.write(to: fileURL, options: .atomic)
    }

    func clear() throws {
        try save([])
    }
}
