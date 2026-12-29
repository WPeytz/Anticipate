import Foundation

struct MemoryApplication: Codable, Hashable, Identifiable {
    let key: String
    let name: String
    var id: String { key }

    init(key: String, name: String) {
        self.key = key
        self.name = name
    }

    init(event: ContextEvent) {
        self.init(key: event.applicationKey, name: event.applicationName)
    }
}

/// User-authored durable memory. Calendar snapshots are never serialized here.
struct MemoryNote: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let detail: String
    let application: MemoryApplication?
    let createdAt: Date
    let updatedAt: Date

    init(id: UUID = UUID(), title: String, detail: String,
         application: MemoryApplication? = nil, createdAt: Date = Date(),
         updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.detail = detail
        self.application = application
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct ApplicationObservation: Identifiable, Equatable {
    let application: MemoryApplication
    let count: Int
    var id: String { application.key }
}

struct MemoryRecall: Identifiable, Equatable {
    let note: MemoryNote
    let reason: String
    let score: Int
    var id: UUID { note.id }
}

/// Stateless, deterministic retrieval and pattern extraction from existing context.
/// No predictions, embeddings, cloud calls, or background writes.
enum ContextMemoryEngine {
    static func contextApplication(current: MemoryApplication?, events: [ContextEvent],
                                   ownKey: String) -> MemoryApplication? {
        guard let current else { return nil }
        if current.key != ownKey { return current }
        // Opening Anticipate should not erase the actual work context.
        // Never look beyond the current recording session.
        for event in events.reversed() {
            if event.applicationKey != ownKey {
                return MemoryApplication(event: event)
            }
            if event.trigger != .activation { break }
        }
        return nil
    }

    static func observations(events: [ContextEvent], ownKey: String) -> [ApplicationObservation] {
        var counts: [String: ApplicationObservation] = [:]
        for event in events where event.applicationKey != ownKey {
            let item = MemoryApplication(event: event)
            counts[item.key] = ApplicationObservation(application: item,
                                                       count: (counts[item.key]?.count ?? 0) + 1)
        }
        return ordered(Array(counts.values))
    }

    /// Counts direct, observed switches, not predictions or estimates of time spent.
    /// No transitions across launches, resumes, Anticipate activations or long gaps.
    static func repeatedSwitches(from source: MemoryApplication, events: [ContextEvent],
                                 ownKey: String, maximumGap: TimeInterval = 30 * 60) -> [ApplicationObservation] {
        var counts: [String: ApplicationObservation] = [:]
        guard source.key != ownKey else { return [] }
        for (previous, next) in zip(events, events.dropFirst()) {
            let gap = next.timestamp.timeIntervalSince(previous.timestamp)
            guard previous.applicationKey == source.key,
                  next.trigger == .activation, next.applicationKey != ownKey,
                  next.applicationKey != source.key,
                  gap >= 0, gap <= maximumGap else { continue }
            let app = MemoryApplication(event: next)
            counts[app.key] = ApplicationObservation(application: app, count: (counts[app.key]?.count ?? 0) + 1)
        }
        return ordered(Array(counts.values).filter { $0.count >= 2 })
    }

    private static func ordered(_ values: [ApplicationObservation]) -> [ApplicationObservation] {
        values.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.application.key < $1.application.key
        }
    }

    /// App-scoped notes are never recalled for a different app. General notes
    /// are recalled only on matching meaningful app or calendar-title terms.
    static func recall(notes: [MemoryNote], application: MemoryApplication?,
                       calendarTitle: String?) -> [MemoryRecall] {
        let appTerms = terms(application?.name ?? "")
        let calendarTerms = terms(calendarTitle ?? "")
        return notes.compactMap { note -> MemoryRecall? in
            if let scope = note.application, scope.key != application?.key { return nil }
            let titleTerms = terms(note.title)
            let detailTerms = terms(note.detail)
            let allTerms = titleTerms.union(detailTerms)
            let appMatches = allTerms.intersection(appTerms)
            let calendarMatches = allTerms.intersection(calendarTerms)
            let scopeMatch = note.application != nil
            guard scopeMatch || !appMatches.isEmpty || !calendarMatches.isEmpty else { return nil }

            var score = scopeMatch ? 100 : 0
            let contextTerms = appTerms.union(calendarTerms)
            score += titleTerms.intersection(contextTerms).count * 3
            score += detailTerms.intersection(contextTerms).count

            var reasons = [String]()
            if scopeMatch { reasons.append("Saved for this app") }
            else if !appMatches.isEmpty { reasons.append("App keyword match") }
            if !calendarMatches.isEmpty { reasons.append("Calendar keyword match") }
            return MemoryRecall(note: note, reason: reasons.joined(separator: " · "), score: score)
        }
        .sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.note.updatedAt != $1.note.updatedAt { return $0.note.updatedAt > $1.note.updatedAt }
            return $0.note.id.uuidString < $1.note.id.uuidString
        }
    }

    static func search(notes: [MemoryNote], query: String) -> [MemoryNote] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = notes.filter { note in
            trimmed.isEmpty || [note.title, note.detail, note.application?.name ?? ""].contains {
                $0.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        return result.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private static func terms(_ text: String) -> Set<String> {
        let normalized = text.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                      locale: Locale(identifier: "en_US_POSIX"))
        let stopWords: Set<String> = ["the", "and", "for", "with", "from", "this", "that", "into",
                                      "have", "will", "your", "meeting", "event", "team",
                                      "med", "til", "fra", "den", "det", "der", "som", "møde", "mode", "eller"]
        return Set(normalized.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !stopWords.contains($0) })
    }
}
