import Foundation
import XCTest

final class IntentEngineTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    let app = MemoryApplication(key: "editor", name: "Xcode")

    func snapshot(app: MemoryApplication? = nil, calendar: CalendarContext? = nil,
                  notes: [MemoryNote] = [], events: [ContextEvent] = []) -> IntentSnapshot {
        IntentSnapshot(application: app, calendar: calendar, notes: notes, events: events,
                       now: now, ownKey: "self")
    }

    private func scheduled(_ id: String, start: TimeInterval, end: TimeInterval, allDay: Bool = false) -> CalendarEventSnapshot {
        CalendarEventSnapshot(id: id, title: "Thesis meeting", start: now.addingTimeInterval(start),
                              end: now.addingTimeInterval(end), isAllDay: allDay)
    }

    private func calendar(_ events: [CalendarEventSnapshot]) -> CalendarContext {
        CalendarContext(now: now, horizon: now.addingTimeInterval(86_400), candidates: events)
    }

    func testNoEvidenceProducesNoIntent() {
        XCTAssertTrue(IntentEngine.infer(snapshot()).isEmpty)
    }

    func testUpcomingMeetingProducesHighStrengthCandidate() {
        let near = scheduled("near", start: 15 * 60, end: 45 * 60)
        let result = IntentEngine.infer(snapshot(calendar: calendar([near])))
        XCTAssertEqual(result.first?.kind, .prepareMeeting)
        XCTAssertEqual(result.first?.score, 0.88)
        XCTAssertEqual(result.first?.targetApplication?.key, "com.apple.iCal")
    }

    func testDistantAndAllDayEventsDoNotProduceMeetingIntent() {
        let distant = scheduled("distant", start: 61 * 60, end: 90 * 60)
        let allDay = scheduled("allday", start: 60, end: 3600, allDay: true)
        XCTAssertTrue(IntentEngine.infer(snapshot(calendar: calendar([distant, allDay]))).isEmpty)
    }

    func testCalendarKeywordMatchesStrengthenMeetingEvidence() {
        let near = scheduled("near", start: 15 * 60, end: 45 * 60)
        let note = MemoryNote(title: "Thesis experiments", detail: "")
        let result = IntentEngine.infer(snapshot(calendar: calendar([near]), notes: [note]))
        XCTAssertEqual(result.first?.kind, .prepareMeeting)
        XCTAssertGreaterThan(result.first?.score ?? 0, 0.88)
    }

    func testOnlyMatchingApplicationScopedNoteSupportsResume() {
        let correct = MemoryNote(title: "Build instructions", detail: "", application: app)
        let wrong = MemoryNote(title: "Build instructions", detail: "", application: .init(key: "other", name: "Safari"))
        let hypotheses = IntentEngine.infer(snapshot(app: app, notes: [wrong, correct]))
        XCTAssertEqual(hypotheses.count, 1)
        XCTAssertEqual(hypotheses.first?.kind, .resumeWork)
        XCTAssertEqual(hypotheses.first?.score, 0.80)
        XCTAssertEqual(hypotheses.first?.targetApplication, app)
    }

    func testRoutineUsesObservedDestinationAsTypedTarget() {
        let destination = MemoryApplication(key: "browser", name: "Safari")
        func event(_ application: MemoryApplication, _ seconds: TimeInterval) -> ContextEvent {
            ContextEvent(timestamp: now.addingTimeInterval(seconds), applicationName: application.name,
                         bundleIdentifier: application.key, trigger: .activation)
        }
        let events = [event(app, -40), event(destination, -30), event(app, -20), event(destination, -10)]
        let result = IntentEngine.infer(snapshot(app: app, events: events))
        XCTAssertEqual(result.first?.kind, .reviewRoutine)
        XCTAssertEqual(result.first?.targetApplication, destination)
    }

    func testBusyContextReevaluatedAgainstCurrentTime() {
        let event = scheduled("active", start: -60, end: 60)
        XCTAssertTrue(snapshot(calendar: calendar([event])).busy)
        let allDay = scheduled("allday", start: -60, end: 60, allDay: true)
        XCTAssertFalse(snapshot(calendar: calendar([allDay])).busy)
    }
}
