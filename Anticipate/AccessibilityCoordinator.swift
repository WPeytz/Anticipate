import AppKit
import Combine
import Foundation

@MainActor
final class AccessibilityCoordinator: ObservableObject {
    @Published private(set) var permission = false
    @Published private(set) var targets: [AXApplicationTarget] = []
    @Published private(set) var selectedTarget: AXApplicationTarget?
    @Published private(set) var snapshot: AXInspectionSnapshot?
    @Published private(set) var plan: AXReviewedPlan?
    @Published private(set) var linkedSuggestionID: UUID?
    @Published private(set) var isBusy = false
    @Published private(set) var isExecuting = false
    @Published private(set) var message: String?
    @Published private(set) var receipt: AXExecutionReceipt?
    @Published private(set) var audit: [AXAuditEvent] = []
    @Published private(set) var auditError: String?
    @Published private(set) var auditNeedsReset = false

    private let worker = AccessibilityWorker()
    private let store: AXAuditStore
    private var consumed = Set<UUID>()

    init(store: AXAuditStore = .standard) {
        self.store = store
        do { audit = try store.load() }
        catch {
            auditNeedsReset = true
            auditError = "The Accessibility audit is unreadable. Clear it explicitly before executing."
        }
        // Checking trust is non-prompting; no application inspection on launch.
        permission = AccessibilityWorker.trusted()
    }

    var researchBuild: Bool { AccessibilityWorker.researchBuild }

    func requestPermission() {
        guard researchBuild, !isBusy else { return }
        AccessibilityWorker.requestTrust()
        refreshPermission()
        if !permission {
            message = "Grant Anticipate Accessibility permission in System Settings → Privacy & Security → Accessibility, then click Check permission."
        }
    }

    func refreshPermission() {
        permission = AccessibilityWorker.trusted()
        if !permission, !isBusy {
            snapshot = nil
            plan = nil
            worker.clear()
        }
        if permission { message = nil }
    }

    /// The app list is loaded only on explicit user action, not polled.
    func reloadTargets() {
        guard researchBuild, !isBusy else { return }
        targets = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  let id = app.bundleIdentifier, AXControlSafety.appAllowed(bundleID: id),
                  let launch = app.launchDate, let url = app.bundleURL else { return nil }
            return AXApplicationTarget(pid: app.processIdentifier, bundleID: id, name: app.localizedName ?? id,
                                       launchDate: launch, bundlePath: url.standardizedFileURL.path)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let selectedTarget, !targets.contains(selectedTarget) { select(nil) }
    }

    func select(_ target: AXApplicationTarget?) {
        guard !isBusy else { return }
        selectedTarget = target
        linkedSuggestionID = nil
        snapshot = nil
        plan = nil
        message = nil
        worker.clear()
    }

    /// Suggestion navigation preselects only a running target. It does not read
    /// its accessibility tree or execute anything.
    func preselectSuggestion(bundleID: String, suggestionID: UUID) {
        guard researchBuild, !isBusy else { return }
        reloadTargets()
        let matches = targets.filter { $0.bundleID == bundleID }
        select(matches.count == 1 ? matches.first : nil)
        if selectedTarget != nil {
            linkedSuggestionID = suggestionID
        } else {
            message = "The suggested application is not uniquely running. Open it using native actions or choose a running app for manual inspection."
        }
    }

    func unlinkSuggestion() {
        guard !isBusy else { return }
        linkedSuggestionID = nil
        snapshot = nil
        plan = nil
        worker.clear()
        message = "Manual inspection selected. Inspect the window again."
    }

    func inspect() { inspect(toolbarOnly: false) }

    func inspectToolbar() { inspect(toolbarOnly: true) }

    private func inspect(toolbarOnly: Bool) {
        guard !isBusy, researchBuild, let target = selectedTarget else { return }
        refreshPermission()
        guard permission else { message = "Accessibility permission is required."; return }
        snapshot = nil
        plan = nil
        receipt = nil
        message = nil
        isBusy = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            do { self.snapshot = try await self.worker.inspect(target, toolbarOnly: toolbarOnly) }
            catch { self.message = error.localizedDescription }
        }
    }

    func prepare(control: AXControlDescription, operation: AXControlOperation,
                 replacement: String?, allowReplaceExisting: Bool) {
        guard !isBusy, let snapshot else { return }
        refreshPermission()
        guard permission else { message = "Accessibility permission is required."; return }
        isBusy = true
        plan = nil
        receipt = nil
        message = nil
        let link = linkedSuggestionID
        Task { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            do {
                self.plan = try await self.worker.prepare(snapshotID: snapshot.id, controlID: control.id,
                    operation: operation, replacement: replacement, allowReplaceExisting: allowReplaceExisting,
                    linkedSuggestionID: link)
            } catch { self.message = error.localizedDescription }
        }
    }

    func cancelReview() {
        guard !isBusy else { return }
        plan = nil
        snapshot = nil // discard the prepared worker state and any text baseline
        worker.clear()
    }

    func begin(approvedID: UUID, liveSuggestionID: UUID?) -> Bool {
        guard !isBusy, let plan else { return false }
        guard !auditNeedsReset else { message = "Clear the unreadable audit before approving."; return false }
        refreshPermission()
        guard permission else { message = "Accessibility permission was revoked."; return false }
        if let reason = AXApprovalGuard.validate(plan, approvedID: approvedID, snapshotID: snapshot?.id,
                                                 currentTarget: selectedTarget, liveSuggestionID: liveSuggestionID,
                                                 consumed: consumed, now: Date()) {
            message = reason
            return false
        }
        guard record(plan, status: .started) else { message = "Audit write failed; no AX action was issued."; return false }
        consumed.insert(plan.id)
        if consumed.count > 256 { consumed = [plan.id] }
        isBusy = true
        isExecuting = true
        message = nil
        receipt = nil
        Task { [weak self] in
            guard let self else { return }
            let result: AXExecutionReceipt
            do { result = try await self.worker.execute(plan) }
            catch { result = AXExecutionReceipt(status: .failed, detail: error.localizedDescription) }
            self.receipt = result
            _ = self.record(plan, status: result.status)
            // Every attempted mutation invalidates the inspection, even on failure.
            self.snapshot = nil
            self.worker.clear()
            self.isExecuting = false
            self.isBusy = false
        }
        return true
    }

    func clearAudit() {
        guard !isBusy else { return }
        do {
            try store.save([])
            audit = []
            auditError = nil
            auditNeedsReset = false
        } catch { auditError = "Could not clear the audit. \(error.localizedDescription)" }
    }

    private func record(_ plan: AXReviewedPlan, status: AXExecutionStatus) -> Bool {
        let item = AXAuditEvent(planID: plan.id, operation: plan.operation, status: status)
        let updated = Array((audit + [item]).suffix(AXAuditStore.capacity))
        do {
            try store.save(updated)
            audit = updated
            auditError = nil
            return true
        } catch {
            auditError = "Could not write Accessibility audit. \(error.localizedDescription)"
            return false
        }
    }
}
