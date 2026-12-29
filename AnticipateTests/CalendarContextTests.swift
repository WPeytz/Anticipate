import Foundation
import XCTest

final class CalendarContextTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func event(_ id: String, starts: TimeInterval, ends: TimeInterval, allDay: Bool = false) -> CalendarEventSnapshot {
        CalendarEventSnapshot(id: id, title: id, start: now.addingTimeInterval(starts),
                              end: now.addingTimeInterval(ends), isAllDay: allDay)
    }

    private func context(_ events: [CalendarEventSnapshot]) -> CalendarContext {
        CalendarContext(now: now, horizon: now.addingTimeInterval(7 * 24 * 60 * 60), candidates: events)
    }

    func testEventsAreFilteredAndChronologicallyOrdered() {
        let ended = event("ended", starts: -200, ends: 0)
        let later = event("later", starts: 200, ends: 300)
        let earlier = event("earlier", starts: 100, ends: 200)
        let outside = event("outside", starts: 7 * 24 * 60 * 60, ends: 8 * 24 * 60 * 60)
        let invalid = event("invalid", starts: 10, ends: 5)
        XCTAssertEqual(context([later, ended, outside, invalid, earlier]).events, [earlier, later])
    }

    func testOngoingEventIsFeaturedAheadOfUpcomingEvent() {
        let ongoing = event("ongoing", starts: -120, ends: 120)
        let next = event("next", starts: 60, ends: 300)
        let value = context([next, ongoing])
        XCTAssertEqual(value.featuredEvent, ongoing)
        XCTAssertEqual(value.nextTimedEvent, next)
        XCTAssertEqual(value.otherEvents, [next])
    }

    func testAllDayEventsAreNotFeaturedAsTimedMeetings() {
        let allDay = event("all-day", starts: -3600, ends: 3600, allDay: true)
        let meeting = event("meeting", starts: 1800, ends: 3600)
        XCTAssertEqual(context([allDay, meeting]).featuredEvent, meeting)
        XCTAssertNil(context([allDay]).featuredEvent)
        XCTAssertEqual(context([allDay]).otherEvents, [allDay])
    }

    func testStartIsInclusiveAndEndIsExclusive() {
        let startingNow = event("starting", starts: 0, ends: 60)
        let endingNow = event("ending", starts: -60, ends: 0)
        XCTAssertTrue(startingNow.isInProgress(at: now))
        XCTAssertFalse(endingNow.isInProgress(at: now))
        XCTAssertEqual(context([startingNow, endingNow]).inProgress, [startingNow])
    }

    func testDuplicateOccurrencesAreRemoved() {
        let first = event("same-1", starts: 60, ends: 120)
        let second = event("same-2", starts: 360, ends: 420)
        XCTAssertEqual(context([first, first, second]).events, [first, second])
    }

    func testCountdownRoundsUpAndNeverReturnsNegative() {
        XCTAssertEqual(event("soon", starts: 1, ends: 100).minutesUntilStart(at: now), 1)
        XCTAssertEqual(event("later", starts: 61, ends: 100).minutesUntilStart(at: now), 2)
        XCTAssertEqual(event("ongoing", starts: -10, ends: 10).minutesUntilStart(at: now), 0)
    }
}
