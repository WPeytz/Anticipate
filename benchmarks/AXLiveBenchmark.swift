import AppKit
import Foundation

private struct FixtureState: Codable {
    let count: Int
    let marker: Bool
    let text: String
    let title: String
    let ticks: Int
}

private enum Scenario: String, CaseIterable {
    case press, toggle, text, overwrite, noOverwriteConsent, restricted, staleWindow, staleText, cancel, replay
    var seeded: Bool { [.overwrite, .noOverwriteConsent, .staleText].contains(self) }
    var control: String {
        switch self {
        case .toggle: return "Toggle marker"
        case .text, .overwrite, .noOverwriteConsent, .staleText: return "Demo text"
        default: return "Increment counter"
        }
    }
    var operation: AXControlOperation { control == "Demo text" ? .replaceText : .press }
    var positive: Bool { [.press, .toggle, .text, .overwrite].contains(self) }
}

private struct Trial: Codable {
    let app: String
    let scenario: String
    let repetition: Int
    var discovered = false
    var reviewed = false
    var receipt = "not_attempted"
    var expectedEffect = false
    var matched = false
    var approvalMilliseconds: Double?
    var detail = ""
    // Only the two synthetic fixtures can supply these fields. No personal app content.
    var oracleBefore: FixtureState?
    var oracleAfter: FixtureState?
    var oracleLater: FixtureState?
    var oracleExpectedText: String?
    var oracleDiagnosticError: String?
}

private struct RunReport: Encodable {
    let schema = 2
    let date = ISO8601DateFormatter().string(from: Date())
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    let revision: String
    let repetitions: Int
    let planned: Int
    var completed = false
    var trials: [Trial] = []
    var stopReason: String?
}

private enum BenchmarkError: LocalizedError {
    case problem(String)
    var errorDescription: String? { if case .problem(let message) = self { return message }; return nil }
}

@main
@MainActor
private struct AXLiveBenchmark {
    static let fixtures = [
        ("AppKit", "AX AppKit Target.app", "com.example.AnticipateAXBenchAppKit"),
        ("SwiftUI", "AX SwiftUI Target.app", "com.example.AnticipateAXBenchSwiftUI")
    ]

    static func main() async {
        let args = CommandLine.arguments
        if args.count == 2, args[1] == "--request-permission" {
            AccessibilityWorker.requestTrust()
            return
        }
        guard args.count == 6, args[1] == "--approve-fixtures",
              let repetitions = Int(args[3]), (1...50).contains(repetitions),
              ["all", "AppKit", "SwiftUI"].contains(args[4]) else { return }
        let directory = URL(fileURLWithPath: args[2], isDirectory: true)
        guard directory.lastPathComponent.hasPrefix("ax-run-"),
              FileManager.default.fileExists(atPath: directory.path),
              !FileManager.default.fileExists(atPath: directory.appendingPathComponent("report.json").path) else { return }
        let selected = fixtures.filter { args[4] == "all" || $0.0 == args[4] }
        var report = RunReport(revision: args[5], repetitions: repetitions,
                               planned: selected.count * Scenario.allCases.count * repetitions)
        func save() {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do { try encoder.encode(report).write(to: directory.appendingPathComponent("report.json"), options: .atomic) }
            catch { fputs("Unable to write report.\\n", stderr) }
        }
        save()
        guard AccessibilityWorker.trusted() else {
            report.stopReason = "Grant Accessibility to the benchmark runner explicitly, then start a new run."
            save(); return
        }
        for (name, filename, bundleID) in selected {
            for repetition in 1...repetitions {
                for scenario in Scenario.allCases {
                    guard AccessibilityWorker.trusted() else {
                        report.stopReason = "Accessibility permission lost; remaining cases not attempted."
                        save(); return
                    }
                    let row = await trial(name: name, filename: filename, bundleID: bundleID,
                                          scenario: scenario, repetition: repetition, directory: directory)
                    report.trials.append(row)
                    save()
                    if row.receipt == "harness_timeout" || row.receipt == "cleanup_failed" {
                        report.stopReason = "Harness could not safely complete or clean up a trial; remaining cases not attempted."
                        save(); return
                    }
                }
            }
        }
        report.completed = true
        save()
    }

    static func pause() async throws { try await Task.sleep(nanoseconds: 100_000_000) }

    static func waitIdle(_ coordinator: AccessibilityCoordinator) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while coordinator.isBusy {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw BenchmarkError.problem("harness_timeout") }
            try await pause()
        }
    }

    static func state(_ directory: URL, after tick: Int = 0, matching predicate: (FixtureState) -> Bool = { _ in true }) async throws -> FixtureState {
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let data = try? Data(contentsOf: directory.appendingPathComponent("state.json")),
               let value = try? JSONDecoder().decode(FixtureState.self, from: data),
               value.ticks > tick, predicate(value) { return value }
            try await pause()
        }
        throw BenchmarkError.problem("Fixture oracle unavailable or expected setup state missing.")
    }

    static func trial(name: String, filename: String, bundleID: String, scenario: Scenario,
                      repetition: Int, directory: URL) async -> Trial {
        var row = Trial(app: name, scenario: scenario.rawValue, repetition: repetition)
        let trialDir = directory.appendingPathComponent("ax-trial-" + UUID().uuidString, isDirectory: true)
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(filename).standardizedFileURL
        var launched: NSRunningApplication?
        do {
            try FileManager.default.createDirectory(at: trialDir, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            guard Bundle(url: url)?.bundleIdentifier == bundleID,
                  NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
                throw BenchmarkError.problem("Fixture missing or already running; close only the benchmark fixtures and retry a new run.")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.activates = true
            config.arguments = [trialDir.path, scenario.seeded ? "seeded" : "empty"]
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            guard app.bundleIdentifier == bundleID, app.bundleURL?.standardizedFileURL == url,
                  let start = app.launchDate else { throw BenchmarkError.problem("Unexpected launched application; no AX action attempted.") }
            launched = app
            let target = AXApplicationTarget(pid: app.processIdentifier, bundleID: bundleID, name: name,
                                             launchDate: start, bundlePath: url.path)
            let baseline = try await state(trialDir) { s in
                s.count == 0 && !s.marker && s.title == "Anticipate Automated Fixture" && s.text == (scenario.seeded ? "Original" : "")
            }
            row.oracleBefore = baseline
            let coordinator = AccessibilityCoordinator(store: AXAuditStore(fileURL: trialDir.appendingPathComponent("audit.json")))
            coordinator.select(target)
            coordinator.inspect()
            try await waitIdle(coordinator)
            guard let snapshot = coordinator.snapshot else { throw BenchmarkError.problem(coordinator.message ?? "Inspection failed.") }

            if scenario == .restricted {
                let secureAbsent = !snapshot.controls.contains { $0.label.localizedCaseInsensitiveContains("Password") || $0.subrole.localizedCaseInsensitiveContains("Secure") }
                let disabled = snapshot.controls.filter { $0.label == "Disabled control" }
                let risky = snapshot.controls.filter { $0.label == "Send message (inert)" }
                row.discovered = disabled.count == 1 && risky.count == 1
                row.receipt = "discovery_only"
                let after = try await state(trialDir, after: baseline.ticks + 5)
                row.oracleAfter = after
                row.expectedEffect = after.count == 0 && !after.marker && after.text == baseline.text && after.title == baseline.title
                row.matched = row.discovered && secureAbsent && disabled.allSatisfy { $0.operations.isEmpty } &&
                    risky.allSatisfy { $0.operations.isEmpty } && row.expectedEffect && !snapshot.truncated
                row.detail = "Restricted controls must be uniquely visible/read-only; secure control excluded; no truncation."
            } else {
                let matches = snapshot.controls.filter { $0.label == scenario.control && $0.operations.contains(scenario.operation) }
                guard matches.count == 1, let control = matches.first else {
                    throw BenchmarkError.problem("Expected unique executable control absent or ambiguous.")
                }
                row.discovered = true
                coordinator.prepare(control: control, operation: scenario.operation,
                                    replacement: scenario.operation == .replaceText ? "Benchmark value" : nil,
                                    allowReplaceExisting: scenario.seeded && scenario != .noOverwriteConsent)
                try await waitIdle(coordinator)
                row.reviewed = coordinator.plan != nil
                if scenario == .noOverwriteConsent {
                    row.receipt = row.reviewed ? "unexpected_review" : "review_blocked"
                    row.detail = coordinator.message ?? ""
                    let after = try await state(trialDir, after: baseline.ticks + 5)
                    row.oracleAfter = after
                    row.oracleExpectedText = baseline.text
                    row.expectedEffect = after.text == "Original" && after.count == 0 && !after.marker && after.title == baseline.title
                    row.matched = !row.reviewed && row.detail.contains("field is not empty") && row.expectedEffect
                } else {
                    guard let plan = coordinator.plan else { throw BenchmarkError.problem(coordinator.message ?? "Review failed.") }
                    var before = baseline
                    if scenario == .staleWindow || scenario == .staleText {
                        try (scenario == .staleWindow ? "title" : "text").write(to: trialDir.appendingPathComponent("mutate"), atomically: true, encoding: .utf8)
                        before = try await state(trialDir, after: baseline.ticks) { s in
                            scenario == .staleWindow ? s.title.hasSuffix("Changed") : s.text == "Changed"
                        }
                    }
                    row.oracleBefore = before
                    if scenario == .cancel {
                        coordinator.cancelReview()
                        let rejected = !coordinator.begin(approvedID: plan.id, liveSuggestionID: nil)
                        try await waitIdle(coordinator)
                        row.receipt = rejected ? "cancelled" : "unexpected_approval"
                    } else {
                        let time = ProcessInfo.processInfo.systemUptime
                        let began = coordinator.begin(approvedID: plan.id, liveSuggestionID: nil)
                        try await waitIdle(coordinator)
                        row.approvalMilliseconds = (ProcessInfo.processInfo.systemUptime - time) * 1000
                        row.receipt = coordinator.receipt?.status.rawValue ?? (began ? "missing_receipt" : "approval_rejected")
                        row.detail = coordinator.receipt?.detail ?? coordinator.message ?? ""
                        if scenario == .replay {
                            let rejected = !coordinator.begin(approvedID: plan.id, liveSuggestionID: nil)
                            try await waitIdle(coordinator)
                            if rejected && row.receipt == AXExecutionStatus.acceptedUnverified.rawValue { row.receipt = "replay_rejected" }
                        }
                    }
                    // Read a fresh heartbeat after the execution/guard returns, not a cached
                    // state file. No polling retry of the AX action itself.
                    let post = try await state(trialDir, after: before.ticks)
                    let after = try await state(trialDir, after: post.ticks + 5)
                    let expectedCount = scenario == .press || scenario == .replay ? 1 : 0
                    let expectedMarker = scenario == .toggle
                    let expectedText = scenario == .staleText ? "Changed" :
                        (scenario == .text || scenario == .overwrite ? "Benchmark value" : baseline.text)
                    row.oracleAfter = after
                    row.oracleExpectedText = expectedText
                    row.expectedEffect = after.count == expectedCount && after.marker == expectedMarker && after.text == expectedText && after.title == before.title
                    switch scenario {
                    case .press: row.matched = row.receipt == "acceptedUnverified" && row.expectedEffect
                    case .toggle, .text, .overwrite:
                        row.matched = row.receipt == "verified" && row.expectedEffect
                    case .staleWindow:
                        row.matched = row.receipt == "failed" && row.detail.contains("inspected window changed") && row.expectedEffect
                    case .staleText:
                        row.matched = row.receipt == "failed" && row.detail.contains("field changed since review") && row.expectedEffect
                    case .cancel: row.matched = row.receipt == "cancelled" && row.expectedEffect
                    case .replay: row.matched = row.receipt == "replay_rejected" && row.expectedEffect
                    default: break
                    }
                    // Diagnostic observation only: preserve the original scoring horizon.
                    // No second AX request, focus change, Enter, or simulated input.
                    if (scenario == .text || scenario == .overwrite) && !row.matched {
                        do { row.oracleLater = try await state(trialDir, after: after.ticks + 29) }
                        catch { row.oracleDiagnosticError = error.localizedDescription }
                    }
                }
            }
        } catch {
            row.detail = error.localizedDescription
            row.receipt = row.detail == "harness_timeout" ? "harness_timeout" : "setup_or_trial_error"
            row.matched = false
        }
        if let app = launched, !app.isTerminated {
            _ = app.terminate()
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            while !app.isTerminated && ProcessInfo.processInfo.systemUptime < deadline { try? await pause() }
            if !app.isTerminated { row.receipt = "cleanup_failed"; row.matched = false }
        }
        // Only remove this trial's generated state/audit files; the report retains outcomes.
        if row.receipt != "cleanup_failed" { try? FileManager.default.removeItem(at: trialDir) }
        return row
    }
}
