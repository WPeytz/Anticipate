import Foundation
import XCTest

final class MemoryContextTests: XCTestCase {
    let a = MemoryApplication(key: "a", name: "Xcode")
    let b = MemoryApplication(key: "b", name: "Safari")
    let own = MemoryApplication(key: "self", name: "Anticipate")
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func event(_ app: MemoryApplication, _ seconds: TimeInterval, _ trigger: ContextEvent.Trigger = .activation) -> ContextEvent {
        ContextEvent(timestamp: now.addingTimeInterval(seconds), applicationName: app.name,
                     bundleIdentifier: app.key, trigger: trigger)
    }

    func testUsesLastWorkAppWhileAnticipateIsFrontmost() {
        let events = [event(a, 0, .launch), event(b, 5), event(own, 10)]
        XCTAssertEqual(ContextMemoryEngine.contextApplication(current: own, events: events, ownKey: own.key), b)
        XCTAssertEqual(ContextMemoryEngine.contextApplication(current: a, events: events, ownKey: own.key), a)
        XCTAssertNil(ContextMemoryEngine.contextApplication(current: nil, events: events, ownKey: own.key))
    }

    func testDoesNotRecallWorkAppFromPreviousSession() {
        let events = [event(a, 0), event(own, 10, .resume), event(own, 15)]
        XCTAssertNil(ContextMemoryEngine.contextApplication(current: own, events: events, ownKey: own.key))
    }

    func testPatternsCountOnlyDirectValidRepeatedSwitches() {
        let events = [event(a, 0, .launch), event(b, 20), event(a, 30), event(b, 40),
                      event(a, 50), event(own, 60), event(b, 70), event(a, 80),
                      event(b, 90, .resume), event(a, 100), event(b, 5000)]
        let result = ContextMemoryEngine.repeatedSwitches(from: a, events: events, ownKey: own.key)
        XCTAssertEqual(result, [ApplicationObservation(application: b, count: 2)])
        XCTAssertEqual(ContextMemoryEngine.observations(events: events, ownKey: own.key).count, 2)
    }

    func testOneOffSwitchIsNotARepeatedPattern() {
        XCTAssertTrue(ContextMemoryEngine.repeatedSwitches(from: a, events: [event(a, 0), event(b, 10)], ownKey: own.key).isEmpty)
    }

    func testAppScopedNotesRankFirstAndOtherAppIsExcluded() {
        let exact = MemoryNote(title: "Build command", detail: "", application: a)
        let general = MemoryNote(title: "Xcode build", detail: "Xcode project")
        let wrongApp = MemoryNote(title: "Xcode build", detail: "", application: b)
        let result = ContextMemoryEngine.recall(notes: [wrongApp, general, exact], application: a, calendarTitle: nil)
        XCTAssertEqual(result.map(\.note.id), [exact.id, general.id])
    }

    func testCalendarKeywordsRecallGeneralNotesWithoutPersistence() {
        let note = MemoryNote(title: "Thesis proposal", detail: "Experiments")
        let other = MemoryNote(title: "Workout", detail: "")
        let result = ContextMemoryEngine.recall(notes: [other, note], application: nil, calendarTitle: "Thesis meeting")
        XCTAssertEqual(result.map(\.note.id), [note.id])
        XCTAssertEqual(result.first?.reason, "Calendar keyword match")
        XCTAssertTrue(ContextMemoryEngine.recall(notes: [other, note], application: nil, calendarTitle: nil).isEmpty)
    }

    func testSearchIsCaseAndDiacriticInsensitive() {
        let note = MemoryNote(title: "Résumé", detail: "Application", application: a)
        XCTAssertEqual(ContextMemoryEngine.search(notes: [note], query: "resume"), [note])
        XCTAssertEqual(ContextMemoryEngine.search(notes: [note], query: "XCODE"), [note])
        XCTAssertTrue(ContextMemoryEngine.search(notes: [note], query: "missing").isEmpty)
    }
}
