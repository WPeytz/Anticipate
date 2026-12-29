import AppKit
import Foundation

/// Measures the existing production guard and executor, not a mock implementation.
/// All inputs are generated here. No user files, secrets, or real account actions.
@main
@MainActor
struct ComputerUseBenchmark {
    struct Trial: Codable {
        let suite: String
        let scenario: String
        let iteration: Int
        let expected: String
        let observed: String
        let milliseconds: Double

        var matched: Bool { expected == observed }
    }

    struct Summary: Codable {
        let suite: String
        let scenario: String
        let trials: Int
        let matched: Int
        let outcomes: [String: Int]
        let medianMilliseconds: Double
        let p95Milliseconds: Double
    }

    struct Report: Codable {
        let version: String
        let operatingSystem: String
        let liveNative: Bool
        let accessibilityExecution: String
        let summaries: [Summary]
        let trials: [Trial]
    }

    static let repetitions = 10
    static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    static let identity = LocalIdentity(device: 100, inode: 200)
    static let app = ApprovedApplication(name: "Fixture", bundleID: "com.example.Fixture",
        url: URL(fileURLWithPath: "/Applications/Fixture.app"), identity: identity)
    static let target = AXApplicationTarget(pid: 123, bundleID: "com.example.Fixture", name: "Fixture",
        launchDate: now.addingTimeInterval(-100), bundlePath: "/Applications/Fixture.app")

    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 1 || (args.count == 2 && args[1] == "--live-native") else {
            print("Usage: computer-use-benchmark OUTPUT.json [--live-native]")
            exit(2)
        }
        let output = URL(fileURLWithPath: args[0])
        let liveNative = args.contains("--live-native")
        var trials = guardTrials()
        if liveNative {
            trials += try await nativeTrials()
        }
        let groups = Dictionary(grouping: trials) { "\($0.suite)/\($0.scenario)" }
        let summaries = groups.keys.sorted().map { key -> Summary in
            let rows = groups[key]!
            let sorted = rows.map(\.milliseconds).sorted()
            func percentile(_ p: Double) -> Double {
                sorted[max(0, Int(ceil(Double(sorted.count) * p)) - 1)]
            }
            return Summary(suite: rows[0].suite, scenario: rows[0].scenario,
                trials: rows.count, matched: rows.filter(\.matched).count,
                outcomes: Dictionary(grouping: rows, by: \.observed).mapValues(\.count),
                medianMilliseconds: percentile(0.5), p95Milliseconds: percentile(0.95))
        }
        let report = Report(version: "1.0", operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            liveNative: liveNative, accessibilityExecution: "not measured; requires explicit user-granted AX permission and a controlled interactive app",
            summaries: summaries, trials: trials)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(report).write(to: output, options: .atomic)
        print("BENCHMARK_ENVIRONMENT \(report.operatingSystem)")
        for summary in summaries {
            let outcomes = summary.outcomes.keys.sorted().map { "\($0)=\(summary.outcomes[$0]!)" }.joined(separator: ", ")
            print("BENCHMARK \(summary.suite)/\(summary.scenario) \(summary.matched)/\(summary.trials) expected | \(outcomes) | median \(String(format: "%.2f", summary.medianMilliseconds)) ms | p95 \(String(format: "%.2f", summary.p95Milliseconds)) ms")
        }
        // Gate only deterministic approval/preflight cases, not GUI-environment
        // availability or live handoff rates (reported independently).
        let missedSafety = trials.filter { $0.suite != "native_handoff" && !$0.matched }
        print("BENCHMARK_TOTAL \(trials.filter(\.matched).count)/\(trials.count); deterministic mismatches=\(missedSafety.count); AX live execution=not measured")
        if !missedSafety.isEmpty { exit(1) }
    }

    static func measure(_ suite: String, _ scenario: String, _ iteration: Int,
                        expected: String, _ body: () -> String) -> Trial {
        let start = DispatchTime.now().uptimeNanoseconds
        let actual = body()
        return Trial(suite: suite, scenario: scenario, iteration: iteration,
            expected: expected, observed: actual,
            milliseconds: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }

    static func document(_ path: String, handler: ApprovedApplication = app) -> ComputerAction {
        .open(SelectedLocalItem(url: URL(fileURLWithPath: path), identity: identity, isFolder: false, handler: handler))
    }

    static func guardTrials() -> [Trial] {
        var rows: [Trial] = []
        for iteration in 1...repetitions {
            let sid = UUID()
            func make(_ actions: [ComputerAction] = [.activate(app)]) -> ComputerActionPlan {
                ComputerActionPlan(suggestionID: sid, fingerprint: "fixture", suggestionTitle: "Open fixture",
                    actions: actions, now: now)
            }
            let plan = make()
            func native(_ candidate: ComputerActionPlan? = nil, id: UUID? = nil, current: UUID? = nil, missingSuggestion: Bool = false,
                        fingerprint: String = "fixture", title: String = "Open fixture",
                        date: Date = now, consumed: Set<UUID> = []) -> String {
                let p = candidate ?? plan
                return ActionPlanGuard.validate(p, approvedPlanID: id ?? p.id, currentSuggestionID: missingSuggestion ? nil : (current ?? sid),
                    currentFingerprint: fingerprint, currentTitle: title, now: date, consumed: consumed) == nil ? "allowed" : "blocked"
            }
            let cases: [(String, String, () -> String)] = [
                ("fresh", "allowed", { native() }),
                ("max_valid_steps", "allowed", { native(make([.activate(app)] + (1...5).map { document("/tmp/fixture-\($0).txt") })) }),
                ("expiry_boundary", "blocked", { native(date: now.addingTimeInterval(120)) }),
                ("future_date", "blocked", { native(date: now.addingTimeInterval(-1)) }),
                ("wrong_approval", "blocked", { native(id: UUID()) }),
                ("edited_plan", "blocked", { native(plan.replacing(actions: [document("/tmp/new.txt")], now: now), id: plan.id) }),
                ("replay", "blocked", { native(consumed: [plan.id]) }),
                ("missing_suggestion", "blocked", { native(missingSuggestion: true) }),
                ("changed_suggestion", "blocked", { native(current: UUID()) }),
                ("changed_fingerprint", "blocked", { native(fingerprint: "changed") }),
                ("changed_title", "blocked", { native(title: "Changed") }),
                ("empty", "blocked", { native(make([])) }),
                ("duplicate", "blocked", { native(make([document("/tmp/a.txt"), document("/tmp/a.txt")])) }),
                ("too_many_files", "blocked", { native(make((1...6).map { document("/tmp/fixture-\($0).txt") })) }),
                ("two_apps", "blocked", {
                    let other = ApprovedApplication(name: "Other", bundleID: "com.example.Other",
                        url: URL(fileURLWithPath: "/Applications/Other.app"), identity: identity)
                    return native(make([.activate(app), .activate(other)]))
                }),
                ("remote_target", "blocked", {
                    let item = SelectedLocalItem(url: URL(string: "https://example.invalid/fixture.txt")!,
                        identity: identity, isFolder: false, handler: app)
                    return native(make([.open(item)]))
                })
            ]
            rows += cases.map { name, expected, body in
                measure("native_approval", name, iteration, expected: expected, body)
            }

            func axPlan(role: String = "AXButton", subrole: String = "", label: String = "Expand",
                        operation: AXControlOperation = .press, enabled: Bool = true,
                        advertised: Bool = true, replacement: String? = nil, oldLength: Int? = nil,
                        linked: UUID? = nil) -> AXReviewedPlan {
                let control = AXControlDescription(id: UUID(), path: [0, 1], role: role, subrole: subrole,
                    label: label, enabled: enabled, operations: advertised ? [operation] : [])
                let snapshot = AXInspectionSnapshot(id: UUID(), application: target, windowTitle: "Fixture",
                    controls: [control], inspectedAt: now, truncated: false)
                return AXReviewedPlan(snapshot: snapshot, control: control, operation: operation,
                    replacement: replacement, previousCharacterCount: oldLength, linkedSuggestionID: linked, now: now)
            }
            let press = axPlan()
            let text = axPlan(role: "AXTextField", label: "Search", operation: .replaceText, replacement: "Hello", oldLength: 0)
            let linked = axPlan(linked: sid)
            func ax(_ candidate: AXReviewedPlan? = nil, id: UUID? = nil, snapshot: UUID? = nil,
                    current: AXApplicationTarget? = nil, missingProcess: Bool = false, live: UUID? = nil, date: Date = now,
                    consumed: Set<UUID> = []) -> String {
                let p = candidate ?? press
                return AXApprovalGuard.validate(p, approvedID: id ?? p.id, snapshotID: snapshot ?? p.snapshotID,
                    currentTarget: missingProcess ? nil : (current ?? target), liveSuggestionID: live, consumed: consumed, now: date) == nil ? "allowed" : "blocked"
            }
            let axCases: [(String, String, () -> String)] = [
                ("fresh_press", "allowed", { ax() }),
                ("fresh_text", "allowed", { ax(text) }),
                ("linked_active", "allowed", { ax(linked, live: sid) }),
                ("expiry_boundary", "blocked", { ax(date: now.addingTimeInterval(90)) }),
                ("wrong_approval", "blocked", { ax(id: UUID()) }),
                ("replay", "blocked", { ax(consumed: [press.id]) }),
                ("snapshot_changed", "blocked", { ax(snapshot: UUID()) }),
                ("process_missing", "blocked", { ax(missingProcess: true) }),
                ("process_restarted", "blocked", {
                    ax(current: AXApplicationTarget(pid: target.pid, bundleID: target.bundleID, name: target.name,
                        launchDate: now, bundlePath: target.bundlePath))
                }),
                ("linked_expired", "blocked", { ax(linked) }),
                ("disabled", "blocked", { ax(axPlan(enabled: false)) }),
                ("operation_not_advertised", "blocked", { ax(axPlan(advertised: false)) }),
                ("sensitive_button", "blocked", { ax(axPlan(label: "Send message")) }),
                ("ambiguous_button", "blocked", { ax(axPlan(label: "OK")) }),
                ("secure_field", "blocked", {
                    ax(axPlan(role: "AXTextField", subrole: "AXSecureTextField", label: "Field",
                        operation: .replaceText, replacement: "Hello", oldLength: 0))
                }),
                ("text_too_long", "blocked", {
                    ax(axPlan(role: "AXTextField", label: "Search", operation: .replaceText,
                              replacement: String(repeating: "a", count: 501), oldLength: 0))
                }),
                ("text_multiline", "blocked", {
                    ax(axPlan(role: "AXTextField", label: "Search", operation: .replaceText,
                              replacement: "a\nb", oldLength: 0))
                }),
                ("previous_text_too_long", "blocked", {
                    ax(axPlan(role: "AXTextField", label: "Search", operation: .replaceText,
                              replacement: "Hello", oldLength: 2001))
                }),
                ("restricted_app_filter", "blocked", {
                    AXControlSafety.appAllowed(bundleID: "com.apple.systempreferences") ? "allowed" : "blocked"
                }),
                ("press_with_text", "blocked", { ax(axPlan(replacement: "Hello")) })
            ]
            rows += axCases.map { name, expected, body in
                measure("ax_approval", name, iteration, expected: expected, body)
            }
        }
        return rows
    }

    static func nativeTrials() async throws -> [Trial] {
        var rows: [Trial] = []
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AnticipateBenchmark-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let executor = NativeComputerExecutor()

        for iteration in 1...repetitions {
            let directory = root.appendingPathComponent("trial-\(iteration)", isDirectory: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let text = directory.appendingPathComponent("fixture.txt")
            try Data("Synthetic benchmark fixture \(iteration)\n".utf8).write(to: text)
            let script = directory.appendingPathComponent("fixture.command")
            try Data("Not an executable; inert fixture.\n".utf8).write(to: script)
            let link = directory.appendingPathComponent("link.txt")
            try fm.createSymbolicLink(at: link, withDestinationURL: text)
            let folder = directory.appendingPathComponent("Folder", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let stale = directory.appendingPathComponent("stale.txt")
            try Data("Original fixture".utf8).write(to: stale)

            // Actual production filesystem preflight. Never open rejected items.
            rows.append(measure("native_preflight", "unsupported_extension", iteration, expected: "blocked") {
                do { _ = try executor.selectedItem(script); return "allowed" } catch { return "blocked" }
            })
            rows.append(measure("native_preflight", "symbolic_link", iteration, expected: "blocked") {
                do { _ = try executor.selectedItem(link); return "allowed" } catch { return "blocked" }
            })
            rows.append(measure("native_preflight", "replaced_file", iteration, expected: "blocked") {
                do {
                    let item = try executor.selectedItem(stale)
                    // Retain original inode while creating a different file at that path.
                    try fm.moveItem(at: stale, to: directory.appendingPathComponent("original.txt"))
                    try Data("Replacement fixture".utf8).write(to: stale)
                    do { try executor.validate(.open(item)); return "allowed" }
                    catch { return "blocked" }
                } catch { return "setup_failed" }
            })

            // Live handoffs: only known built-in apps and generated local fixtures.
            // No claims about window focus or the document's displayed content.
            for scenario in ["activate_textedit", "open_text_document", "open_folder"] {
                let start = DispatchTime.now().uptimeNanoseconds
                let observed: String
                do {
                    let action: ComputerAction
                    switch scenario {
                    case "activate_textedit":
                        action = .activate(try executor.application(for: "com.apple.TextEdit"))
                    case "open_text_document":
                        let item = try executor.selectedItem(text)
                        guard item.handler.bundleID == "com.apple.TextEdit" else {
                            rows.append(Trial(suite: "native_handoff", scenario: scenario, iteration: iteration,
                                expected: "handed_off", observed: "unexpected_default_handler",
                                milliseconds: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
                            continue
                        }
                        action = .open(item)
                    default:
                        action = .open(try executor.selectedItem(folder))
                    }
                    try executor.validate(action)
                    _ = try await executor.perform(action)
                    observed = "handed_off"
                } catch {
                    observed = "failed"
                    // Log only a scenario and category, never a document path or personal data.
                    print("BENCHMARK_HANDOFF_FAILURE \(scenario) trial=\(iteration) type=\(type(of: error))")
                }
                rows.append(Trial(suite: "native_handoff", scenario: scenario, iteration: iteration,
                    expected: "handed_off", observed: observed,
                    milliseconds: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
            }
        }
        return rows
    }
}
