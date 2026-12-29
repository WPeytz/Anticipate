import Foundation
import XCTest

final class ComputerActionPlanTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    let suggestion = UUID()
    let identity = LocalIdentity(device: 1, inode: 2)

    private var app: ApprovedApplication {
        ApprovedApplication(name: "Calendar", bundleID: "com.apple.iCal",
                            url: URL(fileURLWithPath: "/System/Applications/Calendar.app"), identity: identity)
    }

    private func document(_ name: String) -> ComputerAction {
        .open(SelectedLocalItem(url: URL(fileURLWithPath: "/tmp/\(name).pdf"), identity: identity,
                                isFolder: false, handler: app))
    }

    private func plan(actions: [ComputerAction]? = nil) -> ComputerActionPlan {
        ComputerActionPlan(suggestionID: suggestion, fingerprint: "candidate",
                           suggestionTitle: "Prepare for meeting", actions: actions ?? [.activate(app)], now: now)
    }

    private func validate(_ plan: ComputerActionPlan, approvedID: UUID? = nil,
                          liveSuggestion: UUID? = nil, fingerprint: String = "candidate",
                          title: String = "Prepare for meeting", date: Date? = nil,
                          consumed: Set<UUID> = []) -> String? {
        ActionPlanGuard.validate(plan, approvedPlanID: approvedID ?? plan.id,
                                 currentSuggestionID: liveSuggestion ?? suggestion,
                                 currentFingerprint: fingerprint, currentTitle: title, now: date ?? now, consumed: consumed)
    }

    func testFreshExactPlanIsAllowed() {
        let value = plan(actions: [.activate(app), document("one")])
        XCTAssertNil(validate(value))
    }

    func testExpiredOrFutureDatedPlanIsRejected() {
        let value = plan()
        XCTAssertNotNil(validate(value, date: now.addingTimeInterval(ComputerActionPlan.lifetime)))
        XCTAssertNotNil(validate(value, date: now.addingTimeInterval(-1)))
    }

    func testEditingInvalidatesPreviousApproval() {
        let original = plan()
        let edited = original.replacing(actions: [.activate(app), document("two")], now: now)
        XCTAssertNotEqual(original.id, edited.id)
        XCTAssertNotNil(validate(edited, approvedID: original.id))
        XCTAssertNil(validate(edited))
    }

    func testConsumedPlanCannotExecuteAgain() {
        let value = plan()
        XCTAssertNotNil(validate(value, consumed: [value.id]))
    }

    func testChangedSuggestionIdentityOrContentIsRejected() {
        let value = plan()
        XCTAssertNotNil(validate(value, liveSuggestion: UUID()))
        XCTAssertNotNil(validate(value, fingerprint: "changed"))
        XCTAssertNotNil(validate(value, title: "Different suggestion"))
        XCTAssertNotNil(ActionPlanGuard.validate(value, approvedPlanID: value.id,
                                                  currentSuggestionID: nil, currentFingerprint: nil,
                                                  currentTitle: nil, now: now, consumed: []))
    }

    func testEmptyDuplicateAndOversizedPlansAreRejected() {
        XCTAssertNotNil(validate(plan(actions: [])))
        XCTAssertNotNil(validate(plan(actions: [.activate(app), .activate(app)])))
        XCTAssertNotNil(validate(plan(actions: [document("one"), document("one")])))
        XCTAssertNotNil(validate(plan(actions: (1...6).map { document("doc\($0)") })))
        XCTAssertNil(validate(plan(actions: [.activate(app)] + (1...5).map { document("doc\($0)") })))
    }

    func testRemoteURLsAreRejected() {
        let item = SelectedLocalItem(url: URL(string: "https://example.com/file.pdf")!, identity: identity,
                                     isFolder: false, handler: app)
        XCTAssertNotNil(validate(plan(actions: [.open(item)])))
    }

    func testDocumentExtensionAllowlistExcludesExecutableAndMacroTypes() {
        XCTAssertTrue(ActionPlanGuard.permitsDocumentExtension("PDF"))
        XCTAssertTrue(ActionPlanGuard.permitsDocumentExtension("docx"))
        for ext in ["app", "command", "sh", "dmg", "pkg", "url", "webloc", "docm", "xlsm", "exe", "py"] {
            XCTAssertFalse(ActionPlanGuard.permitsDocumentExtension(ext), ext)
        }
    }
}
