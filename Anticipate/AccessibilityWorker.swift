import AppKit
import CoreGraphics
import Foundation
#if AX_RESEARCH_BUILD
import ApplicationServices
#endif

enum AccessibilityError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self { case .unavailable(let message): return message }
    }
}

/// All cross-app AX calls are compiled only into the explicit local research build.
/// No system-wide root, polling, screen capture, synthetic keyboard events, or
/// automatic retry. The worker serializes calls off the UI thread.
final class AccessibilityWorker: @unchecked Sendable {
    static var researchBuild: Bool {
        #if AX_RESEARCH_BUILD
        return true
        #else
        return false
        #endif
    }

    static func trusted() -> Bool {
        #if AX_RESEARCH_BUILD
        return AXIsProcessTrusted()
        #else
        return false
        #endif
    }

    static func requestTrust() {
        #if AX_RESEARCH_BUILD
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        #endif
    }

    private let queue = DispatchQueue(label: "Anticipate.AccessibilityWorker", qos: .userInitiated)

    private func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func inspect(_ target: AXApplicationTarget, toolbarOnly: Bool = false) async throws -> AXInspectionSnapshot {
        #if AX_RESEARCH_BUILD
        return try await run { try self.inspectSync(target, toolbarOnly: toolbarOnly) }
        #else
        throw AccessibilityError.unavailable("Use the Anticipate Accessibility scheme for cross-app inspection.")
        #endif
    }

    func prepare(snapshotID: UUID, controlID: UUID, operation: AXControlOperation,
                 replacement: String?, allowReplaceExisting: Bool, linkedSuggestionID: UUID?) async throws -> AXReviewedPlan {
        #if AX_RESEARCH_BUILD
        return try await run {
            try self.prepareSync(snapshotID: snapshotID, controlID: controlID, operation: operation,
                                 replacement: replacement, allowReplaceExisting: allowReplaceExisting,
                                 linkedSuggestionID: linkedSuggestionID)
        }
        #else
        throw AccessibilityError.unavailable("Accessibility research build required.")
        #endif
    }

    func execute(_ plan: AXReviewedPlan) async throws -> AXExecutionReceipt {
        #if AX_RESEARCH_BUILD
        return try await run { try self.executeSync(plan) }
        #else
        throw AccessibilityError.unavailable("Accessibility research build required.")
        #endif
    }

    func clear() {
        #if AX_RESEARCH_BUILD
        queue.async { self.session = nil; self.prepared = nil }
        #endif
    }

    #if AX_RESEARCH_BUILD
    private struct LiveControl {
        let description: AXControlDescription
        let element: AXUIElement
        let identifier: String
        let frame: CGRect
    }

    private struct Session {
        let description: AXInspectionSnapshot
        let root: AXUIElement
        let window: AXUIElement
        let windowFrame: CGRect
        let controls: [UUID: LiveControl]
        let toolbarRoot: AXUIElement?
    }

    private struct Prepared {
        let plan: AXReviewedPlan
        let previousText: String?
    }

    private var session: Session?
    private var prepared: Prepared?

    private func requireTrustAndProcess(_ target: AXApplicationTarget) throws {
        guard Self.trusted() else { throw AccessibilityError.unavailable("Accessibility permission is not granted.") }
        guard AXControlSafety.appAllowed(bundleID: target.bundleID),
              let app = NSRunningApplication(processIdentifier: target.pid),
              !app.isTerminated, app.bundleIdentifier == target.bundleID,
              app.launchDate == target.launchDate,
              app.bundleURL?.standardizedFileURL.path == target.bundlePath else {
            throw AccessibilityError.unavailable("The selected process exited, changed, or is not supported.")
        }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        (attribute(element, name) as? NSNumber)?.boolValue
    }

    private func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func window(_ root: AXUIElement) -> AXUIElement? {
        axElement(attribute(root, "AXFocusedWindow")) ?? axElement(attribute(root, "AXMainWindow"))
    }

    private func rect(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, "AXPosition"), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, "AXSize"), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        let p = position as! AXValue
        let s = size as! AXValue
        guard AXValueGetType(p) == .cgPoint, AXValueGetType(s) == .cgSize else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &point), AXValueGetValue(s, .cgSize, &dimensions),
              point.x.isFinite, point.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite,
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private func children(_ element: AXUIElement, limit: Int = 32, strict: Bool = false) -> ([AXUIElement], Bool) {
        var count: CFIndex = 0
        let status = AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count)
        guard status == .success else {
            return ([], strict && status != .attributeUnsupported && status != .noValue)
        }
        guard count > 0 else { return ([], false) }
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0,
                                            min(count, limit), &values) == .success else { return ([], true) }
        let items = values as? [AXUIElement] ?? []
        return (items, count > limit || (strict && items.count != min(count, limit)))
    }

    private func label(_ element: AXUIElement, target: AXApplicationTarget) -> String {
        for name in ["AXTitle", "AXDescription", "AXPlaceholderValue"] {
            if let value = string(element, name)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty { return value }
        }
        return AXControlSafety.textEditIdentifierLabel(bundleID: target.bundleID,
            role: string(element, "AXRole") ?? "", subrole: string(element, "AXSubrole") ?? "",
            identifier: string(element, "AXIdentifier") ?? "") ?? ""
    }

    private func effectivelyEnabled(_ element: AXUIElement, target: AXApplicationTarget,
                                    role: String, subrole: String, label: String) -> Bool {
        var enabledValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, "AXEnabled" as CFString, &enabledValue)
        if status == .success, let enabled = enabledValue as? NSNumber { return enabled.boolValue }
        guard status == .attributeUnsupported || status == .noValue else { return false }
        var settable = DarwinBoolean(false)
        let writable = AXUIElementIsAttributeSettable(element, "AXValue" as CFString, &settable) == .success && settable.boolValue
        return AXControlSafety.eligibleEnabledState(explicit: nil, enabledAttributeUnavailable: true,
            bundleID: target.bundleID, role: role, subrole: subrole, identifier: string(element, "AXIdentifier") ?? "",
            label: label, valueSettable: writable)
    }

    private func operations(_ element: AXUIElement, target: AXApplicationTarget, role: String, subrole: String, label: String) -> [AXControlOperation] {
        var result: [AXControlOperation] = []
        guard effectivelyEnabled(element, target: target, role: role, subrole: subrole, label: label),
              bool(element, "AXHidden") != true else { return result }
        if AXControlSafety.permits(operation: .press, role: role, subrole: subrole, label: label) {
            var names: CFArray?
            if AXUIElementCopyActionNames(element, &names) == .success,
               (names as? [String])?.contains("AXPress") == true { result.append(.press) }
        }
        if AXControlSafety.permits(operation: .replaceText, role: role, subrole: subrole, label: label) {
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(element, "AXValue" as CFString, &settable) == .success,
               settable.boolValue { result.append(.replaceText) }
        }
        return result
    }

    private func belongs(_ element: AXUIElement, pid: Int32) -> Bool {
        var actual: pid_t = 0
        return AXUIElementGetPid(element, &actual) == .success && actual == pid
    }

    private func inspectSync(_ target: AXApplicationTarget, toolbarOnly: Bool) throws -> AXInspectionSnapshot {
        session = nil
        prepared = nil
        try requireTrustAndProcess(target)
        guard !toolbarOnly || AXControlSafety.toolbarScopeAllowed(bundleID: target.bundleID) else {
            throw AccessibilityError.unavailable("Toolbar inspection is unavailable for this application.")
        }
        let root = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.20)
        guard let win = window(root), belongs(win, pid: target.pid), let bounds = rect(win),
              bool(win, "AXMinimized") != true else {
            throw AccessibilityError.unavailable("No accessible, non-minimized focused or main window. Open the target window and inspect again.")
        }
        let title = string(win, "AXTitle") ?? ""
        guard !AXControlSafety.isSensitive(title) else {
            throw AccessibilityError.unavailable("Security-sensitive windows are not inspected.")
        }
        let deadline = Date().addingTimeInterval(4)
        var stack: [(AXUIElement, [Int], Bool)] = [(win, [], false)]
        var toolbarRoot: AXUIElement?
        var toolbarCount = 0
        // The narrow scope covers only toolbars below these container roles;
        // document, table, list, menu, text and unknown branches are excluded.
        let toolbarContainers = Set(["AXWindow", "AXGroup", "AXSplitGroup", "AXTabGroup", "AXLayoutArea", "AXToolbar", "AXRadioGroup"])
        var visited = 0
        var limited = false
        var descriptions: [AXControlDescription] = []
        var handles: [UUID: LiveControl] = [:]
        let interactive = Set(["AXButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle", "AXTextField", "AXTextArea"])

        while let (element, path, toolbarAncestor) = stack.popLast() {
            if Date() >= deadline || visited >= 150 || descriptions.count >= 40 { limited = true; break }
            visited += 1
            guard belongs(element, pid: target.pid) else { if toolbarOnly { limited = true }; continue }
            guard bool(element, "AXHidden") != true else { continue }
            let role = string(element, "AXRole") ?? ""
            let subrole = string(element, "AXSubrole") ?? ""
            guard !AXControlSafety.isSensitive(role), !AXControlSafety.isSensitive(subrole) else { continue }

            let inToolbar = toolbarAncestor || role == "AXToolbar"
            if toolbarOnly && role == "AXToolbar" {
                toolbarCount += 1
                if toolbarRoot == nil { toolbarRoot = element }
            }
            if toolbarOnly && !inToolbar && !toolbarContainers.contains(role) { continue }

            if interactive.contains(role) && (!toolbarOnly || inToolbar) {
                let name = label(element, target: target)
                if !name.isEmpty, name.count <= 160, !AXControlSafety.isSensitive(name),
                   let frame = rect(element), frame.intersects(bounds) {
                    let enabled = effectivelyEnabled(element, target: target, role: role, subrole: subrole, label: name)
                    let advertised = operations(element, target: target, role: role, subrole: subrole, label: name)
                    let choices = toolbarOnly ? advertised.filter { $0 == .press } : advertised
                    let description = AXControlDescription(id: UUID(), path: path, role: role, subrole: subrole,
                                                           label: name, enabled: enabled, operations: choices)
                    descriptions.append(description)
                    handles[description.id] = LiveControl(description: description, element: element,
                                                          identifier: string(element, "AXIdentifier") ?? "", frame: frame)
                }
                // Do not descend into editable fields or controls (text/values are not read during inspection).
                continue
            }
            if toolbarOnly && !toolbarContainers.contains(role) { continue }
            if path.count >= (toolbarOnly ? 12 : 9) { limited = true; continue }
            let (items, clipped) = children(element, strict: toolbarOnly)
            if clipped { limited = true }
            for (index, child) in items.enumerated().reversed() { stack.append((child, path + [index], inToolbar)) }
        }

        try requireTrustAndProcess(target)
        guard let current = window(root), CFEqual(current, win),
              (string(current, "AXTitle") ?? "") == title, rect(current) == bounds else {
            throw AccessibilityError.unavailable("The target window changed during inspection. Inspect again.")
        }
        if toolbarOnly && toolbarCount != 1 { limited = true }
        let snapshot = AXInspectionSnapshot(id: UUID(), application: target,
                                            windowTitle: String(title.prefix(200)), controls: descriptions,
                                            inspectedAt: Date(), truncated: limited, toolbarOnly: toolbarOnly)
        // Store the exact title separately? Titles longer than preview are rejected
        // because the approved display would not identify the full target.
        guard title.count <= 200 else { throw AccessibilityError.unavailable("Window title is too long to review safely.") }
        session = Session(description: snapshot, root: root, window: win, windowFrame: bounds, controls: handles, toolbarRoot: toolbarOnly ? toolbarRoot : nil)
        return snapshot
    }

    private func checkedControl(_ session: Session, controlID: UUID, operation: AXControlOperation) throws -> LiveControl {
        let target = session.description.application
        try requireTrustAndProcess(target)
        guard let win = window(session.root), CFEqual(win, session.window), belongs(win, pid: target.pid),
              bool(win, "AXMinimized") != true,
              (string(win, "AXTitle") ?? "") == session.description.windowTitle,
              rect(win) == session.windowFrame,
              let original = session.controls[controlID] else {
            throw AccessibilityError.unavailable("The inspected window changed. Inspect again.")
        }
        if session.description.toolbarOnly {
            guard !session.description.truncated, operation == .press, session.toolbarRoot != nil,
                  AXControlSafety.toolbarScopeAllowed(bundleID: target.bundleID) else {
                throw AccessibilityError.unavailable("Toolbar inspection is incomplete or operation unsupported.")
            }
        }
        var element = win
        var toolbarVerified = false
        for index in original.description.path {
            let (items, clipped) = children(element, strict: session.description.toolbarOnly)
            guard items.indices.contains(index), !session.description.toolbarOnly || !clipped else {
                throw AccessibilityError.unavailable("Control path changed or became incomplete. Inspect again.")
            }
            element = items[index]
            guard belongs(element, pid: target.pid), bool(element, "AXHidden") != true,
                  !AXControlSafety.isSensitive(string(element, "AXRole") ?? ""),
                  !AXControlSafety.isSensitive(string(element, "AXSubrole") ?? "") else {
                throw AccessibilityError.unavailable("A control ancestor is hidden, sensitive, or belongs to another process.")
            }
            if session.description.toolbarOnly, let originalToolbar = session.toolbarRoot,
               string(element, "AXRole") == "AXToolbar", CFEqual(element, originalToolbar) {
                toolbarVerified = true
            }
        }
        guard (!session.description.toolbarOnly || toolbarVerified),
              CFEqual(element, original.element), belongs(element, pid: target.pid),
              string(element, "AXRole") == original.description.role,
              (string(element, "AXSubrole") ?? "") == original.description.subrole,
              label(element, target: target) == original.description.label,
              (string(element, "AXIdentifier") ?? "") == original.identifier,
              rect(element) == original.frame, original.frame.intersects(session.windowFrame),
              operations(element, target: target, role: original.description.role, subrole: original.description.subrole,
                         label: original.description.label).contains(operation) else {
            throw AccessibilityError.unavailable("The exact control, its geometry, or its supported actions changed. No action was issued.")
        }
        return original
    }

    private func textValue(_ element: AXUIElement) throws -> String {
        if let n = attribute(element, "AXNumberOfCharacters") as? NSNumber,
           n.intValue > AXControlSafety.maximumExistingLength {
            throw AccessibilityError.unavailable("The selected field exceeds the maximum editable text length.")
        }
        guard let value = string(element, "AXValue"), value.count <= AXControlSafety.maximumExistingLength else {
            throw AccessibilityError.unavailable("The selected field does not expose a bounded plain-text value.")
        }
        return value
    }

    private func prepareSync(snapshotID: UUID, controlID: UUID, operation: AXControlOperation,
                             replacement: String?, allowReplaceExisting: Bool,
                             linkedSuggestionID: UUID?) throws -> AXReviewedPlan {
        prepared = nil
        guard let session, session.description.id == snapshotID,
              Date().timeIntervalSince(session.description.inspectedAt) <= 120 else {
            throw AccessibilityError.unavailable("Inspection expired or changed. Inspect again.")
        }
        let live = try checkedControl(session, controlID: controlID, operation: operation)
        var oldText: String?
        if operation == .replaceText {
            guard let replacement, AXControlSafety.validText(replacement) else {
                throw AccessibilityError.unavailable("Enter 1–500 characters of plain, single-line text.")
            }
            let old = try textValue(live.element)
            guard old.isEmpty || allowReplaceExisting else {
                throw AccessibilityError.unavailable("The field is not empty. Explicitly enable replacement if you want to overwrite it.")
            }
            oldText = old
        } else if replacement != nil {
            throw AccessibilityError.unavailable("A button press cannot contain text.")
        }
        let plan = AXReviewedPlan(snapshot: session.description, control: live.description, operation: operation,
                                  replacement: replacement, previousCharacterCount: oldText?.count,
                                  linkedSuggestionID: linkedSuggestionID)
        prepared = Prepared(plan: plan, previousText: oldText)
        return plan
    }

    private func executeSync(_ plan: AXReviewedPlan) throws -> AXExecutionReceipt {
        guard let prepared, prepared.plan.id == plan.id, let session,
              session.description.id == plan.snapshotID, session.description.toolbarOnly == plan.toolbarOnly,
              Date() < plan.expiresAt else {
            throw AccessibilityError.unavailable("The worker approval is stale or already used.")
        }
        self.prepared = nil // one-shot even on errors
        let live = try checkedControl(session, controlID: plan.control.id, operation: plan.operation)
        guard Date() < plan.expiresAt else { throw AccessibilityError.unavailable("Approval expired during validation.") }
        defer { self.session = nil }

        switch plan.operation {
        case .replaceText:
            guard let text = plan.replacement, AXControlSafety.validText(text),
                  let old = prepared.previousText, try textValue(live.element) == old else {
                throw AccessibilityError.unavailable("The field changed since review. No text was written.")
            }
            try requireTrustAndProcess(plan.application)
            let error = AXUIElementSetAttributeValue(live.element, "AXValue" as CFString, text as CFString)
            if error == .success {
                Thread.sleep(forTimeInterval: 0.20)
                if Self.trusted(), (try? checkedControl(session, controlID: plan.control.id, operation: .replaceText)) != nil,
                   (try? textValue(live.element)) == text {
                    return AXExecutionReceipt(status: .verified, detail: "The same control's AXValue was read back and exactly matches the approved text.")
                }
                return AXExecutionReceipt(status: .acceptedUnverified, detail: "macOS accepted the set-value request, but exact readback on the same control could not be verified.")
            }
            return errorReceipt(error)
        case .press:
            let checkable = ["AXCheckBox", "AXRadioButton"].contains(plan.control.role)
            let before = checkable ? (attribute(live.element, "AXValue") as? NSNumber)?.intValue : nil
            try requireTrustAndProcess(plan.application)
            let error = AXUIElementPerformAction(live.element, "AXPress" as CFString)
            if error == .success {
                Thread.sleep(forTimeInterval: 0.20)
                if checkable, let before, Self.trusted(),
                   (try? checkedControl(session, controlID: plan.control.id, operation: .press)) != nil,
                   let after = (attribute(live.element, "AXValue") as? NSNumber)?.intValue, before != after {
                    return AXExecutionReceipt(status: .verified, detail: "The same checkable control reported a changed AXValue. Its broader app effects are not verified.")
                }
                let changedWindow: Bool
                if Self.trusted(), let current = window(session.root) { changedWindow = !CFEqual(current, session.window) }
                else { changedWindow = false }
                return AXExecutionReceipt(status: .acceptedUnverified,
                                          detail: changedWindow ? "macOS accepted AXPress and the focused/main window changed. The intended semantic effect is not verified." : "macOS accepted AXPress. The intended effect is not verified; inspect the target app before continuing.")
            }
            return errorReceipt(error)
        }
    }

    private func errorReceipt(_ error: AXError) -> AXExecutionReceipt {
        if error == .cannotComplete {
            return AXExecutionReceipt(status: .uncertain, detail: "The AX request timed out or could not complete. It may have had a side effect. Do not retry without inspecting again.")
        }
        return AXExecutionReceipt(status: .failed, detail: "The target reported AX error \(error.rawValue). No automatic retry was made.")
    }
    #endif
}
