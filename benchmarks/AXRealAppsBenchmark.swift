import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

private struct Trial: Encodable {
    let app: String
    let scenario: String
    let repetition: Int
    var matched = false
    var outcome = "not_attempted"
    var expected = ""
    var observed: String?
    var steps: [Step] = []
    var detail = ""
    var cleanup = "not_needed"
    var discoveryDiagnostic: [DiagnosticNode]?
    var diagnosticLimited: Bool?
    var diagnosticError: String?
}
// Structural metadata only; never records an AX text value or a user label.
// Numeric Calculator display probes record value *type*, never the value.
private struct DiagnosticNode: Encodable {
    let path: String
    let role: String
    let subrole: String
    let labelSources: [String]
    let valueSettable: Bool
    let enabledStatus: Int32
    let enabledValue: Bool?
    let press: Bool
    let valueKind: String?
    let valueShape: String?
    let relativeCenterY: Double?
    let children: Int
}
private struct Step: Encodable {
    let action: String
    let receipt: String
    let milliseconds: Double?
    let detail: String
}
private struct Report: Encodable {
    let schema = 1
    let date = ISO8601DateFormatter().string(from: Date())
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    let revision: String
    let planned: Int
    var completed = false
    var trials: [Trial] = []
    var stopReason: String?
    var activeTask: String?
}
private struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private enum TaskCase: String, CaseIterable {
    case digit, addition, emptyText, overwrite, denyOverwrite
    var app: String { self == .digit || self == .addition ? "Calculator" : "TextEdit" }
    var id: String { app == "Calculator" ? "com.apple.calculator" : "com.apple.TextEdit" }
    var expected: String {
        switch self {
        case .digit: return "2"
        case .addition: return "5"
        case .emptyText, .overwrite: return "Benchmark value"
        case .denyOverwrite: return "Original"
        }
    }
    var initial: String { self == .emptyText ? "" : "Original" }
}

@main
@MainActor
private struct AXRealAppsBenchmark {
    static func main() async {
        let args = CommandLine.arguments
        if args.dropFirst().first == "--approve-extended-app-task" {
            await extendedMain(args)
            return
        }
        if args.count == 2, args[1] == "--request-accessibility" {
            AccessibilityWorker.requestTrust()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return
        }
        guard args.count == 6, args[1] == "--approve-real-app-tasks",
              let count = Int(args[3]), (1...20).contains(count),
              ["all", "Calculator", "TextEdit"].contains(args[4]) else { return }
        let dir = URL(fileURLWithPath: args[2], isDirectory: true)
        let reportURL = dir.appendingPathComponent("report.json")
        guard dir.lastPathComponent.hasPrefix("ax-real-"), !FileManager.default.fileExists(atPath: reportURL.path),
              FileManager.default.fileExists(atPath: dir.path) else { return }
        let cases = TaskCase.allCases.filter { args[4] == "all" || $0.app == args[4] }
        var report = Report(revision: args[5], planned: count * cases.count)
        func save() {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do { try encoder.encode(report).write(to: reportURL, options: .atomic) }
            catch { fputs("Unable to write report.\n", stderr) }
        }
        save()
        guard AccessibilityWorker.trusted() else {
            report.stopReason = "Explicit Accessibility permission required."; save(); return
        }
        // Never attach to a user's pre-existing Calculator or TextEdit process.
        for id in Set(cases.map(\.id)) where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            report.stopReason = "Quit the selected apps yourself before starting; no app was inspected."; save(); return
        }
        for repetition in 1...count {
            for item in cases {
                guard AccessibilityWorker.trusted() else {
                    report.stopReason = "Accessibility permission lost."; save(); return
                }
                report.activeTask = "\(item.app)/\(item.rawValue) #\(repetition)"
                save()
                let row = await run(item, repetition: repetition, directory: dir)
                report.activeTask = nil
                report.trials.append(row); save()
                if row.cleanup == "manual_required" || row.outcome == "timeout" || row.outcome == "uncertain" {
                    report.stopReason = "Stopped after uncertain action, timeout or unresolved cleanup. Inspect only the disposable target, then start a new run."
                    save(); return
                }
            }
        }
        report.completed = true; save()
    }

    static func sleep(_ milliseconds: UInt64 = 100) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
    static func waitIdle(_ c: AccessibilityCoordinator) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while c.isBusy {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure(message: "timeout") }
            try await sleep()
        }
    }
    static func stillOwned(_ app: NSRunningApplication, target: AXApplicationTarget) -> Bool {
        guard AccessibilityWorker.trusted(), !app.isTerminated,
              let current = NSRunningApplication(processIdentifier: target.pid),
              current.bundleIdentifier == target.bundleID,
              current.launchDate == target.launchDate,
              current.bundleURL?.standardizedFileURL.path == target.bundlePath,
              NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).count == 1 else { return false }
        return true
    }
    // Read only the number of windows and the single target's title, never any
    // document text. The coordinator performs its own full identity checks.
    static func singleTitle(_ app: NSRunningApplication, target: AXApplicationTarget) throws -> String {
        guard stillOwned(app, target: target) else { throw Failure(message: "Target process changed.") }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
            throw Failure(message: "Target is no longer foreground; no further AX action.")
        }
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        var windows: CFTypeRef?
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement], list.count == 1, let win = list.first,
              AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID(), CFEqual(win, focused)
        else { throw Failure(message: "Expected exactly one focused window; no AX action.") }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &title) == .success,
              let title = title as? String else { throw Failure(message: "Window title unavailable.") }
        return title
    }

    static func prepare(_ c: AccessibilityCoordinator, app: NSRunningApplication, target: AXApplicationTarget,
                        document: URL?, selector: (AXControlDescription) -> Bool,
                        operation: AXControlOperation, replacement: String? = nil, consent: Bool = false) async throws {
        let title = try singleTitle(app, target: target)
        if let document, !documentTitle(title, document: document) { throw Failure(message: "Focused window is not the generated document.") }
        c.select(target)
        c.inspect()
        try await waitIdle(c)
        guard let snapshot = c.snapshot, snapshot.windowTitle == title,
              try singleTitle(app, target: target) == title else { throw Failure(message: "Inspection unavailable or window changed.") }
        let choices = snapshot.controls.filter { selector($0) && $0.operations.contains(operation) }
        guard choices.count == 1, let control = choices.first else {
            let metadata = snapshot.controls.prefix(12).map { control in
                "\(control.role) enabled=\(control.enabled) operations=\(control.operations.map { $0.rawValue }.joined(separator: ","))"
            }.joined(separator: "; ")
            throw Failure(message: "Expected unique supported named control unavailable or ambiguous. No fallback. Production inspection: \(snapshot.controls.count) controls, \(choices.count) eligible matches, truncated: \(snapshot.truncated). \(metadata)")
        }
        c.prepare(control: control, operation: operation, replacement: replacement, allowReplaceExisting: consent)
        try await waitIdle(c)
    }
    static func documentTitle(_ title: String, document: URL) -> Bool {
        title == document.lastPathComponent || title == document.deletingPathExtension().lastPathComponent
    }

    static func execute(_ c: AccessibilityCoordinator, action: String, app: NSRunningApplication,
                        target: AXApplicationTarget, document: URL? = nil) async throws -> Step {
        guard let plan = c.plan else { throw Failure(message: c.message ?? "Review unavailable.") }
        let title = try singleTitle(app, target: target)
        guard title == plan.windowTitle, document.map({ documentTitle(title, document: $0) }) ?? true else {
            throw Failure(message: "Target window changed before approval.")
        }
        let start = ProcessInfo.processInfo.systemUptime
        let accepted = c.begin(approvedID: plan.id, liveSuggestionID: nil)
        try await waitIdle(c)
        let latency = (ProcessInfo.processInfo.systemUptime - start) * 1000
        return Step(action: action, receipt: c.receipt?.status.rawValue ?? (accepted ? "missing_receipt" : "rejected"),
                    milliseconds: latency, detail: c.receipt?.detail ?? c.message ?? "")
    }

    // Only canonicalize an unambiguous integer display. Accept a trailing
    // decimal separator or explicitly zero fractional part; never strip an
    // expression, sign, arbitrary letters, or nonzero fractional digits.
    static func calculatorInteger(_ raw: String) -> String? {
        let formatting = Set<UInt32>([0x200B, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                      0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF])
        let trimmed = raw.unicodeScalars.filter { !formatting.contains($0.value) }.map(String.init).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 32 else { return nil }
        let parts = trimmed.components(separatedBy: CharacterSet(charactersIn: ".,٫"))
        guard (1...2).contains(parts.count), let whole = parts.first, !whole.isEmpty,
              whole.count <= 8, whole.unicodeScalars.allSatisfy({ (48...57).contains(Int($0.value)) }),
              parts.count == 1 || parts[1].unicodeScalars.allSatisfy({ $0.value == 48 }),
              let number = Int(whole) else { return nil }
        return String(number)
    }

    // Calculator oracle: independently read a separate result/display element,
    // never the pressed AXButton. This is a second AX observation channel, NOT
    // visual OCR or proof of internal model state. Avoid screen capture entirely.
    static func calculatorDisplay(_ app: NSRunningApplication, target: AXApplicationTarget) async throws -> String {
        _ = try singleTitle(app, target: target)
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func str(_ element: AXUIElement, _ name: String) -> String {
            attribute(element, name) as? String ?? ""
        }
        func frame(_ element: AXUIElement) -> CGRect? {
            guard let p = attribute(element, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = attribute(element, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID(),
                  AXValueGetType(p as! AXValue) == .cgPoint,
                  AXValueGetType(s as! AXValue) == .cgSize else { return nil }
            var point = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
                  AXValueGetValue(s as! AXValue, .cgSize, &size),
                  point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0 else { return nil }
            return CGRect(origin: point, size: size)
        }
        guard let focused = attribute(root, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID(),
              let bounds = frame(focused as! AXUIElement), bounds.width > 100, bounds.height > 100 else {
            throw Failure(message: "Calculator display window geometry unavailable.")
        }
        let win = focused as! AXUIElement
        var stack: [(AXUIElement, Int)] = [(win, 0)]
        var advanced = 0
        var truncated = false
        var candidates: [String] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while let (element, depth) = stack.popLast() {
            if advanced >= 150 || ProcessInfo.processInfo.systemUptime >= deadline { truncated = true; break }
            advanced += 1
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid,
                  (attribute(element, "AXHidden") as? NSNumber)?.boolValue != true else { continue }
            let role = str(element, "AXRole")
            let subrole = str(element, "AXSubrole")
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else { continue }
            // Do not mistake a digit printed on a keypad button or its descendant
            // for the display. Stay out of menus, toolbars and history tables.
            if ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenu", "AXMenuBar",
                "AXToolbar", "AXTable", "AXOutline", "AXList"].contains(role) { continue }
            if ["AXStaticText", "AXTextField", "AXTextArea"].contains(role),
               let rect = frame(element), bounds.intersects(rect),
               rect.midY <= bounds.minY + bounds.height * 0.48 {
                let label = str(element, "AXDescription")
                if !AXControlSafety.isSensitive(label) {
                    let raw = attribute(element, "AXValue")
                    let fields = [raw as? String ?? (raw as? NSAttributedString)?.string ?? (raw as? NSNumber)?.stringValue ?? "",
                                  str(element, "AXTitle"), label]
                    let numeric = Set(fields.compactMap(calculatorInteger))
                    if numeric.count == 1, let value = numeric.first { candidates.append(value) }
                    if numeric.count > 1 { truncated = true }
                }
                continue
            }
            if depth >= 9 { truncated = true; continue }
            var count: CFIndex = 0
            if AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count) == .success, count > 0 {
                if count > 32 { truncated = true }
                var children: CFArray?
                guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0, min(count, 32), &children) == .success,
                      let items = children as? [AXUIElement] else { truncated = true; continue }
                stack.append(contentsOf: items.reversed().map { ($0, depth + 1) })
            }
        }
        _ = try singleTitle(app, target: target)
        guard let current = attribute(root, "AXFocusedWindow"), CFGetTypeID(current) == AXUIElementGetTypeID(),
              CFEqual(current, win), frame(win) == bounds else { throw Failure(message: "Calculator window changed during display verification.") }
        guard !truncated, candidates.count == 1, let value = candidates.first else {
            throw Failure(message: "Separate Calculator display element unavailable or ambiguous (\(candidates.count) numeric candidates; traversal limited: \(truncated)). No result assumed.")
        }
        return value
    }

    // Failure-only discovery diagnostics, restricted to the exact freshly
    // launched app and (for TextEdit) its verified disposable document.
    static func diagnose(_ app: NSRunningApplication, target: AXApplicationTarget,
                         document: URL?) throws -> ([DiagnosticNode], Bool) {
        let title = try singleTitle(app, target: target)
        if let document, !documentTitle(title, document: document) { throw Failure(message: "Diagnostic target is not the generated document.") }
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func nonempty(_ value: CFTypeRef?) -> Bool {
            if let text = value as? String { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return value != nil
        }
        func geometry(_ element: AXUIElement) -> CGRect? {
            guard let p = attr(element, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = attr(element, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID(),
                  AXValueGetType(p as! AXValue) == .cgPoint,
                  AXValueGetType(s as! AXValue) == .cgSize else { return nil }
            var pt = CGPoint.zero
            var sz = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz),
                  pt.x.isFinite, pt.y.isFinite, sz.width.isFinite, sz.height.isFinite, sz.width > 0, sz.height > 0 else { return nil }
            return CGRect(origin: pt, size: sz)
        }
        guard let focused = attr(root, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID(),
              let bounds = geometry(focused as! AXUIElement) else { throw Failure(message: "Diagnostic window unavailable.") }
        let win = focused as! AXUIElement
        var stack: [(AXUIElement, [Int])] = [(win, [])]
        var result: [DiagnosticNode] = []
        var limited = false
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while let (element, path) = stack.popLast() {
            if result.count >= 100 || ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid,
                  (attr(element, "AXHidden") as? NSNumber)?.boolValue != true else { continue }
            let role = attr(element, "AXRole") as? String ?? ""
            let subrole = attr(element, "AXSubrole") as? String ?? ""
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else { continue }
            let labelSources = ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXTitleUIElement", "AXIdentifier", "AXRoleDescription"].filter {
                nonempty(attr(element, $0))
            }
            var enabledRaw: CFTypeRef?
            let enabledStatus = AXUIElementCopyAttributeValue(element, "AXEnabled" as CFString, &enabledRaw)
            let enabledValue = (enabledRaw as? NSNumber)?.boolValue
            var settable = DarwinBoolean(false)
            let writable = AXUIElementIsAttributeSettable(element, "AXValue" as CFString, &settable) == .success && settable.boolValue
            var actions: CFArray?
            let press = AXUIElementCopyActionNames(element, &actions) == .success && (actions as? [String])?.contains("AXPress") == true
            var count: CFIndex = 0
            _ = AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count)
            var kind: String?
            var shape: String?
            if document == nil, !["AXButton", "AXCheckBox", "AXRadioButton", "AXMenu", "AXMenuBar", "AXToolbar", "AXTable", "AXOutline", "AXList"].contains(role),
               !AXControlSafety.isSensitive(attr(element, "AXDescription") as? String ?? "") {
                // Calculator scratch only. Store shape, not any actual value.
                if let value = attr(element, "AXValue") {
                    let text = (value as? String) ?? (value as? NSAttributedString)?.string ?? (value as? NSNumber)?.stringValue
                    if let text {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        let integer = !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy { (48...57).contains(Int($0.value)) }
                        let type = value is NSNumber ? "number" : (value is NSAttributedString ? "attributed" : "string")
                        kind = type + (integer ? ":integer" : ":other")
                        // Structural pattern only: no digits or arbitrary letters retained.
                        shape = text.unicodeScalars.prefix(32).map { scalar in
                            if CharacterSet.decimalDigits.contains(scalar) { return "D" }
                            if CharacterSet.letters.contains(scalar) { return "L" }
                            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return "S" }
                            if ".,٫+-−:=×÷()".unicodeScalars.contains(scalar) { return String(scalar) }
                            return "?"
                        }.joined()
                    } else { kind = "other_type" }
                }
            }
            let y = geometry(element).map { Double(($0.midY - bounds.minY) / bounds.height) }
            result.append(DiagnosticNode(path: path.map(String.init).joined(separator: "."), role: role, subrole: subrole,
                                         labelSources: labelSources, valueSettable: writable, enabledStatus: enabledStatus.rawValue,
                                         enabledValue: enabledValue, press: press,
                                         valueKind: kind, valueShape: shape, relativeCenterY: y, children: count))
            if ["AXTextArea", "AXTextField", "AXStaticText", "AXButton", "AXCheckBox", "AXRadioButton",
                "AXMenu", "AXMenuBar", "AXToolbar", "AXTable", "AXOutline", "AXList"].contains(role) { continue }
            if path.count >= 9 { limited = limited || count > 0; continue }
            if count > 32 { limited = true }
            if count > 0 {
                var children: CFArray?
                guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0, min(count, 32), &children) == .success,
                      let items = children as? [AXUIElement] else { limited = true; continue }
                stack.append(contentsOf: items.enumerated().reversed().map { ($0.element, path + [$0.offset]) })
            }
        }
        _ = try singleTitle(app, target: target)
        guard let current = attr(root, "AXFocusedWindow"), CFGetTypeID(current) == AXUIElementGetTypeID(), CFEqual(current, win) else {
            throw Failure(message: "Diagnostic window changed.")
        }
        return (result, limited)
    }

    // Independent TextEdit document-model oracle. Use Apple events only for the
    // unique generated document and discard it only on an explicit cleanup.
    // No original user content is returned by this oracle.
    static func textOracle(_ app: NSRunningApplication, target: AXApplicationTarget, document: URL,
                           cleanup: Bool = false) throws -> String {
        guard stillOwned(app, target: target) else { throw Failure(message: "TextEdit target changed.") }
        func quoted(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let path = quoted(document.path)
        let script = """
        tell application id "com.apple.TextEdit"
            if (count of documents) is not 1 then return "wrong_document_count"
            set d to document 1
            considering case
                if (path of d as text) is not \(path) then return "wrong_document_path"
            end considering
            \(cleanup ? "close d saving no\nreturn \"discarded\"" : "set v to text of d as text\nif v is \"\" then return \"empty\"\nif v is \"Original\" then return \"original\"\nif v is \"Benchmark value\" then return \"expected\"\nreturn \"other_synthetic_state\"")
        end tell
        """
        guard let compiled = NSAppleScript(source: script) else { throw Failure(message: "TextEdit oracle script unavailable.") }
        var error: NSDictionary?
        let result = compiled.executeAndReturnError(&error)
        guard error == nil, let status = result.stringValue, stillOwned(app, target: target) else {
            throw Failure(message: "TextEdit independent Apple Events oracle unavailable; grant the runner Automation access if prompted.")
        }
        if cleanup && status == "discarded" { return status }
        if !cleanup {
            switch status {
            case "empty": return ""
            case "original": return "Original"
            case "expected": return "Benchmark value"
            case "other_synthetic_state": return "<other synthetic state>"
            default: break
            }
        }
        throw Failure(message: "TextEdit does not contain exactly the generated document; no further action.")
    }

    static func run(_ item: TaskCase, repetition: Int, directory: URL) async -> Trial {
        var row = Trial(app: item.app, scenario: item.rawValue, repetition: repetition, expected: item.expected)
        let trialDir = directory.appendingPathComponent("real-trial-" + UUID().uuidString, isDirectory: true)
        let document = item.app == "TextEdit" ? trialDir.appendingPathComponent("Anticipate-" + UUID().uuidString + ".txt") : nil
        var ownedApp: NSRunningApplication?
        var ownedTarget: AXApplicationTarget?
        var mayDiscardDocument = false
        do {
            try FileManager.default.createDirectory(at: trialDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            guard NSRunningApplication.runningApplications(withBundleIdentifier: item.id).isEmpty,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.id)?.standardizedFileURL,
                  appURL.path == "/System/Applications/\(item.app).app",
                  Bundle(url: appURL)?.bundleIdentifier == item.id else { throw Failure(message: "System app unavailable or already running.") }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = true
            config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
            let app: NSRunningApplication
            if let document {
                try item.initial.write(to: document, atomically: true, encoding: .utf8)
                app = try await NSWorkspace.shared.open([document], withApplicationAt: appURL, configuration: config)
            } else {
                app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            }
            guard app.bundleIdentifier == item.id, app.bundleURL?.standardizedFileURL == appURL, let start = app.launchDate else {
                throw Failure(message: "Unexpected application launched; no action.")
            }
            let target = AXApplicationTarget(pid: app.processIdentifier, bundleID: item.id, name: item.app,
                                             launchDate: start, bundlePath: appURL.path)
            ownedApp = app; ownedTarget = target
            try await sleep(900)
            let coordinator = AccessibilityCoordinator(store: AXAuditStore(fileURL: trialDir.appendingPathComponent("audit.json")))
            if let document {
                // Check identity before the first full AX inspection. This also requests
                // TextEdit Automation permission if the operator has not granted it.
                let firstTitle = try singleTitle(app, target: target)
                guard documentTitle(firstTitle, document: document) else { throw Failure(message: "Not the owned TextEdit window.") }
                let initial = try textOracle(app, target: target, document: document)
                mayDiscardDocument = true
                guard initial == item.initial else { throw Failure(message: "Initial TextEdit document state did not match.") }
                try await prepare(coordinator, app: app, target: target, document: document,
                                  selector: { $0.role == "AXTextArea" }, operation: .replaceText,
                                  replacement: "Benchmark value", consent: item == .overwrite)
                if item == .denyOverwrite {
                    row.steps.append(Step(action: "prepare_without_overwrite_consent", receipt: coordinator.plan == nil ? "review_blocked" : "unexpected_review",
                                          milliseconds: nil, detail: coordinator.message ?? ""))
                    row.observed = try textOracle(app, target: target, document: document)
                    row.matched = coordinator.plan == nil && (coordinator.message?.contains("field is not empty") ?? false) && row.observed == item.expected
                    coordinator.cancelReview()
                } else {
                    let step = try await execute(coordinator, action: "replace_document_text", app: app, target: target, document: document)
                    row.steps.append(step)
                    if ["uncertain", "missing_receipt"].contains(step.receipt) { throw Failure(message: "uncertain") }
                    try await sleep(600)
                    row.observed = try textOracle(app, target: target, document: document)
                    row.matched = (step.receipt == "verified" || step.receipt == "acceptedUnverified") && row.observed == item.expected
                }
            } else {
                // Do not assume restored state is zero. Only operate on a newly
                // launched, single-window basic calculator whose separate AX display is readable.
                let initial = try await calculatorDisplay(app, target: target)
                if initial != "0" {
                    // Explicitly authorized setup action on this newly launched scratch calculator.
                    try await prepare(coordinator, app: app, target: target, document: nil,
                                      selector: { $0.role == "AXButton" && ["ac", "all clear", "clear", "c"].contains(AXControlSafety.normalized($0.label)) },
                                      operation: .press)
                    let step = try await execute(coordinator, action: "setup_clear", app: app, target: target)
                    row.steps.append(step)
                    if ["uncertain", "missing_receipt"].contains(step.receipt) { throw Failure(message: "uncertain") }
                    guard step.receipt == "acceptedUnverified" || step.receipt == "verified" else { throw Failure(message: "Clear setup rejected.") }
                    try await sleep(300)
                    guard try await calculatorDisplay(app, target: target) == "0" else { throw Failure(message: "Calculator setup did not reach zero.") }
                }
                let operations: [(String, [String])] = item == .digit ?
                    [("2", ["2", "two"])] :
                    [("2", ["2", "two"]), ("+", ["+", "add", "addition", "plus"]),
                     ("3", ["3", "three"]), ("=", ["=", "equals", "equal", "calculate"])]
                for (action, labels) in operations {
                    try await prepare(coordinator, app: app, target: target, document: nil,
                                      selector: { $0.role == "AXButton" && labels.contains(AXControlSafety.normalized($0.label)) },
                                      operation: .press)
                    let step = try await execute(coordinator, action: action, app: app, target: target)
                    row.steps.append(step)
                    if ["uncertain", "missing_receipt"].contains(step.receipt) { throw Failure(message: "uncertain") }
                    guard step.receipt == "acceptedUnverified" || step.receipt == "verified" else { throw Failure(message: "Calculator action rejected.") }
                    try await sleep(300)
                    if action == "2" && item == .addition {
                        guard try await calculatorDisplay(app, target: target) == "2" else {
                            throw Failure(message: "First operand did not match; remaining arithmetic steps not attempted.")
                        }
                    }
                }
                row.observed = try await calculatorDisplay(app, target: target)
                row.matched = row.observed == item.expected
            }
            row.outcome = row.matched ? "matched" : "outcome_mismatch"
        } catch {
            row.detail = error.localizedDescription
            row.outcome = ["timeout", "uncertain"].contains(row.detail) ? row.detail : "setup_or_trial_error"
        }
        if let app = ownedApp, let target = ownedTarget {
            if row.outcome == "setup_or_trial_error", row.steps.isEmpty, document == nil || mayDiscardDocument {
                do {
                    let (nodes, limited) = try diagnose(app, target: target, document: document)
                    row.discoveryDiagnostic = nodes; row.diagnosticLimited = limited
                } catch { row.diagnosticError = error.localizedDescription }
            }
            // Do not close windows after uncertainty, on old processes, or if a
            // personal document appeared. Never force-quit any application.
            if row.outcome == "timeout" || row.outcome == "uncertain" || !stillOwned(app, target: target) {
                row.cleanup = "manual_required"
            } else if let document {
                if mayDiscardDocument, (try? textOracle(app, target: target, document: document, cleanup: true)) == "discarded" {
                    row.cleanup = "document_discarded"
                } else { row.cleanup = "manual_required" }
            } else if (try? singleTitle(app, target: target)) != nil { row.cleanup = "calculator_scratch_complete" }
            else { row.cleanup = "manual_required" }
            if row.cleanup != "manual_required" {
                _ = app.terminate()
                let deadline = ProcessInfo.processInfo.systemUptime + 5
                while !app.isTerminated && ProcessInfo.processInfo.systemUptime < deadline { try? await sleep() }
                if !app.isTerminated { row.cleanup = "manual_required" }
            }
        }
        if row.cleanup != "manual_required" { try? FileManager.default.removeItem(at: trialDir) }
        return row
    }
    // Separate, opt-in expansion. Do not mix discovery or policy checks with
    // the existing Calculator/TextEdit task-effect baseline.
    static func extendedMain(_ args: [String]) async {
        guard args.count == 6, args[1] == "--approve-extended-app-task",
              ["Finder", "Safari", "Notes", "Numbers", "Calendar", "NotesSearch", "NumbersToolbar", "CalendarWeek"].contains(args[3]),
              args[5] == "disposable-account" else { return }
        let dir = URL(fileURLWithPath: args[2], isDirectory: true)
        let reportURL = dir.appendingPathComponent("report.json")
        guard dir.lastPathComponent.hasPrefix("ax-extended-"),
              FileManager.default.fileExists(atPath: dir.path),
              !FileManager.default.fileExists(atPath: reportURL.path) else { return }
        let request = args[3]
        let scope = ["NotesSearch": "Notes", "NumbersToolbar": "Numbers", "CalendarWeek": "Calendar"][request] ?? request
        let scoped = request != scope
        var report = Report(revision: args[4], planned: 1)
        func save() {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do { try encoder.encode(report).write(to: reportURL, options: .atomic) }
            catch { fputs("Unable to write extended report.\n", stderr) }
        }
        save()
        // Finder is intentionally excluded from production cross-app AX.
        // This scenario tests that exact policy without reading Finder's UI.
        if scope == "Finder" {
            var row = Trial(app: scope, scenario: "productionPolicyRejection", repetition: 1)
            row.expected = "blocked"
            row.observed = AXControlSafety.appAllowed(bundleID: "com.apple.finder") ? "allowed" : "blocked"
            row.matched = row.observed == row.expected
            row.outcome = row.matched ? "policy_matched" : "policy_mismatch"
            row.detail = "Production app-allow policy only; no Finder window inspected or action attempted."
            report.trials.append(row); report.completed = true; save(); return
        }
        // Operator attestation is not a technical proof of absence of synced data.
        // A separate local macOS account is an additional fail-closed prerequisite.
        guard NSUserName() == "anticipatebench" else {
            report.stopReason = "Use an isolated local macOS account named anticipatebench, with no synced accounts or personal data."
            save(); return
        }
        guard AccessibilityWorker.trusted() else {
            report.stopReason = "Explicit Accessibility permission required."; save(); return
        }
        let ids = ["Safari": "com.apple.Safari", "Notes": "com.apple.Notes",
                   "Numbers": "com.apple.iWork.Numbers", "Calendar": "com.apple.iCal"]
        guard let id = ids[scope], AXControlSafety.appAllowed(bundleID: id) else {
            report.stopReason = "Production application policy rejects this app."; save(); return
        }
        report.activeTask = scope; save()
        let scenario = ["NotesSearch": "notesSearchReveal", "NumbersToolbar": "numbersFormatBlocked", "CalendarWeek": "calendarWeekSelection"][request] ?? (scope == "Safari" ? "localButtonPress" : "controlDiscovery")
        var row = Trial(app: scope, scenario: scenario, repetition: 1)
        row.expected = ["NotesSearch": "search field revealed", "NumbersToolbar": "format blocked", "CalendarWeek": "week selected"][request] ?? (scope == "Safari" ? "changed" : "unique eligible candidate")
        do {
            let coordinator = AccessibilityCoordinator(store: AXAuditStore(fileURL: dir.appendingPathComponent("audit.json")))
            if scope == "Safari" {
                try await safariTrial(&row, coordinator: coordinator, id: id, dir: dir)
            } else {
                // These are read-only discovery probes in operator-prepared scratch
                // windows. Never create notes, write cells, or modify calendars here.
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                guard apps.count == 1, let app = apps.first, let url = app.bundleURL?.standardizedFileURL,
                      let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.standardizedFileURL,
                      installed == url, Bundle(url: url)?.bundleIdentifier == id, let start = app.launchDate else {
                    throw Failure(message: "Open exactly one instance of the installed target app in the isolated account.")
                }
                let target = AXApplicationTarget(pid: app.processIdentifier, bundleID: id, name: scope,
                                                 launchDate: start, bundlePath: url.path)
                guard app.activate(options: []) else { throw Failure(message: "Could not activate the scratch target.") }
                try await sleep(900)
                let title = try singleTitle(app, target: target)
                if scoped {
                    try await scopedToolbarTrial(&row, coordinator: coordinator, app: app, target: target, request: request)
                    report.activeTask = nil
                    report.trials.append(row); report.completed = true; save(); return
                }
                coordinator.select(target)
                coordinator.inspect()
                try await waitIdle(coordinator)
                guard try singleTitle(app, target: target) == title else {
                    throw Failure(message: "Production inspection window changed.")
                }
                // Compare exact known English labels; never export labels from the
                // window. Non-English or differently exposed controls fail closed.
                let labels: Set<String>
                let operation: AXControlOperation
                switch scope {
                case "Notes":
                    labels = ["search", "search notes", "search all notes"]
                    operation = .replaceText
                case "Numbers":
                    labels = ["format", "format sidebar"]
                    operation = .press
                default:
                    labels = ["week", "week view"]
                    operation = .press
                }
                if let snapshot = coordinator.snapshot {
                    guard snapshot.windowTitle == title else { throw Failure(message: "Production snapshot window changed.") }
                    let named = snapshot.controls.filter { labels.contains(AXControlSafety.normalized($0.label)) }
                    let eligible = named.filter { $0.operations.contains(operation) }
                    row.matched = !snapshot.truncated && eligible.count == 1
                    row.observed = snapshot.truncated ? "truncated" : (row.matched ? "unique eligible candidate" : "missing or ambiguous")
                    row.outcome = row.matched ? "discovery_ready" : (snapshot.truncated ? "discovery_truncated" : "discovery_not_ready")
                    let groups = Dictionary(grouping: snapshot.controls, by: { $0.role })
                    let counts = groups.keys.sorted().map { "\($0):\(groups[$0]?.count ?? 0)" }.joined(separator: ", ")
                    let namedSummary = named.map { "\($0.role):enabled=\($0.enabled):ops=\($0.operations.map { $0.rawValue }.joined(separator: ","))" }.joined(separator: "; ")
                    row.detail = "Read-only production inspection: \(snapshot.controls.count) controls, \(named.count) exact label matches, \(eligible.count) eligible candidates; truncated=\(snapshot.truncated); roles: \(counts); named controls: [\(namedSummary)]."
                } else {
                    row.observed = "snapshot unavailable"
                    row.outcome = "discovery_unavailable"
                    row.detail = "Production inspection returned no snapshot (error reported=\(coordinator.message != nil))."
                }
                // Additional structural evidence, never a successful discovery
                // or substitute for production eligibility.
                if !row.matched {
                    do {
                        let probe = try nativeToolbarProbe(app, target: target, expectedTitle: title, labels: labels)
                        row.detail += " " + probe
                    } catch {
                        row.detail += " Read-only toolbar probe unavailable or target changed."
                    }
                }
                row.detail += " No mutation or semantic oracle."
                coordinator.cancelReview()
            }
        } catch {
            // Fixed error messages contain no window titles or control values.
            row.detail = error.localizedDescription
            row.outcome = row.detail == "timeout" ? "timeout" : "setup_or_trial_error"
        }
        report.activeTask = nil
        report.trials.append(row); report.completed = true; save()
    }

    // This oracle reads exactly the Day/Week radio control's binary AXValue.
    // It never reads document, event or search text, and does not issue AX actions.
    static func calendarRadioState(_ app: NSRunningApplication, target: AXApplicationTarget,
                                   snapshot: AXInspectionSnapshot, label: String) throws -> Int {
        guard target.bundleID == "com.apple.iCal", snapshot.application == target, snapshot.toolbarOnly,
              !snapshot.truncated, ["day", "week"].contains(label),
              try singleTitle(app, target: target) == snapshot.windowTitle else {
            throw Failure(message: "Calendar selection observation unavailable.")
        }
        let choices = snapshot.controls.filter {
            $0.role == "AXRadioButton" && [label, label + " view"].contains(AXControlSafety.normalized($0.label))
        }
        guard choices.count == 1, let choice = choices.first else {
            throw Failure(message: "Calendar Day/Week radio choice missing or ambiguous.")
        }
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func attr(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
        }
        guard let focused = attr(root, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            throw Failure(message: "Calendar focused window unavailable.")
        }
        let win = focused as! AXUIElement
        var node = win
        var inToolbar = false
        for index in choice.path {
            var count: CFIndex = 0
            var children: CFArray?
            guard AXUIElementGetAttributeValueCount(node, "AXChildren" as CFString, &count) == .success,
                  count > 0, count <= 32, index >= 0, index < count,
                  AXUIElementCopyAttributeValues(node, "AXChildren" as CFString, 0, count, &children) == .success,
                  let items = children as? [AXUIElement], items.indices.contains(index) else {
                throw Failure(message: "Calendar selection path changed.")
            }
            node = items[index]
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == target.pid,
                  (attr(node, "AXHidden") as? NSNumber)?.boolValue != true else {
                throw Failure(message: "Calendar selection path hidden or changed.")
            }
            let role = attr(node, "AXRole") as? String ?? ""
            let subrole = attr(node, "AXSubrole") as? String ?? ""
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else {
                throw Failure(message: "Calendar selection path sensitive.")
            }
            if role == "AXToolbar" { inToolbar = true }
        }
        let liveLabel = ["AXTitle", "AXDescription", "AXPlaceholderValue"].compactMap {
            (attr(node, $0) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.isEmpty }
        guard inToolbar, (attr(node, "AXRole") as? String) == "AXRadioButton",
              liveLabel == choice.label, let state = (attr(node, "AXValue") as? NSNumber)?.intValue,
              state == 0 || state == 1,
              try singleTitle(app, target: target) == snapshot.windowTitle,
              let current = attr(root, "AXFocusedWindow"), CFGetTypeID(current) == AXUIElementGetTypeID(),
              CFEqual(current, win) else { throw Failure(message: "Calendar binary radio observation unavailable.") }
        return state
    }

    static func scopedToolbarTrial(_ row: inout Trial, coordinator: AccessibilityCoordinator,
                                   app: NSRunningApplication, target: AXApplicationTarget, request: String) async throws {
        let initialTitle = try singleTitle(app, target: target)
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func focusedWindow() throws -> AXUIElement {
            _ = try singleTitle(app, target: target)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, "AXFocusedWindow" as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
                throw Failure(message: "Scoped pilot focused window unavailable.")
            }
            return value as! AXUIElement
        }
        let originalWindow = try focusedWindow()
        func inspect() async throws -> AXInspectionSnapshot {
            guard CFEqual(try focusedWindow(), originalWindow) else { throw Failure(message: "Scoped pilot window changed.") }
            let title = try singleTitle(app, target: target)
            coordinator.select(target)
            coordinator.inspectToolbar()
            try await waitIdle(coordinator)
            guard let snapshot = coordinator.snapshot, snapshot.toolbarOnly, !snapshot.truncated,
                  snapshot.windowTitle == title, try singleTitle(app, target: target) == title,
                  CFEqual(try focusedWindow(), originalWindow) else {
                throw Failure(message: "Complete, unique toolbar scope unavailable; no further action.")
            }
            return snapshot
        }
        func matches(_ c: AXControlDescription, labels: Set<String>) -> Bool {
            labels.contains(AXControlSafety.normalized(c.label))
        }
        let snapshot = try await inspect()
        let labels: Set<String> = request == "NotesSearch" ? ["search", "search notes", "search all notes"] :
            (request == "CalendarWeek" ? ["week", "week view"] : ["format", "format sidebar"])
        let role = request == "NotesSearch" ? "AXButton" : "AXRadioButton"
        let candidates = snapshot.controls.filter { $0.role == role && matches($0, labels: labels) }
        guard candidates.count == 1, let candidate = candidates.first, candidate.enabled else {
            throw Failure(message: "Unique enabled scoped toolbar target unavailable.")
        }
        if request == "NumbersToolbar" {
            // The generic Format deny policy is deliberately retained. This
            // scenario is a policy outcome, not a formatting task effect.
            row.matched = !candidate.operations.contains(.press) &&
                !AXControlSafety.permits(operation: .press, role: candidate.role, subrole: candidate.subrole, label: candidate.label)
            row.observed = row.matched ? "format blocked" : "unexpected eligibility"
            row.outcome = row.matched ? "policy_matched" : "policy_mismatch"
            row.detail = "Complete scoped toolbar; exact enabled Format radio found. No press, no cell edit."
            coordinator.cancelReview()
            return
        }
        guard candidate.operations.contains(.press), try singleTitle(app, target: target) == initialTitle else {
            throw Failure(message: "Scoped press not eligible or window changed.")
        }
        func searchFields(_ snap: AXInspectionSnapshot) -> [AXControlDescription] {
            snap.controls.filter { ($0.role == "AXTextField" || $0.role == "AXTextArea") && matches($0, labels: labels) }
        }
        if request == "NotesSearch" {
            guard searchFields(snapshot).isEmpty else { throw Failure(message: "Collapse the synthetic Notes search first.") }
        } else {
            guard try calendarRadioState(app, target: target, snapshot: snapshot, label: "day") == 1,
                  try calendarRadioState(app, target: target, snapshot: snapshot, label: "week") == 0 else {
                throw Failure(message: "Select Day view manually before starting CalendarWeek.")
            }
        }
        coordinator.prepare(control: candidate, operation: .press, replacement: nil, allowReplaceExisting: false)
        try await waitIdle(coordinator)
        guard coordinator.plan?.toolbarOnly == true, CFEqual(try focusedWindow(), originalWindow) else {
            throw Failure(message: "Scoped toolbar review unavailable or changed.")
        }
        if request == "CalendarWeek" {
            guard try calendarRadioState(app, target: target, snapshot: snapshot, label: "day") == 1,
                  try calendarRadioState(app, target: target, snapshot: snapshot, label: "week") == 0 else {
                throw Failure(message: "Calendar selection changed before approval.")
            }
        }
        let step = try await execute(coordinator, action: request == "NotesSearch" ? "press_search" : "press_week",
                                     app: app, target: target)
        row.steps.append(step)
        guard step.receipt == "acceptedUnverified" || step.receipt == "verified" else {
            throw Failure(message: "Scoped toolbar action rejected or uncertain; no retry.")
        }
        try await sleep(500)
        let after = try await inspect()
        if request == "NotesSearch" {
            row.matched = searchFields(after).count == 1
            row.observed = row.matched ? "search field revealed" : "search field not uniquely observed"
            row.detail = "Fresh same-window toolbar inspection checked whether a named search text control was revealed. No note or search text was written."
        } else {
            let day = try calendarRadioState(app, target: target, snapshot: after, label: "day")
            let week = try calendarRadioState(app, target: target, snapshot: after, label: "week")
            row.matched = day == 0 && week == 1
            row.observed = row.matched ? "week selected" : "week selection not observed"
            row.detail = "Separate read-only Day/Week AX radio-state observation; same Accessibility API, not an independent calendar model oracle. No event edited."
        }
        row.outcome = row.matched ? "matched" : "outcome_mismatch"
        coordinator.cancelReview()
    }

    // Structural diagnosis restricted to the same foreground scratch window,
    // with deeper traversal only inside a toolbar. No AXValue reads, arbitrary
    // labels, document subtree inspection, preparation or execution.
    static func nativeToolbarProbe(_ app: NSRunningApplication, target: AXApplicationTarget,
                                   expectedTitle: String, labels: Set<String>) throws -> String {
        guard try singleTitle(app, target: target) == expectedTitle else {
            throw Failure(message: "Toolbar probe window changed.")
        }
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let focused = attr(root, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            throw Failure(message: "Toolbar probe focused window unavailable.")
        }
        let win = focused as! AXUIElement
        // Search only window/group containers outside toolbar. Skip scroll,
        // table, outline, list, text and document areas entirely.
        let containers: Set<String> = ["AXWindow", "AXGroup", "AXSplitGroup", "AXTabGroup", "AXLayoutArea", "AXToolbar", "AXRadioGroup"]
        let controlRoles: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXCheckBox",
                                         "AXTextField", "AXSearchField", "AXTextArea", "AXDisclosureTriangle", "AXSegmentedControl"]
        var stack: [(AXUIElement, Int, Bool)] = [(win, 0, false)]
        var visited = 0, toolbarCount = 0, skippedForeign = 0
        var limited = false
        var counts: [String: Int] = [:]
        var candidates: [String] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while let (element, depth, toolbarAncestor) = stack.popLast() {
            if visited >= 100 || ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
            visited += 1
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid else { skippedForeign += 1; continue }
            guard (attr(element, "AXHidden") as? NSNumber)?.boolValue != true else { continue }
            let role = attr(element, "AXRole") as? String ?? ""
            let subrole = attr(element, "AXSubrole") as? String ?? ""
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else { continue }
            let inToolbar = toolbarAncestor || role == "AXToolbar"
            if role == "AXToolbar" { toolbarCount += 1 }
            if inToolbar {
                counts[controlRoles.contains(role) || containers.contains(role) ? role : "other", default: 0] += 1
                if controlRoles.contains(role) {
                    let sources = ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXIdentifier", "AXRoleDescription"].filter { key in
                        guard let raw = attr(element, key) as? String else { return false }
                        return labels.contains(AXControlSafety.normalized(raw.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                    // Search role/subrole classification is permitted without a label.
                    let searchRole = role == "AXSearchField" || subrole == "AXSearchField"
                    if !sources.isEmpty || searchRole {
                        var enabledRaw: CFTypeRef?
                        let enabledStatus = AXUIElementCopyAttributeValue(element, "AXEnabled" as CFString, &enabledRaw)
                        var actions: CFArray?
                        let press = AXUIElementCopyActionNames(element, &actions) == .success &&
                            (actions as? [String])?.contains("AXPress") == true
                        var settable = DarwinBoolean(false)
                        let writable = AXUIElementIsAttributeSettable(element, "AXValue" as CFString, &settable) == .success && settable.boolValue
                        candidates.append("\(role) searchRole=\(searchRole) exactSources=\(sources.joined(separator: ",")) enabledStatus=\(enabledStatus.rawValue) enabled=\((enabledRaw as? NSNumber)?.boolValue.description ?? "unknown") press=\(press) valueSettable=\(writable)")
                    }
                    continue
                }
            }
            guard containers.contains(role) else { continue }
            var count: CFIndex = 0
            guard AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count) == .success, count > 0 else { continue }
            if depth >= (inToolbar ? 10 : 5) { limited = true; continue }
            if count > 32 { limited = true }
            var children: CFArray?
            guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0, min(count, 32), &children) == .success,
                  let items = children as? [AXUIElement] else { limited = true; continue }
            stack.append(contentsOf: items.reversed().map { ($0, depth + 1, inToolbar) })
        }
        guard try singleTitle(app, target: target) == expectedTitle,
              let current = attr(root, "AXFocusedWindow"), CFGetTypeID(current) == AXUIElementGetTypeID(),
              CFEqual(current, win) else { throw Failure(message: "Toolbar probe window changed.") }
        let roles = counts.keys.sorted().map { "\($0):\(counts[$0] ?? 0)" }.joined(separator: ",")
        return "Separate toolbar probe: toolbarCount=\(toolbarCount) visited=\(visited) skippedForeign=\(skippedForeign) limited=\(limited) roles=\(roles) candidates=[\(candidates.joined(separator: "; "))]. Diagnostic only."
    }

    // The local page is the only web content that this runner may inspect.
    // Apple Events returns only a Boolean classification, never a browsing URL.
    static func safariOwnsPage(_ app: NSRunningApplication, target: AXApplicationTarget, page: URL) throws {
        guard stillOwned(app, target: target) else { throw Failure(message: "Safari process changed.") }
        let escaped = page.absoluteString.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application id "com.apple.Safari"
            if (count of windows) is not 1 then return "wrong"
            if (count of tabs of window 1) is not 1 then return "wrong"
            considering case
                if (URL of current tab of window 1) is "\(escaped)" then return "owned"
            end considering
            return "wrong"
        end tell
        """
        guard let compiled = NSAppleScript(source: script) else {
            throw Failure(message: "Safari URL oracle unavailable.")
        }
        var error: NSDictionary?
        let result = compiled.executeAndReturnError(&error)
        guard error == nil, result.stringValue == "owned", stillOwned(app, target: target) else {
            throw Failure(message: "Safari does not expose exactly the generated local page; grant Automation if prompted. No further action.")
        }
    }

    // Read-only structural diagnostics for the generated page after failed
    // selection. Never traverse a foreign-PID or sensitive subtree; never
    // read AXValue, export labels, or execute a control through this probe.
    static func safariDiscovery(_ app: NSRunningApplication, target: AXApplicationTarget,
                                page: URL, expectedTitle: String) throws -> String {
        guard try singleTitle(app, target: target) == expectedTitle else {
            throw Failure(message: "Safari title changed; diagnostic skipped.")
        }
        try safariOwnsPage(app, target: target, page: page)
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.2)
        func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let focused = attr(root, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            throw Failure(message: "Safari diagnostic window unavailable.")
        }
        let win = focused as! AXUIElement
        func geometry(_ element: AXUIElement) -> CGRect? {
            guard let p = attr(element, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = attr(element, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID(),
                  AXValueGetType(p as! AXValue) == .cgPoint,
                  AXValueGetType(s as! AXValue) == .cgSize else { return nil }
            var pt = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &pt),
                  AXValueGetValue(s as! AXValue, .cgSize, &size),
                  pt.x.isFinite, pt.y.isFinite, size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0 else { return nil }
            return CGRect(origin: pt, size: size)
        }
        let bounds = geometry(win)
        var stack: [(AXUIElement, Int)] = [(win, 0)]
        var counts: [String: Int] = [:]
        var foreign = 0, hidden = 0, visited = 0, web = 0
        var webChildren: [String] = []
        var marker: [String] = []
        var limited = false
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while let (element, depth) = stack.popLast() {
            if visited >= 150 || ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
            visited += 1
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid else {
                foreign += 1; continue
            }
            if (attr(element, "AXHidden") as? NSNumber)?.boolValue == true { hidden += 1; continue }
            let role = attr(element, "AXRole") as? String ?? ""
            let subrole = attr(element, "AXSubrole") as? String ?? ""
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else { continue }
            // Only count expected structural role categories, not arbitrary strings.
            let known = ["AXWindow", "AXGroup", "AXScrollArea", "AXWebArea", "AXButton", "AXTextField",
                         "AXStaticText", "AXToolbar", "AXTabGroup", "AXSplitGroup", "AXLayoutArea",
                         "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle", "AXTextArea", "AXMenu"]
            counts[known.contains(role) ? role : "other", default: 0] += 1
            if role == "AXButton" {
                let nameMatches = ["AXTitle", "AXDescription", "AXPlaceholderValue"].filter {
                    (attr(element, $0) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Benchmark marker"
                }
                let identifierMatches = (attr(element, "AXIdentifier") as? String) == "marker"
                if !nameMatches.isEmpty || identifierMatches {
                    var actions: CFArray?
                    let press = AXUIElementCopyActionNames(element, &actions) == .success &&
                        (actions as? [String])?.contains("AXPress") == true
                    var enabled: CFTypeRef?
                    let status = AXUIElementCopyAttributeValue(element, "AXEnabled" as CFString, &enabled)
                    marker.append("depth=\(depth) nameSources=\(nameMatches.joined(separator: ",")) identifierMatches=\(identifierMatches) enabledStatus=\(status.rawValue) enabled=\((enabled as? NSNumber)?.boolValue.description ?? "unknown") press=\(press) geometryValid=\(geometry(element) != nil) intersectsWindow=\(geometry(element).flatMap { frame in bounds.map { frame.intersects($0) } }?.description ?? "unknown")")
                }
            }
            if ["AXButton", "AXTextField", "AXTextArea", "AXStaticText", "AXCheckBox", "AXRadioButton",
                "AXDisclosureTriangle", "AXMenu"].contains(role) { continue }
            var count: CFIndex = 0
            let status = AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count)
            if role == "AXWebArea" {
                web += 1
                webChildren.append("depth=\(depth) status=\(status.rawValue) count=\(count)")
            }
            guard status == .success, count > 0 else { continue }
            if depth >= 12 { limited = true; continue }
            if count > 32 { limited = true }
            var values: CFArray?
            guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0, min(count, 32), &values) == .success,
                  let items = values as? [AXUIElement] else { limited = true; continue }
            stack.append(contentsOf: items.reversed().map { ($0, depth + 1) })
        }
        guard try singleTitle(app, target: target) == expectedTitle,
              let current = attr(root, "AXFocusedWindow"), CFGetTypeID(current) == AXUIElementGetTypeID(),
              CFEqual(current, win) else { throw Failure(message: "Safari diagnostic window changed.") }
        try safariOwnsPage(app, target: target, page: page)
        let roles = counts.keys.sorted().map { "\($0):\(counts[$0] ?? 0)" }.joined(separator: ",")
        return "Safari structural probe: visited=\(visited) foreignBoundaries=\(foreign) hidden=\(hidden) limited=\(limited) roles=\(roles) webAreas=\(web) webChildren=[\(webChildren.joined(separator: "; "))] syntheticMarkerCandidates=[\(marker.joined(separator: "; "))]."
    }

    static func safariTrial(_ row: inout Trial, coordinator: AccessibilityCoordinator, id: String, dir: URL) async throws {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
            throw Failure(message: "Quit Safari first; an existing instance will not be attached.")
        }
        // Recent macOS installations can resolve Safari through the Apple App
        // Cryptex. Accept only the exact known system locations, never a prefix.
        let systemSafariPaths: Set<String> = [
            "/Applications/Safari.app",
            "/System/Applications/Safari.app",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
        ]
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.standardizedFileURL else {
            throw Failure(message: "Installed Safari URL could not be resolved.")
        }
        guard systemSafariPaths.contains(appURL.path) else {
            throw Failure(message: "Safari is not at an approved system installation path.")
        }
        guard Bundle(url: appURL)?.bundleIdentifier == id else {
            throw Failure(message: "Safari bundle identifier does not match; no launch.")
        }
        let title = "Anticipate Benchmark " + UUID().uuidString
        let changed = title + " Changed"
        let page = dir.appendingPathComponent("synthetic-page.html")
        let html = """
        <!doctype html><html lang="en"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
        <title>\(title)</title></head><body>
        <h1>Anticipate local browser benchmark</h1>
        <button id="marker" aria-label="Benchmark marker" onclick="document.title='\(changed)'; document.getElementById('state').textContent='Changed';">Benchmark marker</button>
        <p id="state" aria-live="polite">Original</p></body></html>
        """
        try html.write(to: page, atomically: true, encoding: .utf8)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = true
        config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        let app = try await NSWorkspace.shared.open([page], withApplicationAt: appURL, configuration: config)
        row.cleanup = "operator_review"
        guard app.bundleIdentifier == id, app.bundleURL?.standardizedFileURL == appURL, let start = app.launchDate else {
            throw Failure(message: "Unexpected Safari process; no action.")
        }
        let target = AXApplicationTarget(pid: app.processIdentifier, bundleID: id, name: "Safari",
                                         launchDate: start, bundlePath: appURL.path)
        try await sleep(1200)
        // Safari may append its app name to the window title, so accept only
        // these two exact forms of our unpredictable synthetic title.
        func matchesTitle(_ actual: String, _ expected: String) -> Bool {
            actual == expected || actual == expected + " – Safari" || actual == expected + " — Safari"
        }
        guard matchesTitle(try singleTitle(app, target: target), title) else {
            throw Failure(message: "Safari window title does not match the generated page.")
        }
        try safariOwnsPage(app, target: target, page: page)
        let initialWindowTitle = try singleTitle(app, target: target)
        let isMarker: (AXControlDescription) -> Bool = { $0.role == "AXButton" && $0.label == "Benchmark marker" }
        var inspectionNote = ""
        do {
            try await prepare(coordinator, app: app, target: target, document: nil,
                              selector: isMarker, operation: .press)
        } catch {
            let detail = error.localizedDescription
            let diagnostic = try? safariDiscovery(app, target: target, page: page,
                                                   expectedTitle: initialWindowTitle)
            // Only retry discovery of an absent eligible control. Ambiguity,
            // truncation, changed identity, timeout, or any prepared action
            // fails closed. No approval or AX mutation has occurred here.
            guard let diagnostic, let snapshot = coordinator.snapshot, !snapshot.truncated,
                  coordinator.plan == nil, !coordinator.isBusy,
                  snapshot.controls.filter({ isMarker($0) && $0.operations.contains(.press) }).isEmpty else {
                throw Failure(message: detail + " " + (diagnostic ?? "Safari structural probe unavailable."))
            }
            try await sleep(500)
            try safariOwnsPage(app, target: target, page: page)
            guard try singleTitle(app, target: target) == initialWindowTitle else {
                throw Failure(message: "Safari window changed before fresh inspection.")
            }
            do {
                try await prepare(coordinator, app: app, target: target, document: nil,
                                  selector: isMarker, operation: .press)
            } catch {
                let fresh = (try? safariDiscovery(app, target: target, page: page,
                                                   expectedTitle: initialWindowTitle)) ?? "Fresh structural probe unavailable."
                throw Failure(message: "Initial inspection: " + detail + " " + diagnostic + " Fresh inspection: " + error.localizedDescription + " " + fresh)
            }
            inspectionNote = "Initial inspection had no eligible marker; one fresh inspection was required. " + diagnostic + " "
        }
        guard coordinator.snapshot?.truncated == false, coordinator.plan != nil else {
            throw Failure(message: "Safari inspection truncated or review unavailable; no action.")
        }
        try safariOwnsPage(app, target: target, page: page)
        guard matchesTitle(try singleTitle(app, target: target), title) else {
            throw Failure(message: "Safari page changed before approval.")
        }
        let step = try await execute(coordinator, action: "press_local_marker", app: app, target: target)
        row.steps.append(step)
        guard step.receipt == "acceptedUnverified" || step.receipt == "verified" else {
            throw Failure(message: "Safari action did not return an accepted receipt; no retry.")
        }
        try await sleep(500)
        let observed = try singleTitle(app, target: target)
        try safariOwnsPage(app, target: target, page: page)
        row.observed = matchesTitle(observed, changed) ? "changed" : "not changed"
        row.matched = row.observed == row.expected
        row.outcome = row.matched ? "matched" : "outcome_mismatch"
        row.detail = inspectionNote + "Separate generated page-title effect via AX window observation; URL identity checked with Apple Events. Not an independent visual oracle. Close the generated page yourself."
    }

}
