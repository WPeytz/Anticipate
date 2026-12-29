import XCTest


final class ContextStoreTests: XCTestCase {
    private var directory: URL!
    private var store: ContextStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = ContextStore(fileURL: directory.appendingPathComponent("history.json"), capacity: 3)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func event(_ name: String) -> ContextEvent {
        ContextEvent(applicationName: name, bundleIdentifier: "example.\(name)", trigger: .activation)
    }

    func testMissingHistoryIsEmpty() throws {
        XCTAssertEqual(try store.load(), [])
    }

    func testRoundTripPreservesEvents() throws {
        let events = [event("Finder"), event("Safari")]
        try store.save(events)
        XCTAssertEqual(try store.load(), events)
    }

    func testCapacityRetainsNewestEvents() throws {
        let events = ["One", "Two", "Three", "Four"].map(event)
        try store.save(events)
        XCTAssertEqual(try store.load(), Array(events.suffix(3)))
    }

    func testClearRemovesPersistedEvents() throws {
        try store.save([event("Finder")])
        try store.clear()
        XCTAssertEqual(try store.load(), [])
    }

    func testCorruptLogRaisesErrorInsteadOfSilentlyDiscarding() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let corrupt = Data("invalid JSON".utf8)
        try corrupt.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), corrupt)
    }
}
