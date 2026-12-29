import AppKit
import SwiftUI

@MainActor
struct DashboardView: View {
    @ObservedObject var monitor: ActivityMonitor
    @ObservedObject var calendarMonitor: CalendarMonitor
    @ObservedObject var notebook: MemoryNotebook
    @ObservedObject var intelligence: IntelligenceCoordinator
    @State private var search = ""
    @State private var todayOnly = true
    @State private var showClearConfirmation = false
    @Environment(\.colorScheme) private var colorScheme

    private let accent = Color(red: 0.26, green: 0.42, blue: 0.94)

    private var todayEvents: [ContextEvent] {
        monitor.events.filter { Calendar.current.isDateInToday($0.timestamp) }
    }

    private var visibleEvents: [ContextEvent] {
        let base = todayOnly ? todayEvents : monitor.events
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.reversed().filter {
            query.isEmpty ||
            $0.applicationName.localizedCaseInsensitiveContains(query) ||
            ($0.bundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.vertical, 22)

            Divider()

            HStack {
                Picker("Workspace", selection: $intelligence.workspace) {
                    Text("Context").tag(AnticipateWorkspace.context)
                    Text("Memory").tag(AnticipateWorkspace.memory)
                    Text(intelligence.pending == nil ? "Intelligence" : "Intelligence •").tag(AnticipateWorkspace.intelligence)
                    Text("Policy Lab").tag(AnticipateWorkspace.lab)
                    Text("UI Control").tag(AnticipateWorkspace.accessibility)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 535)
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 11)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch intelligence.workspace {
                    case .memory:
                        MemoryDashboardView(
                            notebook: notebook,
                            events: monitor.events,
                            currentApplication: monitor.currentApplication.map {
                                MemoryApplication(key: $0.bundleIdentifier ?? $0.name, name: $0.name)
                            },
                            calendarTitle: calendarMonitor.context?.featuredEvent?.title,
                            ownKey: Bundle.main.bundleIdentifier ?? "com.williampeytz.Anticipate",
                            accent: accent
                        )
                    case .intelligence:
                        IntelligenceView(coordinator: intelligence, accent: accent)
                    case .lab:
                        PolicyLabView(coordinator: intelligence, accent: accent)
                    case .accessibility:
                        AccessibilityStudioView(intelligence: intelligence, studio: intelligence.accessibility, accent: accent)
                    case .context:
                        if let error = monitor.storageError {
                            errorBanner(error)
                        }

                        currentCard

                        CalendarContextView(monitor: calendarMonitor, accent: accent)

                        HStack(spacing: 12) {
                            MetricCard(
                                title: "Today's events",
                                value: "\(todayEvents.count)",
                                symbol: "arrow.left.arrow.right"
                            )
                            MetricCard(
                                title: "Apps seen today",
                                value: "\(Set(todayEvents.map(\.applicationKey)).count)",
                                symbol: "square.grid.2x2"
                            )
                            MetricCard(
                                title: "Retained events",
                                value: "\(monitor.events.count)",
                                symbol: "internaldrive"
                            )
                        }

                        history
                    }
                }
                .padding(28)
                .frame(maxWidth: 1_080)
                .frame(maxWidth: .infinity)
            }
            .id(intelligence.workspace)

            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("Clear activity history?", isPresented: $showClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) {
                monitor.clearHistory()
            }
        } message: {
            Text("This removes all saved application activity events from this Mac. Derived activity patterns will also be cleared; saved memories and calendar access are unaffected. If app monitoring is active, new switches will still be recorded.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13)
                    .fill(accent.gradient)
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 49, height: 49)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Anticipate")
                    .font(.system(size: 26, weight: .bold, design: .default))
                Text("Local context, in real time")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 7) {
                Circle()
                    .fill(monitor.isMonitoring ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(monitor.isMonitoring ? "Apps: observing" : "Apps: paused")
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08), in: Capsule())
            .accessibilityLabel(monitor.isMonitoring ? "Application monitoring active" : "Application monitoring paused")

            Button {
                monitor.isMonitoring ? monitor.pause() : monitor.resume()
            } label: {
                Label(monitor.isMonitoring ? "Pause apps" : "Resume apps",
                      systemImage: monitor.isMonitoring ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .controlSize(.large)
            .disabled(monitor.storageNeedsReset)
        }
    }

    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label("Current application", systemImage: "macwindow")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(monitor.isMonitoring ? "Live" : "Inactive")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let app = monitor.currentApplication {
                HStack(spacing: 16) {
                    AppIconView(icon: app.icon, size: 60)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 26, weight: .semibold))
                            .lineLimit(1)
                        if let bundleIdentifier = app.bundleIdentifier {
                            Text(bundleIdentifier)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        Text("Observed at")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(app.observedAt, format: .dateTime.hour().minute().second())
                            .font(.system(.callout, design: .monospaced))
                            .monospacedDigit()
                    }
                }
            } else {
                HStack(spacing: 16) {
                    AppIconView(icon: nil, size: 60)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(monitor.isMonitoring ? "Waiting for an app" : "Monitoring paused")
                            .font(.title2.weight(.semibold))
                        Text(monitor.isMonitoring ? "Activate an application to begin." : "Resume whenever you want to collect context.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(accent.opacity(colorScheme == .dark ? 0.12 : 0.065))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(accent.opacity(0.18), lineWidth: 1)
        }
    }

    private var history: some View {
        let rows = visibleEvents
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Activity history")
                        .font(.title2.weight(.semibold))
                    Text("Frontmost application changes")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("History range", selection: $todayOnly) {
                    Text("Today").tag(true)
                    Text("All").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }

            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search applications", text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(9)
                .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                Spacer()
                Button {
                    showClearConfirmation = true
                } label: {
                    Label("Clear history", systemImage: "trash")
                }
                .disabled(monitor.events.isEmpty && !monitor.storageNeedsReset)
            }

            VStack(spacing: 0) {
                HStack {
                    Text("Application")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Event")
                        .frame(width: 145, alignment: .leading)
                    Text("Time")
                        .frame(width: 150, alignment: .trailing)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(Color.secondary.opacity(0.045))

                Divider()

                if rows.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 29, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(search.isEmpty ? "No activity yet" : "No matching applications")
                            .font(.headline)
                        Text(search.isEmpty ? "App switches will appear here while monitoring is active." : "Try searching for a different application.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { event in
                            EventRow(event: event)
                            if event.id != rows.last?.id {
                                Divider().padding(.leading, 59)
                            }
                        }
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message).font(.callout)
            Spacer()
            if !monitor.storageNeedsReset {
                Button("Retry") { monitor.retrySave() }
            }
        }
        .padding(13)
        .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
            Text("App activity metadata stays on this Mac.")
            Spacer()
            Text("Keeps up to \(monitor.capacity) events")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 28)
        .padding(.vertical, 13)
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        }
    }
}

private struct AppIconView: View {
    let icon: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: size * 0.22)
                    .fill(Color.secondary.opacity(0.11))
                    .overlay {
                        Image(systemName: "app")
                            .font(.system(size: size * 0.48))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct EventRow: View {
    let event: ContextEvent

    private var appIcon: NSImage? {
        guard let id = event.bundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(icon: appIcon, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.applicationName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if let identifier = event.bundleIdentifier {
                    Text(identifier)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(event.trigger.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 145, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Text(event.timestamp, format: .dateTime.hour().minute().second())
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                Text(event.timestamp, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
