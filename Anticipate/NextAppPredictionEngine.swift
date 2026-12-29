import Foundation

/// Local next-distinct-app forecasting. No window content, network, or action execution.
enum NextAppPredictionEngine {
    static let minimumTraining = 20
    static let minimumTest = 10
    static let sessionGap: TimeInterval = 3600
    static let excluded = Set(["com.williampeytz.Anticipate", "com.williampeytz.Anticipate.Accessibility"])

    struct Visit: Equatable {
        let key: String
        let name: String
        let date: Date
    }

    struct Transition {
        let previous: String?
        let from: Visit
        let to: Visit
    }

    struct History {
        var transitions: [Transition] = []
        var previous: String?
        var current: Visit?
    }

    /// The store is ordered oldest to newest. Do not join monitoring sessions,
    /// unknown-app observations, or gaps exceeding one hour.
    static func history(_ events: [ContextEvent], excluding: Set<String> = NextAppPredictionEngine.excluded) -> History {
        var result = History()
        var lastDate: Date?
        for event in events {
            if event.trigger != .activation || lastDate.map({ event.timestamp < $0 }) == true {
                result.previous = nil
                result.current = nil
            }
            lastDate = event.timestamp
            guard let key = event.bundleIdentifier, !key.isEmpty else {
                result.previous = nil
                result.current = nil
                continue
            }
            if excluding.contains(key) { continue }
            let visit = Visit(key: key, name: event.applicationName, date: event.timestamp)
            if let current = result.current, visit.date.timeIntervalSince(current.date) <= sessionGap {
                if current.key != key {
                    result.transitions.append(Transition(previous: result.previous, from: current, to: visit))
                    result.previous = current.key
                }
            } else {
                result.previous = nil
            }
            result.current = visit
        }
        return result
    }

    enum Method: String, CaseIterable, Codable {
        case frequency, markov, personalized
        var label: String {
            switch self {
            case .frequency: return "Frequency baseline"
            case .markov: return "First-order Markov"
            case .personalized: return "Personalized"
            }
        }
    }

    struct Candidate: Identifiable {
        let key: String
        let name: String
        let probability: Double
        var id: String { key }
    }

    struct Forecast {
        let from: String
        let trainingCount: Int
        let candidates: [Candidate]
    }

    private struct Pair: Hashable { let previous: String; let current: String }
    private struct TimeContext: Hashable { let current: String; let bucket: Int }
    private typealias Counts = [String: Int]

    private struct Model {
        var global: Counts = [:]
        var byCurrent: [String: Counts] = [:]
        var byPair: [Pair: Counts] = [:]
        var byTime: [TimeContext: Counts] = [:]
        var names: [String: String] = [:]
        var calendar: Calendar

        func bucket(_ date: Date) -> Int {
            let hour = calendar.component(.hour, from: date)
            return hour / 6 + (calendar.isDateInWeekend(date) ? 4 : 0)
        }

        mutating func learn(_ t: Transition) {
            let target = t.to.key
            names[target] = t.to.name
            global[target, default: 0] += 1
            byCurrent[t.from.key, default: [:]][target, default: 0] += 1
            if let previous = t.previous {
                byPair[Pair(previous: previous, current: t.from.key), default: [:]][target, default: 0] += 1
            }
            byTime[TimeContext(current: t.from.key, bucket: bucket(t.from.date)), default: [:]][target, default: 0] += 1
        }

        func distribution(_ counts: Counts, excluding key: String) -> [String: Double] {
            let total = counts.reduce(0) { $0 + ($1.key == key ? 0 : $1.value) }
            guard total > 0 else { return [:] }
            var result: [String: Double] = [:]
            for (app, count) in counts where app != key {
                result[app] = Double(count) / Double(total)
            }
            return result
        }

        /// Shrink sparse conditional counts towards the broader distribution.
        func blend(_ counts: Counts, from: String, backoff: [String: Double], strength: Double) -> [String: Double] {
            let total = counts.reduce(0) { $0 + ($1.key == from ? 0 : $1.value) }
            guard total > 0 else { return backoff }
            let local = distribution(counts, excluding: from)
            guard !backoff.isEmpty else { return local }
            let weight = Double(total) / (Double(total) + strength)
            var result = backoff.mapValues { $0 * (1 - weight) }
            for (app, probability) in local { result[app, default: 0] += weight * probability }
            return result
        }

        func predict(from: Visit, previous: String?, method: Method) -> [Candidate] {
            let globalDistribution = distribution(global, excluding: from.key)
            let firstOrder = byCurrent[from.key] ?? [:]
            var probabilities = globalDistribution
            if method == .markov {
                let conditional = distribution(firstOrder, excluding: from.key)
                if !conditional.isEmpty { probabilities = conditional }
            } else if method == .personalized {
                probabilities = blend(firstOrder, from: from.key, backoff: probabilities, strength: 5)
                let time = byTime[TimeContext(current: from.key, bucket: bucket(from.date))] ?? [:]
                probabilities = blend(time, from: from.key, backoff: probabilities, strength: 8)
                if let previous {
                    probabilities = blend(byPair[Pair(previous: previous, current: from.key)] ?? [:],
                                          from: from.key, backoff: probabilities, strength: 5)
                }
            }
            return probabilities.map { Candidate(key: $0.key, name: names[$0.key] ?? $0.key, probability: $0.value) }
                .sorted { $0.probability == $1.probability ? $0.key < $1.key : $0.probability > $1.probability }
        }
    }

    static func forecast(_ history: History, now: Date = Date(), calendar: Calendar = .current) -> Forecast? {
        guard history.transitions.count >= minimumTraining, let current = history.current,
              now >= current.date, now.timeIntervalSince(current.date) <= sessionGap else { return nil }
        var model = Model(calendar: calendar)
        for transition in history.transitions { model.learn(transition) }
        let candidates = model.predict(from: current, previous: history.previous, method: .personalized)
        guard !candidates.isEmpty else { return nil }
        return Forecast(from: current.name, trainingCount: history.transitions.count, candidates: candidates)
    }

    struct MethodForecast {
        let method: Method
        let candidates: [Candidate]
    }

    /// Build all three distributions from exactly the same history snapshot.
    static func forecasts(_ history: History, now: Date, calendar: Calendar = .current) -> [MethodForecast]? {
        guard history.transitions.count >= minimumTraining, let current = history.current,
              now >= current.date, now.timeIntervalSince(current.date) <= sessionGap else { return nil }
        var model = Model(calendar: calendar)
        for transition in history.transitions { model.learn(transition) }
        return Method.allCases.map {
            MethodForecast(method: $0, candidates: model.predict(from: current, previous: history.previous, method: $0))
        }
    }

    struct Metrics: Identifiable, Codable, Equatable {
        let method: Method
        var trials = 0
        var top1 = 0
        var top3 = 0
        var reciprocalRankSum = 0.0
        var brierSum = 0.0
        var abstentions = 0
        var id: String { method.rawValue }
        var accuracy: Double { trials == 0 ? 0 : Double(top1) / Double(trials) }
        var top3Accuracy: Double { trials == 0 ? 0 : Double(top3) / Double(trials) }
        var mrr: Double { trials == 0 ? 0 : reciprocalRankSum / Double(trials) }
        var brier: Double { trials == 0 ? 0 : brierSum / Double(trials) }

        mutating func score(_ candidates: [Candidate], actual: String) {
            trials += 1
            if candidates.isEmpty { abstentions += 1 }
            if let rank = candidates.firstIndex(where: { $0.key == actual }) {
                if rank == 0 { top1 += 1 }
                if rank < 3 { top3 += 1 }
                reciprocalRankSum += 1 / Double(rank + 1)
            }
            let p = candidates.first(where: { $0.key == actual })?.probability ?? 0
            brierSum += 1 - 2 * p + candidates.reduce(0) { $0 + $1.probability * $1.probability }
        }
    }

    struct Report {
        let training: Int
        let test: Int
        let unseen: Int
        let metrics: [Metrics]
        var summary: String {
            let header = "Next-app prediction | expanding-window replay (70/30 chronological split)\nInitial training: \(training); test: \(test); unseen destinations: \(unseen)"
            let rows = metrics.map { m in
                "\(m.method.label): top-1 \(m.top1)/\(m.trials) (\(String(format: "%.1f%%", m.accuracy * 100))), top-3 \(m.top3)/\(m.trials) (\(String(format: "%.1f%%", m.top3Accuracy * 100))), MRR \(String(format: "%.3f", m.mrr)), Brier \(String(format: "%.3f", m.brier)), abstentions \(m.abstentions)"
            }
            return ([header] + rows).joined(separator: "\n")
        }
    }

    /// Score every held-out transition before learning its destination.
    /// No random split, future vocabulary, or adaptation from future outcomes.
    static func evaluate(_ history: History, calendar: Calendar = .current) -> Report? {
        let transitions = history.transitions
        let split = Int(Double(transitions.count) * 0.7)
        guard split >= minimumTraining, transitions.count - split >= minimumTest else { return nil }
        var model = Model(calendar: calendar)
        for transition in transitions.prefix(split) { model.learn(transition) }
        var metrics = Method.allCases.map { Metrics(method: $0) }
        var unseen = 0
        for transition in transitions.dropFirst(split) {
            if model.global[transition.to.key] == nil { unseen += 1 }
            for index in metrics.indices {
                let candidates = model.predict(from: transition.from, previous: transition.previous, method: metrics[index].method)
                metrics[index].score(candidates, actual: transition.to.key)
            }
            model.learn(transition)
        }
        return Report(training: split, test: transitions.count - split, unseen: unseen, metrics: metrics)
    }
}

/// Prospective protocol v1. Only aggregate counters survive a process restart.
/// Pending distributions are frozen in memory, never encoded or reconstructed from outcomes.
struct ProspectiveNextAppEvaluation {
    struct Report: Codable, Equatable {
        var protocolVersion = 1
        var issued = 0
        var discarded = 0
        var unseen = 0
        var metrics = NextAppPredictionEngine.Method.allCases.map { NextAppPredictionEngine.Metrics(method: $0) }
        var scored: Int { metrics.first?.trials ?? 0 }
        var unresolved: Int { issued - scored - discarded }

        var valid: Bool {
            protocolVersion == 1 && issued >= 0 && issued < Int.max / 2 &&
            discarded >= 0 && discarded <= issued && scored >= 0 && scored <= issued - discarded &&
            unresolved <= 1 && unseen >= 0 && unseen <= scored &&
            metrics.map(\.method) == NextAppPredictionEngine.Method.allCases &&
            metrics.allSatisfy {
                $0.trials == scored && $0.top1 >= 0 && $0.top1 <= $0.top3 &&
                $0.top3 <= scored && $0.abstentions >= 0 && $0.abstentions <= scored &&
                $0.reciprocalRankSum.isFinite && $0.reciprocalRankSum >= 0 &&
                $0.brierSum.isFinite && $0.brierSum >= -1e-8
            }
        }

        var summary: String {
            let header = "Next-app prediction | prospective protocol v1\nIssued: \(issued); scored: \(scored); discarded: \(discarded); pending: \(unresolved); unseen destinations: \(unseen)"
            let rows = metrics.map { m in
                "\(m.method.label): top-1 \(m.top1)/\(m.trials) (\(String(format: "%.1f%%", m.accuracy * 100))), top-3 \(m.top3)/\(m.trials) (\(String(format: "%.1f%%", m.top3Accuracy * 100))), MRR \(String(format: "%.3f", m.mrr)), Brier \(String(format: "%.3f", m.brier)), abstentions \(m.abstentions)"
            }
            return ([header] + rows).joined(separator: "\n")
        }
    }

    private struct Pending {
        let anchor: NextAppPredictionEngine.Visit
        let issuedAt: Date
        let forecasts: [NextAppPredictionEngine.MethodForecast]
    }

    private(set) var report: Report
    private var pending: Pending?
    private var lastTimestamp: Date?

    init(report: Report = Report()) {
        self.report = report
        // A prior process cannot supply its frozen prediction. Never score it retroactively.
        if self.report.valid { self.report.discarded += self.report.unresolved }
    }

    mutating func interrupt() {
        discardPending()
        lastTimestamp = nil
    }

    private mutating func discardPending() {
        if pending != nil { report.discarded += 1 }
        pending = nil
    }

    /// Called once per observed event, synchronously, before any UI refresh.
    /// The new history includes this observation only; scoring uses solely a previously frozen forecast.
    mutating func observe(_ event: ContextEvent, history: NextAppPredictionEngine.History,
                          excluding: Set<String> = NextAppPredictionEngine.excluded,
                          calendar: Calendar = .current, clock: () -> Date = { Date() }) {
        let backwards = lastTimestamp.map { event.timestamp < $0 } ?? false
        lastTimestamp = event.timestamp
        if backwards || event.trigger != .activation { discardPending() }
        guard let key = event.bundleIdentifier, !key.isEmpty else {
            discardPending()
            return
        }
        if let prediction = pending,
           event.timestamp.timeIntervalSince(prediction.anchor.date) > NextAppPredictionEngine.sessionGap {
            discardPending()
        }
        // Opening Anticipate for inspection must not become an outcome or replace a forecast.
        guard !excluding.contains(key) else { return }

        if let prediction = pending {
            if key != prediction.anchor.key && event.timestamp > prediction.issuedAt {
                if prediction.forecasts.first(where: { $0.method == .frequency })?
                    .candidates.contains(where: { $0.key == key }) != true { report.unseen += 1 }
                for index in report.metrics.indices {
                    let method = report.metrics[index].method
                    let candidates = prediction.forecasts.first { $0.method == method }?.candidates ?? []
                    report.metrics[index].score(candidates, actual: key)
                }
                pending = nil
            } else {
                // A repeat refreshes the anchor; a queued/late notification is not a prospective outcome.
                discardPending()
            }
        }

        guard let anchor = history.current, anchor.key == key, anchor.date == event.timestamp,
              let forecasts = NextAppPredictionEngine.forecasts(history, now: clock(), calendar: calendar) else { return }
        let issuedAt = clock() // after model computation, not the event's earlier capture time
        guard issuedAt >= event.timestamp,
              issuedAt.timeIntervalSince(event.timestamp) <= NextAppPredictionEngine.sessionGap else { return }
        pending = Pending(anchor: anchor, issuedAt: issuedAt, forecasts: forecasts)
        report.issued += 1
    }
}
