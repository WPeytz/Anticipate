import Foundation

enum IntentKind: String, Codable, CaseIterable, Identifiable {
    case prepareMeeting, resumeWork, reviewRoutine
    var id: String { rawValue }

    var label: String {
        switch self {
        case .prepareMeeting: return "Prepare for an event"
        case .resumeWork: return "Resume relevant work"
        case .reviewRoutine: return "Review a recurring workflow"
        }
    }

    var actionLabel: String {
        switch self {
        case .prepareMeeting: return "Review schedule"
        case .resumeWork: return "Open memories"
        case .reviewRoutine: return "Review patterns"
        }
    }
}

/// A hypothesis, not a claim about a person's actual intent. The score is a
/// hand-designed signal strength, NOT a calibrated probability.
struct IntentCandidate: Identifiable, Equatable {
    let kind: IntentKind
    let fingerprint: String // In memory only; never included in feedback logs.
    let title: String
    let detail: String
    let evidence: [String]
    let score: Double
    let targetApplication: MemoryApplication?

    init(kind: IntentKind, fingerprint: String, title: String, detail: String,
         evidence: [String], score: Double, targetApplication: MemoryApplication? = nil) {
        self.kind = kind
        self.fingerprint = fingerprint
        self.title = title
        self.detail = detail
        self.evidence = evidence
        self.score = score
        self.targetApplication = targetApplication
    }

    var id: String { fingerprint }
}

struct IntentSnapshot {
    let application: MemoryApplication?
    let calendar: CalendarContext?
    let notes: [MemoryNote]
    let events: [ContextEvent]
    let now: Date
    let ownKey: String

    var busy: Bool {
        calendar?.events.contains { !$0.isAllDay && $0.isInProgress(at: now) } ?? false
    }
}

enum IntentEngine {
    static func infer(_ snapshot: IntentSnapshot) -> [IntentCandidate] {
        let calendarEvent = snapshot.calendar?.events.first {
            !$0.isAllDay && $0.start > snapshot.now
        }
        let minutes = calendarEvent?.minutesUntilStart(at: snapshot.now)
        let matches = ContextMemoryEngine.recall(notes: snapshot.notes, application: snapshot.application,
                                                  calendarTitle: snapshot.busy ? nil : calendarEvent?.title)
        var candidates: [IntentCandidate] = []

        if let event = calendarEvent, let minutes, minutes <= 60 {
            let relevance = matches.contains { $0.reason.contains("Calendar keyword match") }
            let score = min(0.98, (minutes <= 30 ? 0.88 : 0.65) + (relevance ? 0.08 : 0))
            var evidence = ["A timed event starts in \(minutes) min."]
            if relevance { evidence.append("A saved memory matches the event's keywords.") }
            candidates.append(IntentCandidate(
                kind: .prepareMeeting,
                fingerprint: "meeting|\(event.id)",
                title: "Prepare for \(event.title)",
                detail: "Review your upcoming event and associated context before it starts.",
                evidence: evidence, score: score,
                targetApplication: .init(key: "com.apple.iCal", name: "Calendar")
            ))
        }

        // A saved note can be recalled while working in an app. Exclude solely
        // calendar-derived matches here: they belong to the meeting hypothesis.
        if let app = snapshot.application,
           let match = matches.first(where: { $0.note.application?.key == app.key || $0.reason.contains("App keyword match") }) {
            let scoped = match.note.application?.key == app.key
            candidates.append(IntentCandidate(
                kind: .resumeWork,
                fingerprint: "memory|\(app.key)|\(match.note.id.uuidString)",
                title: "Recall \(match.note.title)",
                detail: "A saved memory may be useful for the work you're doing in \(app.name).",
                evidence: [scoped ? "This note was explicitly saved for \(app.name)." : "The note matches your work app's keywords."],
                score: scoped ? 0.80 : 0.68, targetApplication: app
            ))
        }

        if let app = snapshot.application,
           let next = ContextMemoryEngine.repeatedSwitches(from: app, events: snapshot.events, ownKey: snapshot.ownKey).first {
            candidates.append(IntentCandidate(
                kind: .reviewRoutine,
                fingerprint: "routine|\(app.key)|\(next.application.key)",
                title: "Review your \(app.name) → \(next.application.name) workflow",
                detail: "You may be following a familiar workflow. Review the observed pattern if useful.",
                evidence: ["\(next.count) direct switches observed in retained history.", "This does not establish what you intended."],
                score: min(0.78, 0.50 + Double(next.count) * 0.06), targetApplication: next.application
            ))
        }

        return candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.kind.rawValue < $1.kind.rawValue
        }
    }
}
