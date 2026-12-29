import AppKit
import Combine
import Foundation

struct ActionReceipt: Identifiable {
    let id = UUID()
    let step: Int
    let name: String
    let kind: ComputerActionKind
    let status: ActionAuditStatus
    let detail: String
}

/// Explicit approval boundary and serial execution supervisor.
@MainActor
final class ComputerUseCoordinator: ObservableObject {
    @Published private(set) var plan: ComputerActionPlan?
    @Published private(set) var isRunning = false
    @Published private(set) var stopRequested = false
    @Published private(set) var receipts: [ActionReceipt] = []
    @Published private(set) var latestPlanID: UUID?
    @Published private(set) var reviewMessage: String?
    @Published private(set) var audit: [ActionAuditEvent] = []
    @Published private(set) var auditError: String?
    @Published private(set) var auditNeedsReset = false

    private let executor: NativeComputerExecutor
    private let store: ActionAuditStore
    private var consumed = Set<UUID>()

    init(store: ActionAuditStore = .standard, executor: NativeComputerExecutor? = nil) {
        self.store = store
        self.executor = executor ?? NativeComputerExecutor()
        do {
            audit = try store.load()
        } catch {
            auditNeedsReset = true
            auditError = "The execution audit could not be read. The original file is preserved; clear it before executing a new plan."
        }
    }

    func prepare(_ suggestion: PendingSuggestion) {
        guard !isRunning else { return }
        reviewMessage = nil
        var actions: [ComputerAction] = []
        if let app = suggestion.candidate.targetApplication {
            do {
                actions.append(.activate(try executor.application(for: app.key)))
            } catch {
                reviewMessage = "The suggested app could not be resolved. You can still add local documents or folders."
            }
        } else {
            reviewMessage = "No installed application target is available for this suggestion."
        }
        plan = ComputerActionPlan(suggestionID: suggestion.id, fingerprint: suggestion.candidate.fingerprint,
                                  suggestionTitle: suggestion.candidate.title, actions: actions)
    }

    /// The only path by which document URLs enter a plan.
    func chooseItems() {
        guard let original = plan, !isRunning, latestPlanID != original.id else { return }
        let currentCount = original.actions.filter { $0.kind != .activateApplication }.count
        guard currentCount < ComputerActionPlan.maximumFiles else {
            reviewMessage = "At most five documents or folders can be included."
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose local documents or folders"
        panel.message = "Items are added to the review only. Nothing opens until you approve the full plan."
        panel.prompt = "Add to plan"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, plan?.id == original.id, !isRunning else { return }

        var actions = original.actions
        var rejected = 0
        for url in panel.urls {
            if actions.filter({ $0.kind != .activateApplication }).count >= ComputerActionPlan.maximumFiles {
                rejected += 1
                continue
            }
            do {
                let action = ComputerAction.open(try executor.selectedItem(url))
                if actions.contains(where: { $0.id == action.id }) {
                    rejected += 1
                } else {
                    actions.append(action)
                }
            } catch {
                rejected += 1
            }
        }
        if actions != original.actions { plan = original.replacing(actions: actions) }
        reviewMessage = rejected == 0 ? nil : "\(rejected) item(s) were not added because they were unsupported, duplicate, unavailable, or over the limit."
    }

    func removeAction(id: String) {
        guard let original = plan, !isRunning, latestPlanID != original.id else { return }
        let filtered = original.actions.filter { $0.id != id }
        if filtered.count != original.actions.count {
            plan = original.replacing(actions: filtered)
            reviewMessage = nil
        }
    }

    func cancelReview() {
        guard !isRunning else { return }
        plan = nil
        reviewMessage = nil
    }

    func reportStaleReview() {
        reviewMessage = "This suggestion is no longer available. Close the review and choose a new suggestion."
    }

    var hasExecutedCurrentPlan: Bool {
        guard let plan else { return false }
        return latestPlanID == plan.id
    }

    /// Called only from the user's final approval button, with the exact ID
    /// shown in the review and the current pending suggestion.
    func begin(approvedPlanID: UUID, suggestion: PendingSuggestion) -> Bool {
        guard !isRunning, let plan else { return false }
        guard !auditNeedsReset else {
            reviewMessage = "Clear or repair the execution audit before approving."
            return false
        }
        if let reason = ActionPlanGuard.validate(plan, approvedPlanID: approvedPlanID,
                                                 currentSuggestionID: suggestion.id,
                                                 currentFingerprint: suggestion.candidate.fingerprint,
                                                 currentTitle: suggestion.candidate.title,
                                                 now: Date(), consumed: consumed) {
            reviewMessage = reason
            return false
        }

        // Preflight the complete reviewed plan before any side effect.
        do {
            for action in plan.actions { try executor.validate(action) }
        } catch {
            reviewMessage = "Preflight stopped the plan: \(error.localizedDescription)"
            return false
        }
        // Recheck expiry after preflight and consume the one-time approval synchronously.
        guard Date() < plan.expiresAt else {
            reviewMessage = "The approval expired during validation. Close and review again."
            return false
        }
        consumed.insert(plan.id)
        // The current plan and latest execution are the only reusable references.
        if consumed.count > 256 { consumed = [plan.id] }
        latestPlanID = plan.id
        isRunning = true
        stopRequested = false
        reviewMessage = nil
        receipts = []

        Task { [weak self] in
            await self?.execute(plan)
        }
        return true
    }

    func stopRemaining() {
        guard isRunning else { return }
        stopRequested = true
    }

    private func execute(_ approved: ComputerActionPlan) async {
        var shouldStop = false
        defer {
            isRunning = false
            stopRequested = false
        }

        for (index, action) in approved.actions.enumerated() {
            let step = index + 1
            if shouldStop || stopRequested {
                let message = "Not attempted: execution was stopped or an earlier step failed."
                receipts.append(ActionReceipt(step: step, name: action.itemName, kind: action.kind,
                                             status: .skipped, detail: message))
                _ = record(approved, step: step, kind: action.kind, status: .skipped)
                continue
            }

            // Fail closed on audit write failure, before issuing an OS request.
            guard record(approved, step: step, kind: action.kind, status: .started) else {
                receipts.append(ActionReceipt(step: step, name: action.itemName, kind: action.kind,
                                             status: .failed, detail: "Not attempted: the audit could not be saved."))
                shouldStop = true
                continue
            }

            do {
                let detail = try await executor.perform(action)
                let saved = record(approved, step: step, kind: action.kind, status: .handedOff)
                receipts.append(ActionReceipt(step: step, name: action.itemName, kind: action.kind,
                                             status: .handedOff, detail: saved ? detail : detail + " The result could not be saved to the audit."))
                if !saved { shouldStop = true }
            } catch {
                _ = record(approved, step: step, kind: action.kind, status: .failed)
                receipts.append(ActionReceipt(step: step, name: action.itemName, kind: action.kind,
                                             status: .failed, detail: "Could not confirm the step: \(error.localizedDescription)"))
                shouldStop = true
            }
        }
    }

    @discardableResult
    private func record(_ plan: ComputerActionPlan, step: Int, kind: ComputerActionKind, status: ActionAuditStatus) -> Bool {
        guard !auditNeedsReset else { return false }
        let event = ActionAuditEvent(planID: plan.id, suggestionID: plan.suggestionID, step: step, kind: kind, status: status)
        let updated = Array((audit + [event]).suffix(ActionAuditStore.capacity))
        do {
            try store.save(updated)
            audit = updated
            auditError = nil
            return true
        } catch {
            auditError = "Could not save an execution audit record. \(error.localizedDescription)"
            return false
        }
    }

    func clearAudit() {
        guard !isRunning else { return }
        do {
            try store.save([])
            audit = []
            auditError = nil
            auditNeedsReset = false
        } catch {
            auditError = "Could not clear the execution audit. \(error.localizedDescription)"
        }
    }
}
