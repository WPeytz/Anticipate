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
