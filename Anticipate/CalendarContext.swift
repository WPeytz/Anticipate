import Foundation

/// A minimal, in-memory representation of an event. No notes, attendees,
/// locations, meeting URLs, alarms or calendar identifiers are retained.
struct CalendarEventSnapshot: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool

    func isInProgress(at date: Date) -> Bool {
        start <= date && date < end
    }

    /// Rounds up so that a future event never shows "0 min".
    func minutesUntilStart(at date: Date) -> Int {
        max(0, Int(ceil(start.timeIntervalSince(date) / 60)))
    }
}

/// Pure context logic, independent of EventKit and the system clock.
struct CalendarContext: Equatable {
    let now: Date
    let horizon: Date
    let events: [CalendarEventSnapshot]

    init(now: Date, horizon: Date, candidates: [CalendarEventSnapshot]) {
        self.now = now
        self.horizon = horizon
        var seen = Set<String>()
        events = candidates
            .filter { $0.end > now && $0.start < horizon && $0.end > $0.start }
            .sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                if $0.end != $1.end { return $0.end < $1.end }
                return $0.id < $1.id
            }
            .filter { seen.insert($0.id).inserted }
    }

    var inProgress: [CalendarEventSnapshot] {
        events.filter { !$0.isAllDay && $0.isInProgress(at: now) }
    }

    var nextTimedEvent: CalendarEventSnapshot? {
        events.first { !$0.isAllDay && $0.start > now }
    }

    var featuredEvent: CalendarEventSnapshot? {
        inProgress.first ?? nextTimedEvent
    }

    var otherEvents: [CalendarEventSnapshot] {
        let featuredID = featuredEvent?.id
        return events.filter { $0.id != featuredID }
    }
}
