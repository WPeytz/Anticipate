import Foundation

enum InterventionPolicy: String, Codable, CaseIterable, Identifiable {
    case eager, balanced, conservative, adaptive
    var id: String { rawValue }

    var label: String {
        switch self {
        case .eager: return "Eager"
        case .balanced: return "Balanced"
        case .conservative: return "Conservative"
        case .adaptive: return "Adaptive"
        }
    }

    var cooldown: TimeInterval {
        switch self {
        case .eager: return 2 * 60
        case .balanced, .adaptive: return 10 * 60
        case .conservative: return 20 * 60
        }
    }

    var explanation: String {
        switch self {
        case .eager: return "Any available hypothesis, with a 2-minute cooldown."
        case .balanced: return "Score ≥ 0.70, with a 10-minute cooldown."
        case .conservative: return "Score ≥ 0.85, with a 20-minute cooldown."
        case .adaptive: return "Threshold starts at 0.70 and adapts per suggestion type after three explicit responses."
        }
    }

    func threshold(kind: IntentKind, feedback: [InterventionEvent]) -> Double {
        switch self {
        case .eager: return 0
        case .balanced: return 0.70
        case .conservative: return 0.85
        case .adaptive:
            let relevant = feedback.filter {
                $0.kind == kind && ($0.outcome == .accepted || $0.outcome == .dismissed)
            }
            guard relevant.count >= 3 else { return 0.70 }
            let accepted = relevant.filter { $0.outcome == .accepted }.count
            // Beta(2,2)-smoothed acceptance; not a calibrated measure of helpfulness.
            let rate = Double(accepted + 2) / Double(relevant.count + 4)
            return min(0.90, max(0.55, 0.70 + (0.5 - rate) * 0.40))
        }
    }
}

enum InterventionOutcome: String, Codable, CaseIterable {
    case presented, accepted, dismissed, snoozed, expired
}

/// No event title, app name, memory content, or contextual fingerprint is saved.
struct InterventionEvent: Codable, Identifiable, Equatable {
    let id: UUID
    let suggestionID: UUID
    let timestamp: Date
    let kind: IntentKind
    let policy: InterventionPolicy
    let score: Double
    let outcome: InterventionOutcome

    init(id: UUID = UUID(), suggestionID: UUID, timestamp: Date, kind: IntentKind,
         policy: InterventionPolicy, score: Double, outcome: InterventionOutcome) {
        self.id = id
        self.suggestionID = suggestionID
        self.timestamp = timestamp
        self.kind = kind
        self.policy = policy
        self.score = score
        self.outcome = outcome
    }
}

struct PolicyDecision: Equatable {
    let allowed: Bool
    let reason: String
}

enum PolicyEngine {
    static func decide(policy: InterventionPolicy, kind: IntentKind, score: Double,
                       now: Date, enabled: Bool, busy: Bool, snoozeUntil: Date?,
                       lastPresented: Date?, alreadySeen: Bool,
                       feedback: [InterventionEvent]) -> PolicyDecision {
        if !enabled { return .init(allowed: false, reason: "Proactive suggestions are off.") }
        if busy { return .init(allowed: false, reason: "A timed calendar event is in progress.") }
        if let snoozeUntil, snoozeUntil > now {
            return .init(allowed: false, reason: "Suggestions are snoozed.")
        }
        if alreadySeen { return .init(allowed: false, reason: "This context already received a suggestion.") }
        if let lastPresented, now.timeIntervalSince(lastPresented) < policy.cooldown {
            return .init(allowed: false, reason: "Intervention cooldown is active.")
        }
        let threshold = policy.threshold(kind: kind, feedback: feedback)
        if score < threshold {
            return .init(allowed: false, reason: "Signal strength is below the policy threshold.")
        }
        return .init(allowed: true, reason: "Signal passes the policy and interruption checks.")
    }
}

struct InterventionMetrics {
    let events: [InterventionEvent]
    var presented: Int { events.filter { $0.outcome == .presented }.count }
    var accepted: Int { events.filter { $0.outcome == .accepted }.count }
    var dismissed: Int { events.filter { $0.outcome == .dismissed }.count }
    var snoozed: Int { events.filter { $0.outcome == .snoozed }.count }
    var expired: Int { events.filter { $0.outcome == .expired }.count }
    var explicitAcceptanceRate: Double? {
        let n = accepted + dismissed
        return n > 0 ? Double(accepted) / Double(n) : nil
    }
}
