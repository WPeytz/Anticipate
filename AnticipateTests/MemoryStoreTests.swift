import Foundation
import XCTest

final class MemoryStoreTests: XCTestCase {
    private var directory: URL!
    private var store: MemoryStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = MemoryStore(fileURL: directory.appendingPathComponent("memory-notes.json"))
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func testMissingNotebookStartsEmpty() throws {
        XCTAssertEqual(try store.load(), [])
    }

    func testSaveUpdateAndClearRoundTrip() throws {
        let original = MemoryNote(title: "Thesis", detail: "Draft",
                                  application: MemoryApplication(key: "editor", name: "Editor"))
        try store.save([original])
        XCTAssertEqual(try store.load(), [original])
        let updated = MemoryNote(id: original.id, title: "Thesis", detail: "Updated",
                                 application: original.application, createdAt: original.createdAt)
        try store.save([updated])
        XCTAssertEqual(try store.load(), [updated])
        try store.save([])
        XCTAssertEqual(try store.load(), [])
    }

    func testInvalidWritesPreservePreviousFile() throws {
        let valid = MemoryNote(title: "Valid", detail: "")
        try store.save([valid])
        XCTAssertThrowsError(try store.save([MemoryNote(title: "   ", detail: "")]))
        XCTAssertThrowsError(try store.save([valid, valid]))
        XCTAssertThrowsError(try store.save([MemoryNote(title: "Oversize", detail: String(repeating: "x", count: 4001))]))
        XCTAssertEqual(try store.load(), [valid])
    }

    func testCapacityIsNotSilentlyTruncated() throws {
        let notes = (0...MemoryStore.maximumNotes).map { MemoryNote(title: "Note \($0)", detail: "") }
        XCTAssertThrowsError(try store.save(notes))
        XCTAssertEqual(try store.load(), [])
    }

    func testCorruptNotebookRemainsIntact() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let corrupt = Data("invalid JSON".utf8)
        try corrupt.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), corrupt)
    }
}
