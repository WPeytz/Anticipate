import AppKit
import Combine
import Foundation
import UserNotifications

enum AnticipateWorkspace: String, CaseIterable, Hashable {
    case context, memory, intelligence, lab, accessibility
}

struct PendingSuggestion: Identifiable {
    let id: UUID
    var candidate: IntentCandidate
    let policy: InterventionPolicy
    let originalScore: Double
    let presentedAt: Date
}

@MainActor
final class IntelligenceCoordinator: ObservableObject {
    @Published var workspace: AnticipateWorkspace = .context
    @Published private(set) var candidates: [IntentCandidate] = []
    @Published private(set) var pending: PendingSuggestion?
    @Published private(set) var feedback: [InterventionEvent] = []
    @Published private(set) var policy: InterventionPolicy = .balanced
    @Published private(set) var enabled = false
    @Published private(set) var notificationsEnabled = false
    @Published private(set) var notificationMessage: String?
    @Published private(set) var notificationRequesting = false
    @Published private(set) var decisionReason = "Waiting for context."
    @Published private(set) var busy = false
    @Published private(set) var snoozeUntil: Date?
    @Published private(set) var feedbackError: String?
    @Published private(set) var feedbackNeedsReset = false
    @Published private(set) var modelResult: ModelInterpretation?
    @Published private(set) var modelError: String?
    @Published private(set) var analyzingModel = false

    @Published private(set) var nextAppForecast: NextAppPredictionEngine.Forecast?
    @Published private(set) var predictionReport: NextAppPredictionEngine.Report?
    @Published private(set) var predictionTransitionCount = 0
    var prospectiveEnabled: Bool { activity.prospectiveEnabled }
    var prospectiveReport: ProspectiveNextAppEvaluation.Report { activity.prospectiveReport }
    var prospectiveError: String? { activity.prospectiveError }
    var predictionMonitoring: Bool { activity.isMonitoring }

    func setProspectiveEnabled(_ enabled: Bool) {
        activity.setProspectiveEnabled(enabled)
        objectWillChange.send()
    }

    func resetProspective() {
        activity.resetProspective()
        objectWillChange.send()
    }

    private var predictionEvents: [ContextEvent] = []
    private var predictionHistory = NextAppPredictionEngine.History()
    private var predictionReportAnchor: UUID?

    let computer = ComputerUseCoordinator()
    let accessibility = AccessibilityCoordinator()

    private let activity: ActivityMonitor
    private let calendar: CalendarMonitor
    private let notebook: MemoryNotebook
    private let store: InterventionStore
    private let defaults: UserDefaults
    private let ownKey = Bundle.main.bundleIdentifier ?? "com.williampeytz.Anticipate"
    private var subscriptions = Set<AnyCancellable>()
    private var seen: [String: Date] = [:]
    private var modelTask: Task<Void, Never>?
    private var modelRevision = UUID()

    init(activity: ActivityMonitor, calendar: CalendarMonitor, notebook: MemoryNotebook,
         store: InterventionStore = .standard, defaults: UserDefaults = .standard) {
        self.activity = activity
        self.calendar = calendar
        self.notebook = notebook
        self.store = store
        self.defaults = defaults

        policy = InterventionPolicy(rawValue: defaults.string(forKey: "interventionPolicy") ?? "") ?? .balanced
        enabled = defaults.bool(forKey: "proactiveSuggestionsEnabled")
        notificationsEnabled = defaults.bool(forKey: "suggestionNotificationsEnabled")
        snoozeUntil = defaults.object(forKey: "suggestionSnoozeUntil") as? Date

        do {
            feedback = try store.load()
        } catch {
            feedbackNeedsReset = true
            feedbackError = "Could not read intervention feedback. The original file is preserved until you clear it."
        }

        // Receive asynchronously because @Published emits before committing its value.
        let sources: [AnyPublisher<Void, Never>] = [
            activity.$events.map { _ in () }.eraseToAnyPublisher(),
            activity.$currentApplication.map { _ in () }.eraseToAnyPublisher(),
            activity.$isMonitoring.map { _ in () }.eraseToAnyPublisher(),
            activity.$prospectiveReport.map { _ in () }.eraseToAnyPublisher(),
            activity.$prospectiveEnabled.map { _ in () }.eraseToAnyPublisher(),
            activity.$prospectiveError.map { _ in () }.eraseToAnyPublisher(),
            calendar.$context.map { _ in () }.eraseToAnyPublisher(),
            notebook.$notes.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(sources)
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        refresh()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: "proactiveSuggestionsEnabled")
        if !value { expirePending(); computer.stopRemaining() }
        refresh()
    }

    func setPolicy(_ value: InterventionPolicy) {
        policy = value
        defaults.set(value.rawValue, forKey: "interventionPolicy")
        refresh()
    }

    func snooze(minutes: Int = 15) {
        snoozeUntil = Date().addingTimeInterval(Double(minutes) * 60)
        defaults.set(snoozeUntil, forKey: "suggestionSnoozeUntil")
        if let item = pending {
            seen.removeValue(forKey: item.candidate.fingerprint)
            finish(item, .snoozed)
        }
        refresh()
    }

    func endSnooze() {
        snoozeUntil = nil
        defaults.removeObject(forKey: "suggestionSnoozeUntil")
        refresh()
    }

    private func snapshot(now: Date) -> IntentSnapshot {
        let current = activity.currentApplication.map {
            MemoryApplication(key: $0.bundleIdentifier ?? $0.name, name: $0.name)
        }
        let app = ContextMemoryEngine.contextApplication(current: current, events: activity.events, ownKey: ownKey)
        return IntentSnapshot(application: app, calendar: calendar.context, notes: notebook.notes,
                              events: activity.events, now: now, ownKey: ownKey)
    }

    func runPredictionBenchmark() {
        updatePrediction(now: Date())
        predictionReport = NextAppPredictionEngine.evaluate(predictionHistory)
        predictionReportAnchor = activity.events.last?.id
    }

    private func updatePrediction(now: Date) {
        if predictionEvents != activity.events {
            predictionEvents = activity.events
            predictionHistory = NextAppPredictionEngine.history(predictionEvents,
                excluding: NextAppPredictionEngine.excluded.union([ownKey]))
            predictionTransitionCount = predictionHistory.transitions.count
            if let anchor = predictionReportAnchor, !predictionEvents.contains(where: { $0.id == anchor }) {
                predictionReport = nil
                predictionReportAnchor = nil
            }
        }
        nextAppForecast = activity.isMonitoring
            ? NextAppPredictionEngine.forecast(predictionHistory, now: now)
            : nil
    }

    func refresh() {
        let now = Date()
        updatePrediction(now: now)
        let context = snapshot(now: now)
        let updated = IntentEngine.infer(context)
        if updated.map({ $0.fingerprint + "|" + $0.title }) != candidates.map({ $0.fingerprint + "|" + $0.title }) {
            invalidateModel()
        }
        candidates = updated
        busy = context.busy
        seen = seen.filter { now.timeIntervalSince($0.value) < 6 * 60 * 60 }
        // Keep the session dedup cache bounded even on very active machines.
        if seen.count > 256 {
            let recent = seen.sorted { $0.value > $1.value }.prefix(256)
            seen = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        }

        if let current = pending {
            if !enabled || busy || (snoozeUntil ?? .distantPast) > now ||
                now.timeIntervalSince(current.presentedAt) >= 20 * 60 ||
                !updated.contains(where: { $0.fingerprint == current.candidate.fingerprint }) {
                expirePending()
            } else {
                if let matching = updated.first(where: { $0.fingerprint == current.candidate.fingerprint }),
                   matching != current.candidate {
                    var refreshed = current
                    refreshed.candidate = matching
                    pending = refreshed
                }
                decisionReason = "One suggestion is awaiting your response."
                return
            }
        }

        if feedbackNeedsReset {
            decisionReason = "Feedback store needs attention before new suggestions can be shown."
            return
        }
        // An older pre-launch notification is not replayed. Last presentation
        // time persists across app launches.
        guard !updated.isEmpty else {
            decisionReason = enabled ? "No supported intent hypothesis yet." : "Proactive suggestions are off."
            return
        }
        let last = feedback.last(where: { $0.outcome == .presented })?.timestamp
        let evaluated = updated.map { candidate in
            (candidate, PolicyEngine.decide(
                policy: policy, kind: candidate.kind, score: candidate.score, now: now,
                enabled: enabled, busy: busy, snoozeUntil: snoozeUntil, lastPresented: last,
                alreadySeen: seen[candidate.fingerprint] != nil, feedback: feedback
            ))
        }
        guard let eligible = evaluated.first(where: { $0.1.allowed }) else {
            decisionReason = evaluated.first?.1.reason ?? "No eligible suggestion."
            return
        }
        let candidate = eligible.0
        let suggestion = PendingSuggestion(id: UUID(), candidate: candidate, policy: policy,
                                           originalScore: candidate.score, presentedAt: now)
        pending = suggestion
        seen[candidate.fingerprint] = now
        record(suggestion, .presented)
        decisionReason = "One suggestion is awaiting your response."
        if notificationsEnabled { deliverNotification(for: suggestion.id) }
    }

    func prepareExecution(suggestionID: UUID) -> Bool {
        guard !computer.isRunning, !accessibility.isBusy else { return false }
        refresh()
        guard let item = pending, item.id == suggestionID else { return false }
        computer.prepare(item)
        return true
    }

    func approveExecution(planID: UUID) {
        guard !accessibility.isBusy else { return }
        // Revalidate the live suggestion immediately before consuming approval.
        refresh()
        guard let item = pending else {
            computer.reportStaleReview()
            return
        }
        if computer.begin(approvedPlanID: planID, suggestion: item) {
            // Acceptance is approval, not proof the subsequent actions succeeded.
            finish(item, .accepted)
            refresh()
        }
    }

    func inspectSuggestion(suggestionID: UUID) {
        guard !computer.isRunning, !accessibility.isBusy,
              let item = pending, item.id == suggestionID,
              let target = item.candidate.targetApplication else { return }
        accessibility.preselectSuggestion(bundleID: target.key, suggestionID: item.id)
        workspace = .accessibility
    }

    func approveAccessibilityPlan(planID: UUID) {
        guard !computer.isRunning else { return }
        refresh()
        let item = pending
        let linked = accessibility.plan?.linkedSuggestionID
        if accessibility.begin(approvedID: planID, liveSuggestionID: item?.id),
           let linked, let item, item.id == linked {
            finish(item, .accepted)
            refresh()
        }
    }

    func accept() {
        guard let item = pending else { return }
        // Separate read-only option: navigate within Anticipate without executing an external plan.
        workspace = item.candidate.kind == .prepareMeeting ? .context : .memory
        finish(item, .accepted)
        refresh()
    }

    func dismissSuggestion() {
        guard let item = pending else { return }
        finish(item, .dismissed)
        refresh()
    }

    private func expirePending() {
        if let item = pending { finish(item, .expired) }
    }

    private func finish(_ item: PendingSuggestion, _ outcome: InterventionOutcome) {
        pending = nil
        record(item, outcome)
        if notificationsEnabled {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [item.id.uuidString])
            center.removeDeliveredNotifications(withIdentifiers: [item.id.uuidString])
        }
    }

    private func record(_ item: PendingSuggestion, _ outcome: InterventionOutcome) {
        guard !feedbackNeedsReset else { return }
        let event = InterventionEvent(suggestionID: item.id, timestamp: Date(), kind: item.candidate.kind,
                                      policy: item.policy, score: item.originalScore, outcome: outcome)
        feedback = Array((feedback + [event]).suffix(InterventionStore.capacity))
        do {
            try store.save(feedback)
            feedbackError = nil
        } catch {
            feedbackError = "Feedback is held in memory but hasn't been saved. \(error.localizedDescription)"
        }
    }

    func clearFeedback() {
        do {
            try store.save([])
            if let item = pending, notificationsEnabled {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [item.id.uuidString])
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [item.id.uuidString])
            }
            pending = nil
            feedback = []
            seen = [:]
            feedbackNeedsReset = false
            feedbackError = nil
            snooze(minutes: 1)
        } catch {
            feedbackError = "Could not clear feedback. \(error.localizedDescription)"
        }
    }

    var modelAvailable: Bool { OnDeviceIntentModel.available }
    var modelStatus: String { OnDeviceIntentModel.status }

    private func invalidateModel() {
        modelRevision = UUID()
        modelTask?.cancel()
        modelTask = nil
        modelResult = nil
        modelError = nil
        analyzingModel = false
    }

    func analyzeWithModel() {
        guard !analyzingModel, !candidates.isEmpty else { return }
        let request = candidates
        let revision = UUID()
        modelRevision = revision
        modelResult = nil
        modelError = nil
        analyzingModel = true
        modelTask = Task { [weak self] in
            do {
                let result = try await OnDeviceIntentModel.analyze(candidates: request)
                guard let self, self.modelRevision == revision, !Task.isCancelled else { return }
                self.modelResult = result
                self.analyzingModel = false
            } catch {
                guard let self, self.modelRevision == revision, !Task.isCancelled else { return }
                self.modelError = error.localizedDescription
                self.analyzingModel = false
            }
        }
    }

    func enableNotifications() {
        guard !notificationRequesting else { return }
        notificationRequesting = true
        notificationMessage = nil
        Task { [weak self] in
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                guard let self else { return }
                self.notificationRequesting = false
                self.notificationsEnabled = granted
                self.defaults.set(granted, forKey: "suggestionNotificationsEnabled")
                if !granted { self.notificationMessage = "Notification permission is off. Change it in System Settings → Notifications." }
            } catch {
                guard let self else { return }
                self.notificationRequesting = false
                self.notificationMessage = error.localizedDescription
            }
        }
    }

    func disableNotifications() {
        notificationsEnabled = false
        notificationMessage = nil
        defaults.set(false, forKey: "suggestionNotificationsEnabled")
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    private func deliverNotification(for id: UUID) {
        Task { [weak self] in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard let self, self.enabled, self.notificationsEnabled, self.pending?.id == id else { return }
            guard settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
                self.notificationMessage = "Alerts are not authorized. Check System Settings → Notifications."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Anticipate"
            content.body = "A contextual suggestion is ready."
            do {
                try await center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil))
                if !self.notificationsEnabled || self.pending?.id != id {
                    center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
                    center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
                }
            } catch {
                self.notificationMessage = "Couldn't deliver the optional alert. \(error.localizedDescription)"
            }
        }
    }
}
