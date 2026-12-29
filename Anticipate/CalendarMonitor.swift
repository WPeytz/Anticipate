import AppKit
import Combine
import EventKit
import Foundation

@MainActor
final class CalendarMonitor: ObservableObject {
    enum State: Equatable {
        case disconnected
        case requesting
        case connected
        case unavailable(String)
        case failed(String)
    }

    @Published private(set) var state: State = .disconnected
    @Published private(set) var context: CalendarContext?

    private static let preferenceKey = "calendarContextEnabled"
    private let defaults: UserDefaults
    private var store: EKEventStore?
    private var subscriptions = Set<AnyCancellable>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        // Reconnect only after the user has previously opted in and the
        // operating system still authorizes reads. Never prompt on launch.
        if defaults.bool(forKey: Self.preferenceKey) {
            if Self.hasReadAccess {
                activate(EKEventStore())
            } else {
                defaults.set(false, forKey: Self.preferenceKey)
                state = .unavailable(Self.permissionMessage)
            }
        }
    }

    private static var hasReadAccess: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            return status == .fullAccess
        } else {
            return status == .authorized
        }
    }

    private static let permissionMessage =
        "Calendar access is off. Allow Anticipate in System Settings → Privacy & Security → Calendars, then connect again."

    func connect() {
        guard state != .requesting, state != .connected else { return }
        let eventStore = EKEventStore()
        if Self.hasReadAccess {
            activate(eventStore)
            return
        }

        let authorization = EKEventStore.authorizationStatus(for: .event)
        if authorization == .denied || authorization == .restricted {
            state = .unavailable(Self.permissionMessage)
            return
        }

        state = .requesting
        // The user explicitly requested this OS permission prompt.
        Task { [weak self] in
            do {
                let granted: Bool
                if #available(macOS 14.0, *) {
                    granted = try await eventStore.requestFullAccessToEvents()
                } else {
                    granted = try await eventStore.requestAccess(to: .event)
                }
                guard let self, self.state == .requesting else { return }
                if granted && Self.hasReadAccess {
                    self.activate(eventStore)
                } else {
                    self.state = .unavailable(Self.permissionMessage)
                }
            } catch {
                guard let self, self.state == .requesting else { return }
                self.state = .failed("Could not connect to Calendar. \(error.localizedDescription)")
            }
        }
    }

    /// Disabling the feature stops reads and immediately discards snapshots.
    /// The OS permission is managed separately in System Settings.
    func disconnect() {
        stop(nextState: .disconnected)
    }

    private func stop(nextState: State) {
        subscriptions.removeAll()
        store = nil
        context = nil
        defaults.set(false, forKey: Self.preferenceKey)
        state = nextState
    }

    private func activate(_ eventStore: EKEventStore) {
        // Only called after a successful authorization check.
        subscriptions.removeAll()
        store = eventStore
        defaults.set(true, forKey: Self.preferenceKey)
        state = .connected
        refresh()
        guard state == .connected else { return }

        NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
    }

    func refresh() {
        guard state == .connected, let store else { return }
        guard Self.hasReadAccess else {
            stop(nextState: .unavailable(Self.permissionMessage))
            return
        }

        let now = Date()
        let calendar = Calendar.current
        let queryStart = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .day, value: 7, to: now)
            ?? now.addingTimeInterval(7 * 24 * 60 * 60)
        let predicate = store.predicateForEvents(withStart: queryStart, end: horizon, calendars: nil)

        // EventKit objects are mapped immediately to immutable values.
        // No save, remove, commit or reminder APIs are called.
        let candidates = store.events(matching: predicate).compactMap { event -> CalendarEventSnapshot? in
            guard event.status != .canceled,
                  let start = event.startDate,
                  let end = event.endDate else { return nil }

            // Recurring instances may share an event identifier; include
            // the start time so each occurrence remains independently visible.
            let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
            let occurrenceID = "\(identifier)|\(start.timeIntervalSinceReferenceDate)"
            let rawTitle = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return CalendarEventSnapshot(
                id: occurrenceID,
                title: rawTitle.isEmpty ? "Untitled event" : rawTitle,
                start: start,
                end: end,
                isAllDay: event.isAllDay
            )
        }

        // Re-check authorization before publishing the query result.
        guard Self.hasReadAccess else {
            stop(nextState: .unavailable(Self.permissionMessage))
            return
        }
        context = CalendarContext(now: now, horizon: horizon, candidates: candidates)
    }
}
