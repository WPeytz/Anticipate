import Foundation

/// A synthetic opportunity is labeled by the fixture author, not by an actual user.
struct PolicyScenario {
    let time: TimeInterval
    let kind: IntentKind
    let score: Double
    let helpful: Bool
    let busy: Bool
    let fingerprint: String

    init(_ minutes: Double, _ kind: IntentKind, _ score: Double, _ helpful: Bool,
         busy: Bool = false, fingerprint: String) {
        self.time = minutes * 60
        self.kind = kind
        self.score = score
        self.helpful = helpful
        self.busy = busy
        self.fingerprint = fingerprint
    }
}

struct PolicyLabResult: Identifiable {
    let policy: InterventionPolicy
    let helpfulShown: Int
    let unwantedShown: Int
    let helpfulMissed: Int
    let unwantedAvoided: Int

    var id: InterventionPolicy { policy }
    var shown: Int { helpfulShown + unwantedShown }
    var total: Int { shown + helpfulMissed + unwantedAvoided }
    var precision: Double? { shown == 0 ? nil : Double(helpfulShown) / Double(shown) }
    var recall: Double? {
        let positives = helpfulShown + helpfulMissed
        return positives == 0 ? nil : Double(helpfulShown) / Double(positives)
    }
    // Illustrative utility, explicitly not learned from real users.
    var utility: Double { Double(helpfulShown) - Double(unwantedShown) - 0.5 * Double(helpfulMissed) }
}

enum PolicyLab {
    static let scenarios: [PolicyScenario] = [
        .init(0, .prepareMeeting, 0.91, true, fingerprint: "m1"),
        .init(3, .resumeWork, 0.76, false, fingerprint: "w1"),
        .init(13, .reviewRoutine, 0.62, false, fingerprint: "r1"),
        .init(25, .resumeWork, 0.81, true, fingerprint: "w2"),
        .init(27, .prepareMeeting, 0.94, false, busy: true, fingerprint: "m2"),
        .init(40, .reviewRoutine, 0.71, true, fingerprint: "r2"),
        .init(50, .resumeWork, 0.73, false, fingerprint: "w3"),
        .init(65, .prepareMeeting, 0.88, true, fingerprint: "m3"),
        .init(70, .prepareMeeting, 0.88, false, fingerprint: "m3"),
        .init(82, .resumeWork, 0.76, false, fingerprint: "w4"),
        .init(100, .resumeWork, 0.74, false, fingerprint: "w5"),
        .init(115, .resumeWork, 0.75, true, fingerprint: "w6"),
        .init(130, .reviewRoutine, 0.67, true, fingerprint: "r3"),
        .init(148, .prepareMeeting, 0.96, true, fingerprint: "m4"),
        .init(151, .reviewRoutine, 0.78, false, busy: true, fingerprint: "r4"),
        .init(164, .resumeWork, 0.72, false, fingerprint: "w7"),
        .init(185, .resumeWork, 0.81, true, fingerprint: "w8"),
        .init(205, .reviewRoutine, 0.55, false, fingerprint: "r5"),
        .init(222, .prepareMeeting, 0.78, true, fingerprint: "m5"),
        .init(240, .resumeWork, 0.73, false, fingerprint: "w9")
    ]

    static func run(policy: InterventionPolicy, scenarios: [PolicyScenario] = PolicyLab.scenarios) -> PolicyLabResult {
        let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var lastPresented: Date?
        var seen = Set<String>()
        var feedback = [InterventionEvent]()
        var tp = 0, fp = 0, fn = 0, tn = 0

        for scenario in scenarios.sorted(by: { $0.time < $1.time }) {
            let now = start.addingTimeInterval(scenario.time)
            let decision = PolicyEngine.decide(policy: policy, kind: scenario.kind, score: scenario.score,
                                               now: now, enabled: true, busy: scenario.busy, snoozeUntil: nil,
                                               lastPresented: lastPresented, alreadySeen: seen.contains(scenario.fingerprint),
                                               feedback: feedback)
            if decision.allowed {
                if scenario.helpful { tp += 1 } else { fp += 1 }
                lastPresented = now
                seen.insert(scenario.fingerprint)
                // The simulated agent learns only from suggestions it actually
                // showed; unseen scenario labels are not leaked into its policy.
                feedback.append(InterventionEvent(suggestionID: UUID(), timestamp: now, kind: scenario.kind,
                                                  policy: policy, score: scenario.score,
                                                  outcome: scenario.helpful ? .accepted : .dismissed))
            } else {
                if scenario.helpful { fn += 1 } else { tn += 1 }
            }
        }
        return PolicyLabResult(policy: policy, helpfulShown: tp, unwantedShown: fp,
                               helpfulMissed: fn, unwantedAvoided: tn)
    }
}
