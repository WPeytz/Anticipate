import Foundation
import XCTest

final class ActionAuditStoreTests: XCTestCase {
    private var directory: URL!
    private var store: ActionAuditStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = ActionAuditStore(fileURL: directory.appendingPathComponent("action-audit.json"))
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func event() -> ActionAuditEvent {
        ActionAuditEvent(planID: UUID(), suggestionID: UUID(), step: 1, kind: .openDocument, status: .handedOff)
    }

    func testMissingAuditIsEmpty() throws {
        XCTAssertEqual(try store.load(), [])
    }

    func testRoundTripContainsMetadataOnly() throws {
        let items = [event(), event()]
        try store.save(items)
        XCTAssertEqual(try store.load(), items)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [[String: Any]]
        XCTAssertEqual(Set(json?.first?.keys.map { $0 } ?? []),
                       Set(["id", "planID", "suggestionID", "step", "kind", "status", "timestamp"]))
    }

    func testRetentionAndClear() throws {
        let items = (0...ActionAuditStore.capacity).map { _ in event() }
        try store.save(items)
        XCTAssertEqual(try store.load(), Array(items.suffix(ActionAuditStore.capacity)))
        try store.save([])
        XCTAssertEqual(try store.load(), [])
    }

    func testCorruptAuditIsNotOverwrittenByLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bad = Data("invalid JSON".utf8)
        try bad.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), bad)
    }
}
