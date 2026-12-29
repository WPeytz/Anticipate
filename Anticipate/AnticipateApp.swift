import AppKit
import SwiftUI

@main
@MainActor
struct AnticipateApp: App {
    @StateObject private var monitor: ActivityMonitor
    @StateObject private var calendarMonitor: CalendarMonitor
    @StateObject private var notebook: MemoryNotebook
    @StateObject private var intelligence: IntelligenceCoordinator

    init() {
        let activity = ActivityMonitor()
        let calendar = CalendarMonitor()
        let memory = MemoryNotebook()
        _monitor = StateObject(wrappedValue: activity)
        _calendarMonitor = StateObject(wrappedValue: calendar)
        _notebook = StateObject(wrappedValue: memory)
        _intelligence = StateObject(wrappedValue: IntelligenceCoordinator(activity: activity, calendar: calendar, notebook: memory))
    }

    var body: some Scene {
        Window(AccessibilityWorker.researchBuild ? "Anticipate Accessibility — Research" : "Anticipate", id: "main") {
            DashboardView(monitor: monitor, calendarMonitor: calendarMonitor, notebook: notebook, intelligence: intelligence)
                .frame(minWidth: 780, minHeight: 580)
        }
        .defaultSize(width: 980, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(monitor.isMonitoring ? "Pause App Monitoring" : "Resume App Monitoring") {
                    monitor.isMonitoring ? monitor.pause() : monitor.resume()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(monitor.storageNeedsReset)
            }
        }

        MenuBarExtra {
            AnticipateMenu(intelligence: intelligence, computer: intelligence.computer)
        } label: {
            Label("Anticipate", systemImage: intelligence.pending == nil ? "sparkles" : "bell.badge.fill")
        }
    }
}

@MainActor
private struct AnticipateMenu: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @ObservedObject var computer: ComputerUseCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if intelligence.pending != nil {
            Text("Contextual suggestion ready")
            Button("Review suggestion") { open(.intelligence) }
        } else {
            Text(intelligence.enabled ? "No suggestion ready" : "Proactive suggestions off")
        }
        if computer.isRunning {
            Button("Stop remaining computer actions") { computer.stopRemaining() }
                .disabled(computer.stopRequested)
        }
        if !computer.receipts.isEmpty || computer.isRunning {
            Button("View execution") { open(.intelligence) }
        }
        Button("Open Anticipate") { open(.context) }
        Button("Policy Lab") { open(.lab) }
        Button("UI Control") { open(.accessibility) }
        Divider()
        if intelligence.enabled {
            Button("Snooze 15 minutes") { intelligence.snooze() }
            Button("Turn suggestions off") { intelligence.setEnabled(false) }
        } else {
            Button("Turn suggestions on") { intelligence.setEnabled(true) }
        }
        Divider()
        Button("Quit Anticipate") { NSApplication.shared.terminate(nil) }
    }

    private func open(_ workspace: AnticipateWorkspace) {
        intelligence.workspace = workspace
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
