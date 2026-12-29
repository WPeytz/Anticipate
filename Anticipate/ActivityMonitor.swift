import AppKit
import Combine
import Foundation

struct ActiveApplication {
    let name: String
    let bundleIdentifier: String?
    let processIdentifier: pid_t
    let icon: NSImage?
    let observedAt: Date

    init(_ application: NSRunningApplication, at date: Date = Date()) {
        name = application.localizedName ?? application.bundleIdentifier ?? "Unknown application"
        bundleIdentifier = application.bundleIdentifier
        processIdentifier = application.processIdentifier
        icon = application.icon
        observedAt = date
    }
}

@MainActor
final class ActivityMonitor: ObservableObject {
    @Published private(set) var currentApplication: ActiveApplication?
    @Published private(set) var events: [ContextEvent] = []
    @Published private(set) var isMonitoring = false
    @Published private(set) var storageError: String?
    @Published private(set) var storageNeedsReset = false

    @Published private(set) var prospectiveEnabled = false
    @Published private(set) var prospectiveReport = ProspectiveNextAppEvaluation.Report()
    @Published private(set) var prospectiveError: String?
    private var prospective = ProspectiveNextAppEvaluation()
    private static let prospectiveKey = "prospectivePredictionOptIn.v1"
    private var prospectiveURL: URL {
        store.fileURL.deletingLastPathComponent().appendingPathComponent("prediction-prospective-v1.json")
    }

    private let store: ContextStore
    private let defaults: UserDefaults
    private let workspace: NSWorkspace
    private var activationSubscription: AnyCancellable?
    private var lastProcessIdentifier: pid_t?
    private static let pauseKey = "activityMonitoringPaused"

    init(
        store: ContextStore = .standard,
        defaults: UserDefaults = .standard,
        workspace: NSWorkspace = .shared
    ) {
        self.store = store
        self.defaults = defaults
        self.workspace = workspace

        do {
            events = try store.load()
        } catch {
            // Do not overwrite an unreadable history.
            storageNeedsReset = true
            storageError = "Could not read the saved history. Clear it to start a new log. (\(error.localizedDescription))"
        }

        loadProspective()
        if !defaults.bool(forKey: Self.pauseKey), !storageNeedsReset {
            start(trigger: .launch)
        }
    }

    var capacity: Int { store.capacity }

    func pause() {
        prospective.interrupt()
        persistProspectiveIfChanged()
        activationSubscription?.cancel()
        activationSubscription = nil
        isMonitoring = false
        currentApplication = nil
        lastProcessIdentifier = nil
        defaults.set(true, forKey: Self.pauseKey)
    }

    func resume() {
        guard !isMonitoring, !storageNeedsReset else { return }
        start(trigger: .resume)
    }

    private func start(trigger: ContextEvent.Trigger) {
        guard !isMonitoring else { return }
        isMonitoring = true
        defaults.set(false, forKey: Self.pauseKey)
        lastProcessIdentifier = nil

        activationSubscription = workspace.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .map { ($0, Date()) } // capture arrival before dispatching to the main queue
            .receive(on: DispatchQueue.main)
            .sink { [weak self] received in
                let (notification, timestamp) = received
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
                self?.observe(application, trigger: .activation, at: timestamp)
            }

        if let application = workspace.frontmostApplication {
            observe(application, trigger: trigger)
        }
    }

    private func observe(_ application: NSRunningApplication, trigger: ContextEvent.Trigger, at date: Date = Date()) {
        guard isMonitoring, lastProcessIdentifier != application.processIdentifier else { return }
        lastProcessIdentifier = application.processIdentifier

        let snapshot = ActiveApplication(application, at: date)
        let event = ContextEvent(timestamp: snapshot.observedAt,
                                 applicationName: snapshot.name,
                                 bundleIdentifier: snapshot.bundleIdentifier,
                                 trigger: trigger)
        let updatedEvents = store.bounded(events + [event])
        if prospectiveEnabled {
            let excluded = NextAppPredictionEngine.excluded.union([Bundle.main.bundleIdentifier ?? "com.williampeytz.Anticipate"])
            prospective.observe(event, history: NextAppPredictionEngine.history(updatedEvents, excluding: excluded),
                                excluding: excluded)
            persistProspectiveIfChanged()
        }
        currentApplication = snapshot
        events = updatedEvents
        persist()
    }

    func setProspectiveEnabled(_ enabled: Bool) {
        guard prospectiveError == nil || !enabled else { return }
        prospectiveEnabled = enabled
        defaults.set(enabled, forKey: Self.prospectiveKey)
        if !enabled {
            prospective.interrupt()
            persistProspectiveIfChanged()
        }
        // Enabling waits for a new observation, not an already recorded transition.
    }

    func resetProspective() {
        prospectiveEnabled = false
        defaults.set(false, forKey: Self.prospectiveKey)
        prospective = ProspectiveNextAppEvaluation()
        prospectiveReport = prospective.report
        prospectiveError = nil
        // Explicit reset may replace an unreadable or incompatible aggregate file.
        saveProspective()
    }

    private func loadProspective() {
        do {
            if FileManager.default.fileExists(atPath: prospectiveURL.path) {
                let report = try JSONDecoder().decode(ProspectiveNextAppEvaluation.Report.self,
                                                       from: Data(contentsOf: prospectiveURL))
                guard report.valid else { throw CocoaError(.fileReadCorruptFile) }
                prospective = ProspectiveNextAppEvaluation(report: report)
                prospectiveReport = report
                persistProspectiveIfChanged()
            }
            prospectiveEnabled = prospectiveError == nil && defaults.bool(forKey: Self.prospectiveKey)
        } catch {
            prospectiveEnabled = false
            defaults.set(false, forKey: Self.prospectiveKey)
            prospectiveError = "Could not read the prospective aggregate. Reset it before restarting evaluation."
        }
    }

    private func persistProspectiveIfChanged() {
        guard prospectiveReport != prospective.report else { return }
        prospectiveReport = prospective.report
        saveProspective()
    }

    private func saveProspective() {
        do {
            try FileManager.default.createDirectory(at: prospectiveURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(prospective.report)
            try data.write(to: prospectiveURL, options: .atomic)
            prospectiveError = nil
        } catch {
            prospective.interrupt()
            prospectiveReport = prospective.report
            prospectiveEnabled = false
            defaults.set(false, forKey: Self.prospectiveKey)
            prospectiveError = "Could not save prospective results. Evaluation stopped; the last saved aggregate is preserved. Reset to restart."
        }
    }

    private func persist() {
        do {
            try store.save(events)
            storageError = nil
        } catch {
            storageError = "The log is updated in memory but hasn't been saved. (\(error.localizedDescription))"
        }
    }

    func retrySave() {
        guard !storageNeedsReset else { return }
        persist()
    }

    func clearHistory() {
        do {
            try store.clear()
            events = []
            resetProspective()
            storageError = nil
            storageNeedsReset = false
        } catch {
            storageError = "Could not clear the log. (\(error.localizedDescription))"
        }
    }
}
