import Foundation
import XCTest

final class InterventionPolicyTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func decide(_ policy: InterventionPolicy = .balanced, score: Double = 0.9,
                enabled: Bool = true, busy: Bool = false, snoozed: Bool = false,
                seen: Bool = false, last: Date? = nil) -> PolicyDecision {
        PolicyEngine.decide(policy: policy, kind: .prepareMeeting, score: score, now: now,
                            enabled: enabled, busy: busy, snoozeUntil: snoozed ? now.addingTimeInterval(60) : nil,
                            lastPresented: last, alreadySeen: seen, feedback: [])
    }

    func testAllPoliciesHonorHardInterruptionGuards() {
        for policy in InterventionPolicy.allCases {
            XCTAssertFalse(decide(policy, enabled: false).allowed)
            XCTAssertFalse(decide(policy, busy: true).allowed)
            XCTAssertFalse(decide(policy, snoozed: true).allowed)
            XCTAssertFalse(decide(policy, seen: true).allowed)
        }
    }

    func testThresholdsAndCooldownDifferByPolicy() {
        XCTAssertTrue(decide(.eager, score: 0.3).allowed)
        XCTAssertFalse(decide(.balanced, score: 0.69).allowed)
        XCTAssertTrue(decide(.balanced, score: 0.70).allowed)
        XCTAssertFalse(decide(.conservative, score: 0.84).allowed)
        XCTAssertTrue(decide(.conservative, score: 0.85).allowed)
        let fiveMinutesAgo = now.addingTimeInterval(-300)
        XCTAssertTrue(decide(.eager, last: fiveMinutesAgo).allowed)
        XCTAssertFalse(decide(.balanced, last: fiveMinutesAgo).allowed)
        XCTAssertTrue(decide(.balanced, last: now.addingTimeInterval(-600)).allowed)
    }

    private func feedback(_ count: Int, kind: IntentKind, outcome: InterventionOutcome) -> [InterventionEvent] {
        (0..<count).map { _ in
            InterventionEvent(suggestionID: UUID(), timestamp: now, kind: kind, policy: .adaptive,
                              score: 0.8, outcome: outcome)
        }
    }

    func testAdaptivePolicyUsesExplicitFeedbackOnlyAfterMinimumEvidence() {
        let policy = InterventionPolicy.adaptive
        XCTAssertEqual(policy.threshold(kind: .resumeWork, feedback: feedback(2, kind: .resumeWork, outcome: .dismissed)), 0.70)
        XCTAssertGreaterThan(policy.threshold(kind: .resumeWork, feedback: feedback(3, kind: .resumeWork, outcome: .dismissed)), 0.70)
        XCTAssertLessThan(policy.threshold(kind: .resumeWork, feedback: feedback(3, kind: .resumeWork, outcome: .accepted)), 0.70)
        XCTAssertEqual(policy.threshold(kind: .resumeWork, feedback: feedback(10, kind: .prepareMeeting, outcome: .dismissed)), 0.70)
        XCTAssertEqual(policy.threshold(kind: .resumeWork, feedback: feedback(10, kind: .resumeWork, outcome: .snoozed)), 0.70)
    }

    func testAcceptanceRateExcludesUnresolvedAndSnoozedItems() {
        let log = feedback(3, kind: .resumeWork, outcome: .presented) +
            feedback(1, kind: .resumeWork, outcome: .accepted) +
            feedback(1, kind: .resumeWork, outcome: .dismissed) +
            feedback(1, kind: .resumeWork, outcome: .snoozed)
        XCTAssertEqual(InterventionMetrics(events: log).explicitAcceptanceRate, 0.5)
        XCTAssertNil(InterventionMetrics(events: []).explicitAcceptanceRate)
    }

    func testReplayCountsEveryOpportunityAndIsRepeatable() {
        for policy in InterventionPolicy.allCases {
            let first = PolicyLab.run(policy: policy)
            let second = PolicyLab.run(policy: policy)
            XCTAssertEqual(first.total, PolicyLab.scenarios.count)
            XCTAssertEqual(first.helpfulShown, second.helpfulShown)
            XCTAssertEqual(first.unwantedShown, second.unwantedShown)
        }
    }

    func testSyntheticReplayMatchesReferenceFixtureCounts() {
        let expected: [(InterventionPolicy, Int, Int, Int, Int)] = [
            (.eager, 9, 8, 0, 3), (.balanced, 8, 5, 1, 6),
            (.conservative, 3, 0, 6, 11), (.adaptive, 8, 4, 1, 7)
        ]
        for (policy, tp, fp, fn, tn) in expected {
            let result = PolicyLab.run(policy: policy)
            XCTAssertEqual(result.helpfulShown, tp)
            XCTAssertEqual(result.unwantedShown, fp)
            XCTAssertEqual(result.helpfulMissed, fn)
            XCTAssertEqual(result.unwantedAvoided, tn)
        }
    }

    func testReplayDoesNotInterveneInBusyFixture() {
        let busy = PolicyScenario(0, .prepareMeeting, 1.0, false, busy: true, fingerprint: "blocked")
        let result = PolicyLab.run(policy: .eager, scenarios: [busy])
        XCTAssertEqual(result.shown, 0)
        XCTAssertEqual(result.unwantedAvoided, 1)
    }

    func testReplayHonorsDeduplication() {
        let fixtures = [PolicyScenario(0, .resumeWork, 0.8, true, fingerprint: "same"),
                        PolicyScenario(30, .resumeWork, 0.8, false, fingerprint: "same")]
        let result = PolicyLab.run(policy: .balanced, scenarios: fixtures)
        XCTAssertEqual(result.helpfulShown, 1)
        XCTAssertEqual(result.unwantedAvoided, 1)
        XCTAssertEqual(result.precision, 1)
    }
}
