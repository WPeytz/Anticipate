import Foundation
import XCTest

final class InterventionStoreTests: XCTestCase {
    private var directory: URL!
    private var store: InterventionStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = InterventionStore(fileURL: directory.appendingPathComponent("intervention-feedback.json"))
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func event() -> InterventionEvent {
        InterventionEvent(suggestionID: UUID(), timestamp: Date(), kind: .resumeWork,
                          policy: .balanced, score: 0.8, outcome: .accepted)
    }

    func testMissingStoreStartsEmpty() throws {
        XCTAssertEqual(try store.load(), [])
    }

    func testRoundTripAndMetadataOnly() throws {
        let records = [event(), event()]
        try store.save(records)
        XCTAssertEqual(try store.load(), records)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [[String: Any]]
        XCTAssertEqual(Set(json?.first?.keys.map { $0 } ?? []),
                       Set(["id", "suggestionID", "timestamp", "kind", "policy", "score", "outcome"]))
    }

    func testRetentionAndClear() throws {
        let records = (0...InterventionStore.capacity).map { _ in event() }
        try store.save(records)
        XCTAssertEqual(try store.load(), Array(records.suffix(InterventionStore.capacity)))
        try store.save([])
        XCTAssertEqual(try store.load(), [])
    }

    func testUnreadableStoreRemainsIntact() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let invalid = Data("invalid JSON".utf8)
        try invalid.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), invalid)
    }
}
