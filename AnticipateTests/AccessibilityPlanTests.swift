import Foundation
import XCTest

final class AccessibilityPlanTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    let target = AXApplicationTarget(pid: 123, bundleID: "com.example.Editor", name: "Editor",
                                     launchDate: Date(timeIntervalSinceReferenceDate: 900_000), bundlePath: "/Applications/Editor.app")
    let link = UUID()

    private func control(role: String = "AXButton", subrole: String = "", label: String = "Expand",
                         operation: AXControlOperation = .press, enabled: Bool = true) -> AXControlDescription {
        AXControlDescription(id: UUID(), path: [0, 1], role: role, subrole: subrole,
                             label: label, enabled: enabled, operations: [operation])
    }

    private func plan(control: AXControlDescription? = nil, operation: AXControlOperation = .press,
                      replacement: String? = nil, previous: Int? = nil, linked: Bool = false) -> AXReviewedPlan {
        let selected = control ?? self.control()
        let snapshot = AXInspectionSnapshot(id: UUID(), application: target, windowTitle: "Test",
                                             controls: [selected], inspectedAt: now, truncated: false)
        return AXReviewedPlan(snapshot: snapshot, control: selected, operation: operation, replacement: replacement,
                              previousCharacterCount: previous, linkedSuggestionID: linked ? link : nil, now: now)
    }

    private func validate(_ plan: AXReviewedPlan, id: UUID? = nil, snapshot: UUID? = nil,
                          app: AXApplicationTarget? = nil, liveSuggestion: UUID? = nil,
                          consumed: Set<UUID> = [], date: Date? = nil) -> String? {
        AXApprovalGuard.validate(plan, approvedID: id ?? plan.id, snapshotID: snapshot ?? plan.snapshotID,
                                 currentTarget: app ?? target, liveSuggestionID: liveSuggestion,
                                 consumed: consumed, now: date ?? now)
    }

    func testExactFreshManualPlanAllowed() {
        XCTAssertNil(validate(plan()))
    }

    func testApprovalIdentityAndSnapshotAreBound() {
        let value = plan()
        XCTAssertNotNil(validate(value, id: UUID()))
        XCTAssertNotNil(validate(value, snapshot: UUID()))
        XCTAssertNotNil(validate(value, consumed: [value.id]))
    }

    func testExpiryAndProcessIdentityAreBound() {
        let value = plan()
        XCTAssertNotNil(validate(value, date: now.addingTimeInterval(90)))
        let restarted = AXApplicationTarget(pid: target.pid, bundleID: target.bundleID, name: target.name,
                                            launchDate: now, bundlePath: target.bundlePath)
        XCTAssertNotNil(validate(value, app: restarted))
    }

    func testSuggestionExpiryBlocksLinkedPlan() {
        let value = plan(linked: true)
        XCTAssertNotNil(validate(value))
        XCTAssertNil(validate(value, liveSuggestion: link))
        XCTAssertNotNil(validate(value, liveSuggestion: UUID()))
    }

    func testSensitiveAndHighRiskControlsDeniedEvenIfAdvertised() {
        for label in ["Delete account", "Send message", "Confirm payment", "Approve", "Password", "Slet", "OK"] {
            XCTAssertNotNil(validate(plan(control: control(label: label))), label)
        }
        let secure = control(role: "AXTextField", subrole: "AXSecureTextField", label: "Field", operation: .replaceText)
        XCTAssertNotNil(validate(plan(control: secure, operation: .replaceText, replacement: "test", previous: 0)))
        XCTAssertNotNil(validate(plan(control: control(enabled: false))))
    }

    func testTextIsBoundAndRestricted() {
        let field = control(role: "AXTextField", label: "Search", operation: .replaceText)
        XCTAssertNil(validate(plan(control: field, operation: .replaceText, replacement: "Hello", previous: 0)))
        XCTAssertNotNil(validate(plan(control: field, operation: .replaceText, replacement: "a\nb", previous: 0)))
        XCTAssertNotNil(validate(plan(control: field, operation: .replaceText, replacement: String(repeating: "a", count: 501), previous: 0)))
        XCTAssertNotNil(validate(plan(control: field, operation: .replaceText, replacement: "Hello", previous: 2001)))
        XCTAssertNotNil(validate(plan(replacement: "unexpected")))
    }

    func testIdentifierBackedTextEditDiscoveryIsNarrowlyScoped() {
        let label = AXControlSafety.textEditIdentifierLabel(bundleID: "com.apple.TextEdit", role: "AXTextArea",
                                                            subrole: "", identifier: "TextView")
        XCTAssertEqual(label, "TextEdit text area (identifier: TextView)")
        XCTAssertTrue(AXControlSafety.permits(operation: .replaceText, role: "AXTextArea", subrole: "", label: label ?? ""))
        for (app, role, subrole, identifier) in [
            ("com.example.Editor", "AXTextArea", "", "TextView"),
            ("com.apple.TextEdit", "AXTextField", "", "TextView"),
            ("com.apple.TextEdit", "AXButton", "", "TextView"),
            ("com.apple.TextEdit", "AXTextArea", "AXSecureTextField", "TextView"),
            ("com.apple.TextEdit", "AXTextArea", "", "Password"),
            ("com.apple.TextEdit", "AXTextArea", "", ""),
            ("com.apple.TextEdit", "AXTextArea", "", "field\nname"),
            ("com.apple.TextEdit", "AXTextArea", "", String(repeating: "a", count: 101))
        ] {
            XCTAssertNil(AXControlSafety.textEditIdentifierLabel(bundleID: app, role: role, subrole: subrole, identifier: identifier))
        }
    }

    func testMissingEnabledAttributeOnlyAllowsWritableIdentifierBackedTextEditArea() {
        let label = "TextEdit text area (identifier: TextView)"
        func eligible(_ explicit: Bool?, unavailable: Bool = true, app: String = "com.apple.TextEdit",
                      role: String = "AXTextArea", subrole: String = "", identifier: String = "TextView",
                      displayed: String = "TextEdit text area (identifier: TextView)", writable: Bool = true) -> Bool {
            AXControlSafety.eligibleEnabledState(explicit: explicit, enabledAttributeUnavailable: unavailable,
                bundleID: app, role: role, subrole: subrole, identifier: identifier, label: displayed, valueSettable: writable)
        }
        XCTAssertTrue(eligible(nil))
        XCTAssertFalse(eligible(false))
        XCTAssertFalse(eligible(nil, unavailable: false))
        XCTAssertFalse(eligible(nil, app: "com.example.Editor"))
        XCTAssertFalse(eligible(nil, role: "AXButton"))
        XCTAssertFalse(eligible(nil, subrole: "AXSecureTextField"))
        XCTAssertFalse(eligible(nil, identifier: "Password"))
        XCTAssertFalse(eligible(nil, displayed: "Different label"))
        XCTAssertFalse(eligible(nil, writable: false))
        XCTAssertTrue(eligible(true, unavailable: false, displayed: label))
    }

    func testToolbarScopeDoesNotExpandActionPolicy() {
        let calendar = AXApplicationTarget(pid: 123, bundleID: "com.apple.iCal", name: "Calendar",
                                           launchDate: target.launchDate, bundlePath: "/System/Applications/Calendar.app")
        let week = control(role: "AXRadioButton", label: "Week")
        let snapshot = AXInspectionSnapshot(id: UUID(), application: calendar, windowTitle: "Test",
                                             controls: [week], inspectedAt: now, truncated: false, toolbarOnly: true)
        let reviewed = AXReviewedPlan(snapshot: snapshot, control: week, operation: .press, replacement: nil,
                                      previousCharacterCount: nil, linkedSuggestionID: nil, now: now)
        XCTAssertTrue(reviewed.toolbarOnly)
        XCTAssertNil(validate(reviewed, app: calendar))
        XCTAssertFalse(plan().toolbarOnly)
        XCTAssertFalse(AXControlSafety.toolbarScopeAllowed(bundleID: "com.apple.finder"))
        XCTAssertFalse(AXControlSafety.toolbarScopeAllowed(bundleID: "com.example.Editor"))
        XCTAssertFalse(AXControlSafety.permits(operation: .press, role: "AXRadioButton", subrole: "", label: "Format"))
        let field = control(role: "AXTextField", label: "Search", operation: .replaceText)
        let write = AXReviewedPlan(snapshot: snapshot, control: field, operation: .replaceText,
                                   replacement: "Synthetic", previousCharacterCount: 0, linkedSuggestionID: nil, now: now)
        XCTAssertNotNil(validate(write, app: calendar))
    }

    func testRestrictedApplicationFilter() {
        XCTAssertFalse(AXControlSafety.appAllowed(bundleID: "com.apple.systempreferences"))
        XCTAssertFalse(AXControlSafety.appAllowed(bundleID: "com.apple.Terminal"))
        XCTAssertFalse(AXControlSafety.appAllowed(bundleID: "com.williampeytz.Anticipate.Accessibility"))
        XCTAssertTrue(AXControlSafety.appAllowed(bundleID: "com.apple.calculator"))
    }
}
