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

        if !defaults.bool(forKey: Self.pauseKey), !storageNeedsReset {
            start(trigger: .launch)
        }
    }

    var capacity: Int { store.capacity }

    func pause() {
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
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
                self?.observe(application, trigger: .activation)
            }

        if let application = workspace.frontmostApplication {
            observe(application, trigger: trigger)
        }
    }

    private func observe(_ application: NSRunningApplication, trigger: ContextEvent.Trigger) {
        guard isMonitoring, lastProcessIdentifier != application.processIdentifier else { return }
        lastProcessIdentifier = application.processIdentifier

        let snapshot = ActiveApplication(application)
        currentApplication = snapshot
        events = store.bounded(events + [
            ContextEvent(
                timestamp: snapshot.observedAt,
                applicationName: snapshot.name,
                bundleIdentifier: snapshot.bundleIdentifier,
                trigger: trigger
            )
        ])
        persist()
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
            storageError = nil
            storageNeedsReset = false
        } catch {
            storageError = "Could not clear the log. (\(error.localizedDescription))"
        }
    }
}
