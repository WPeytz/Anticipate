import Foundation
import XCTest

final class NextAppPredictionTests: XCTestCase {
    private let epoch = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private func event(_ key: String?, _ seconds: Int, _ trigger: ContextEvent.Trigger = .activation) -> ContextEvent {
        ContextEvent(timestamp: epoch.addingTimeInterval(Double(seconds)),
                     applicationName: key ?? "Unknown", bundleIdentifier: key, trigger: trigger)
    }

    private func history(_ keys: [String]) -> NextAppPredictionEngine.History {
        NextAppPredictionEngine.history(keys.enumerated().map { event($0.element, $0.offset * 10) })
    }

    func testSessionAndDuplicateBoundaries() {
        let events = [
            event("a", 0, .launch), event("a", 1),
            event("com.williampeytz.Anticipate", 2), event("b", 3),
            event("c", 4, .resume), event("d", 5),
            event(nil, 6), event("e", 7), event("f", 8),
            event("g", 4000), event("h", 4001),
            event("i", 3999), event("j", 4002)
        ]
        let result = NextAppPredictionEngine.history(events)
        XCTAssertEqual(result.transitions.map { $0.from.key + $0.to.key }, ["ab", "cd", "ef", "gh", "ij"])
        XCTAssertTrue(result.transitions.allSatisfy { $0.previous == nil })
    }

    func testOwnLaunchBreaksSession() {
        let result = NextAppPredictionEngine.history([
            event("a", 0), event("com.williampeytz.Anticipate.Accessibility", 1, .launch), event("b", 2)
        ])
        XCTAssertTrue(result.transitions.isEmpty)
    }

    func testForecastNormalizedAndExcludesCurrent() throws {
        let keys = Array(repeating: ["a", "b", "c"], count: 15).flatMap { $0 }
        let result = history(keys)
        let forecast = try XCTUnwrap(NextAppPredictionEngine.forecast(result, now: epoch.addingTimeInterval(441)))
        XCTAssertEqual(forecast.candidates.first?.key, "a")
        XCTAssertFalse(forecast.candidates.contains { $0.key == "c" })
        XCTAssertEqual(forecast.candidates.reduce(0) { $0 + $1.probability }, 1, accuracy: 1e-10)
        XCTAssertNil(NextAppPredictionEngine.forecast(result, now: epoch.addingTimeInterval(5000)))
    }

    func testInsufficientHistory() {
        let result = history(["a", "b", "c"])
        XCTAssertNil(NextAppPredictionEngine.evaluate(result))
        XCTAssertNil(NextAppPredictionEngine.forecast(result, now: epoch.addingTimeInterval(20)))
    }

    func testEveryMethodUsesIdenticalChronologicalTestSet() throws {
        let result = history(Array(repeating: ["a", "b", "c"], count: 31).flatMap { $0 })
        let report = try XCTUnwrap(NextAppPredictionEngine.evaluate(result))
        XCTAssertEqual(report.training, 64)
        XCTAssertEqual(report.test, 28)
        XCTAssertEqual(report.unseen, 0)
        XCTAssertEqual(report.metrics.count, 3)
        XCTAssertTrue(report.metrics.allSatisfy { $0.trials == 28 })
        XCTAssertEqual(report.metrics.first(where: { $0.method == .markov })?.top1, 28)
        XCTAssertEqual(report.metrics.first(where: { $0.method == .personalized })?.top1, 28)
    }

    func testUnseenFutureDestinationIsNotPredictedBeforeLearning() throws {
        // 30 training transitions, 13 test transitions, with a unique destination first seen in test.
        var keys = (0...30).map { $0.isMultiple(of: 2) ? "a" : "b" }
        keys += ["never-seen", "a", "b", "a", "b", "a", "b", "a", "b", "a", "b", "a", "b"]
        let report = try XCTUnwrap(NextAppPredictionEngine.evaluate(history(keys)))
        XCTAssertEqual(report.training, 30)
        XCTAssertEqual(report.test, 13)
        XCTAssertEqual(report.unseen, 1)
        XCTAssertTrue(report.metrics.allSatisfy { $0.top3 <= 12 })
        XCTAssertFalse(report.summary.contains("never-seen"))
    }

    func testSecondOrderPatternBeatsFirstOrderOnSyntheticSequence() throws {
        let keys = Array(repeating: ["a", "hub", "b", "hub"], count: 50).flatMap { $0 }
        let report = try XCTUnwrap(NextAppPredictionEngine.evaluate(history(keys)))
        let markov = try XCTUnwrap(report.metrics.first { $0.method == .markov })
        let personalized = try XCTUnwrap(report.metrics.first { $0.method == .personalized })
        XCTAssertGreaterThan(personalized.top1, markov.top1)
        XCTAssertEqual(personalized.top1, personalized.trials)
    }
}

final class ProspectiveNextAppTests: XCTestCase {
    private let epoch = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private func event(_ key: String?, _ seconds: Int, _ trigger: ContextEvent.Trigger = .activation) -> ContextEvent {
        ContextEvent(timestamp: epoch.addingTimeInterval(Double(seconds)),
                     applicationName: key ?? "Unknown", bundleIdentifier: key, trigger: trigger)
    }

    private func training() -> [ContextEvent] {
        (0...40).map { event($0.isMultiple(of: 2) ? "a" : "b", $0 * 10) }
    }

    private func feed(_ event: ContextEvent, _ events: inout [ContextEvent],
                      _ evaluation: inout ProspectiveNextAppEvaluation, delay: TimeInterval = 0.1) {
        events.append(event)
        evaluation.observe(event, history: NextAppPredictionEngine.history(events),
                           clock: { event.timestamp.addingTimeInterval(delay) })
    }

    func testFirstObservationIssuesWithoutScoringAndUnseenCannotLeak() {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation)
        XCTAssertEqual(evaluation.report.issued, 1)
        XCTAssertEqual(evaluation.report.scored, 0)
        feed(event("never-seen", 420), &events, &evaluation)
        XCTAssertEqual(evaluation.report.scored, 1)
        XCTAssertEqual(evaluation.report.unseen, 1)
        XCTAssertTrue(evaluation.report.metrics.allSatisfy { $0.trials == 1 && $0.top3 == 0 })
        XCTAssertTrue(evaluation.report.valid)
        XCTAssertFalse(evaluation.report.summary.contains("never-seen"))
    }

    func testSuccessfulScoreUsesFrozenDistributionAndOwnAppDoesNotCount() {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation)
        feed(event("com.williampeytz.Anticipate", 415), &events, &evaluation)
        XCTAssertEqual(evaluation.report.issued, 1)
        feed(event("a", 420), &events, &evaluation)
        XCTAssertEqual(evaluation.report.scored, 1)
        XCTAssertTrue(evaluation.report.metrics.allSatisfy { $0.top1 == 1 })
        XCTAssertEqual(evaluation.report.unresolved, 1)
    }

    func testQueuedOutcomeCapturedBeforeIssuanceIsDiscarded() {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation, delay: 5)
        feed(event("a", 412), &events, &evaluation, delay: 4)
        XCTAssertEqual(evaluation.report.scored, 0)
        XCTAssertEqual(evaluation.report.discarded, 1)
        XCTAssertEqual(evaluation.report.unresolved, 1)
    }

    func testRepeatedAnchorRefreshesWithoutScoring() {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation)
        feed(event("b", 420), &events, &evaluation)
        XCTAssertEqual(evaluation.report.scored, 0)
        XCTAssertEqual(evaluation.report.discarded, 1)
        feed(event("a", 430), &events, &evaluation)
        XCTAssertEqual(evaluation.report.scored, 1)
    }

    func testBoundariesAndPauseNeverScoreAcrossSessions() {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation)
        feed(event(nil, 420), &events, &evaluation)
        feed(event("a", 430), &events, &evaluation)
        feed(event("b", 4200), &events, &evaluation)
        feed(event("a", 4210, .resume), &events, &evaluation)
        evaluation.interrupt()
        feed(event("b", 4220), &events, &evaluation)
        XCTAssertEqual(evaluation.report.scored, 0)
        XCTAssertEqual(evaluation.report.discarded, 4)
        XCTAssertTrue(evaluation.report.valid)
    }

    func testAggregateRoundTripDiscardsOrphanWithoutPersistingNames() throws {
        var events = training()
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("b", 410), &events, &evaluation)
        feed(event("private-app-identifier", 420), &events, &evaluation)
        let data = try JSONEncoder().encode(evaluation.report)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-app-identifier"))
        let restored = try JSONDecoder().decode(ProspectiveNextAppEvaluation.Report.self, from: data)
        XCTAssertTrue(restored.valid)
        let restarted = ProspectiveNextAppEvaluation(report: restored)
        XCTAssertEqual(restarted.report.scored, 1)
        XCTAssertEqual(restarted.report.discarded, 1)
        XCTAssertEqual(restarted.report.unresolved, 0)
    }

    func testColdStartDoesNotIssueOrScore() {
        var events: [ContextEvent] = []
        var evaluation = ProspectiveNextAppEvaluation()
        feed(event("a", 0), &events, &evaluation)
        feed(event("b", 10), &events, &evaluation)
        XCTAssertEqual(evaluation.report.issued, 0)
        XCTAssertEqual(evaluation.report.scored, 0)
    }
}
