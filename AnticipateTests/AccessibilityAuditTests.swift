import Foundation
import XCTest

final class AccessibilityAuditTests: XCTestCase {
    private var directory: URL!
    private var store: AXAuditStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = AXAuditStore(fileURL: directory.appendingPathComponent("accessibility-audit.json"))
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
    private func item() -> AXAuditEvent {
        AXAuditEvent(planID: UUID(), operation: .replaceText, status: .verified)
    }
    func testRoundTripContainsMetadataOnly() throws {
        XCTAssertEqual(try store.load(), [])
        let records = [item(), item()]
        try store.save(records)
        XCTAssertEqual(try store.load(), records)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [[String: Any]]
        XCTAssertEqual(Set(json?.first?.keys.map { $0 } ?? []), Set(["id", "planID", "operation", "status", "timestamp"]))
    }
    func testRetentionAndClear() throws {
        let records = (0...AXAuditStore.capacity).map { _ in item() }
        try store.save(records)
        XCTAssertEqual(try store.load(), Array(records.suffix(AXAuditStore.capacity)))
        try store.save([])
        XCTAssertEqual(try store.load(), [])
    }
    func testCorruptLogPreservedOnLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bad = Data("invalid JSON".utf8)
        try bad.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), bad)
    }
}
