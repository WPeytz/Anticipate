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

    enum Method: String, CaseIterable {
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

    struct Metrics: Identifiable {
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
